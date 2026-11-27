// Supabase Edge Function: razorpay-webhook
// Description: Receives and cryptographically verifies server-to-server Razorpay webhooks.
// Handles payment.captured, payment.failed, order.paid, refund.created, refund.processed, refund.failed.
// Performs authoritative course fee partitioning (retained tuition vs excess), unmatched capture intake,
// and authoritative refund lifecycle transitions using database-level idempotency constraints.

import { serve } from 'https://deno.land/std@0.177.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.38.4';
import { crypto } from 'https://deno.land/std@0.177.0/crypto/mod.ts';

function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let result = 0;
  for (let i = 0; i < a.length; i++) {
    result |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return result === 0;
}

serve(async (req: Request) => {
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405 });
  }

  let adminClient: any = null;

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const webhookSecret = Deno.env.get('RAZORPAY_WEBHOOK_SECRET');

    if (!supabaseUrl || !serviceRoleKey) {
      console.error('Server configuration missing: SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY');
      return new Response(JSON.stringify({ error: 'Server misconfiguration' }), { status: 500 });
    }

    if (!webhookSecret) {
      console.error('RAZORPAY_WEBHOOK_SECRET is not configured');
      return new Response(JSON.stringify({ error: 'Webhook secret not configured' }), { status: 503 });
    }

    // 1. Verify Razorpay webhook signature header
    const signature = req.headers.get('x-razorpay-signature');
    if (!signature) {
      return new Response(JSON.stringify({ error: 'Missing x-razorpay-signature header' }), { status: 400 });
    }

    // 2. Read raw request body as text for HMAC verification
    const rawBody = await req.text();
    const encoder = new TextEncoder();
    const keyData = encoder.encode(webhookSecret);
    const cryptoKey = await crypto.subtle.importKey(
      'raw',
      keyData,
      { name: 'HMAC', hash: 'SHA-256' },
      false,
      ['sign']
    );

    const signatureBuffer = await crypto.subtle.sign('HMAC', cryptoKey, encoder.encode(rawBody));
    const expectedSignature = Array.from(new Uint8Array(signatureBuffer))
      .map((b) => b.toString(16).padStart(2, '0'))
      .join('');

    if (!constantTimeEqual(expectedSignature, signature)) {
      console.error('Invalid Razorpay webhook signature. Request rejected.');
      return new Response(JSON.stringify({ error: 'Invalid webhook signature' }), { status: 400 });
    }

    // 3. Parse JSON event payload
    const event = JSON.parse(rawBody);
    const eventName: string = event.event;
    const eventId: string = event.id || req.headers.get('x-razorpay-event-id') || `evt_${Date.now()}`;

    adminClient = createClient(supabaseUrl, serviceRoleKey);
    const now = new Date().toISOString();
    const payload = event.payload || {};

    console.log(`Processing Webhook Event: ${eventName} (Event ID: ${eventId})`);

    // 4. Handle event types
    switch (eventName) {
      case 'payment.captured': {
        const paymentEntity = payload.payment?.entity;
        if (!paymentEntity) break;

        const paymentId: string = paymentEntity.id;
        const orderId: string = paymentEntity.order_id;
        const amountPaise: number = paymentEntity.amount;
        const capturedAmount = Math.round(amountPaise) / 100;

        // Idempotency: Check if payment already recorded in authoritative ledger
        const { data: existingPayment } = await adminClient
          .from('payments')
          .select('id, transaction_ref, status')
          .eq('transaction_ref', paymentId)
          .maybeSingle();

        if (existingPayment) {
          console.log(`Payment ${paymentId} already recorded in ledger. Skipping duplicate webhook delivery.`);
          return new Response(JSON.stringify({ status: 'ok', message: 'Already processed' }), { status: 200 });
        }

        // Check if there is an active reservation for this order
        const { data: reservations } = await adminClient
          .from('fee_payment_reservations')
          .select('id, razorpay_order_id, receipt_reference')
          .eq('razorpay_order_id', orderId)
          .limit(1);

        const reservation = reservations && reservations.length > 0 ? reservations[0] : null;

        if (reservation) {
          // ===================================================================
          // Case 1: Match to Reservation (Course Fee Request Checkout)
          // Authoritative atomic database operation: locks reservation FOR UPDATE,
          // partitions tuition/excess, inserts payment, resolves reservation, queues refund.
          // ===================================================================
          const { data: recordResult, error: recordErr } = await adminClient.rpc(
            'record_verified_razorpay_course_fee_payment',
            {
              p_reservation_id: reservation.id,
              p_order_id: orderId,
              p_payment_id: paymentId,
              p_captured_amount: capturedAmount,
              p_verified_by: 'Razorpay Webhook (payment.captured)',
              p_raw_payload: {
                ...paymentEntity,
                webhook_event_id: eventId,
              },
            }
          );

          if (recordErr || !recordResult || recordResult.success !== true) {
            console.error('Webhook atomic payment recording failed:', recordErr || recordResult);
            // Return retryable HTTP 500 error so Razorpay will re-deliver the webhook
            return new Response(
              JSON.stringify({
                error: recordErr?.message || recordResult?.message || 'Authoritative payment recording failed',
              }),
              { status: 500, headers: { 'Content-Type': 'application/json' } }
            );
          }

          console.log(`Payment ${paymentId} recorded successfully via atomic RPC for order ${orderId}.`);
          return new Response(JSON.stringify({ status: 'ok', message: 'Processed successfully' }), { status: 200 });
        } else {
          // ===================================================================
          // Case 2: Genuine Unmatched Online Gateway Capture
          // ===================================================================
          // Must strictly satisfy chk_payments_strict_allocation_rules Case 2:
          // student_id is null, student_name is null, enrollment_id is null,
          // payment_request_id is null, retained = 0, excess = capturedAmount,
          // raw_provider_payload->>'id' = transaction_ref.
          console.warn(`Unmatched gateway capture received: ${paymentId}. Recording in ledger without synthetic student.`);

          const { error: unmatchedErr } = await adminClient.from('payments').insert({
            id: crypto.randomUUID(),
            transaction_ref: paymentId,
            student_id: null,
            student_name: null,
            course_id: null,
            course_name: null,
            enrollment_id: null,
            payment_request_id: null,
            amount: capturedAmount,
            currency: 'INR',
            payment_method: 'razorpay',
            status: 'verified',
            payment_date: now,
            verified_by: 'Razorpay Webhook (Unmatched Capture)',
            retained_tuition_amount: 0.00,
            excess_unrefunded_amount: capturedAmount,
            retained_tuition_paise: 0,
            excess_unrefunded_paise: amountPaise,
            raw_provider_payload: {
              ...paymentEntity,
              webhook_event_id: eventId,
              unmatched: true,
            },
            created_at: now,
            updated_at: now,
          });

          if (unmatchedErr) {
            if (unmatchedErr.code === '23505') {
              console.log(`Concurrent unmatched payment insertion detected for ${paymentId}. Handled cleanly.`);
              return new Response(JSON.stringify({ status: 'ok', message: 'Already recorded' }), { status: 200 });
            }
            console.error('Failed to insert unmatched gateway capture record:', unmatchedErr);
            throw unmatchedErr;
          }
        }
        break;
      }

      case 'refund.processed': {
        const refundEntity = payload.refund?.entity;
        if (!refundEntity) break;

        const refundId: string = refundEntity.id;
        const refundAmount: number = refundEntity.amount / 100;

        // Locate refund operation in fee_refund_operations
        const { data: refundOps } = await adminClient
          .from('fee_refund_operations')
          .select('*, payments(*), students(*)')
          .or(`gateway_refund_id.eq.${refundId},idempotency_key.eq.ref_${refundId.replace(/^rfnd_/, '')}`)
          .limit(1);

        const refundOp = refundOps && refundOps.length > 0 ? refundOps[0] : null;

        if (refundOp) {
          if (refundOp.status === 'completed') {
            console.log(`Refund ${refundId} already marked completed. Skipping duplicate webhook delivery.`);
            return new Response(JSON.stringify({ status: 'ok', message: 'Already processed' }), { status: 200 });
          }

          // Authoritatively mark completed
          await adminClient
            .from('fee_refund_operations')
            .update({
              status: 'completed',
              gateway_refund_id: refundId,
              gateway_arn: refundEntity.arn || null,
              completed_at: now,
              updated_at: now,
            })
            .eq('id', refundOp.id);

          // If excess refund, decrement excess_unrefunded_amount on payment record
          if (refundOp.refund_type === 'excess_refund' && refundOp.payment_id) {
            const currentExcess = Number(refundOp.payments?.excess_unrefunded_amount) || 0;
            const newExcess = Math.round(Math.max(0, currentExcess - refundAmount) * 100) / 100;
            await adminClient
              .from('payments')
              .update({
                excess_unrefunded_amount: newExcess,
                excess_unrefunded_paise: Math.round(newExcess * 100),
                updated_at: now,
              })
              .eq('id', refundOp.payment_id);
          }

          // Emit student notification
          if (refundOp.students?.profile_id) {
            const isTuition = refundOp.refund_type === 'tuition_refund';
            await adminClient.from('notifications').insert({
              user_id: refundOp.students.profile_id,
              title: isTuition ? 'Tuition Refund Processed' : 'Excess Fee Refund Processed',
              message: isTuition
                ? `A tuition refund of ₹${refundAmount.toFixed(2)} has been completed. Your remaining course-fee balance has been adjusted.`
                : `Your excess fee refund of ₹${refundAmount.toFixed(2)} has been completed by Razorpay (Ref: ${refundId}).`,
              type: 'payment',
              read: false,
              created_at: now,
            });
          }
        }
        break;
      }

      case 'refund.failed': {
        const refundEntity = payload.refund?.entity;
        if (!refundEntity) break;

        const refundId: string = refundEntity.id;
        const errorCode = refundEntity.error_code || 'GATEWAY_ERROR';
        const errorDesc = refundEntity.error_description || 'Refund failed on gateway';

        await adminClient
          .from('fee_refund_operations')
          .update({
            status: 'failed_action_required',
            requires_institutional_resolution: true,
            gateway_error_code: errorCode,
            gateway_error_description: errorDesc,
            updated_at: now,
          })
          .eq('gateway_refund_id', refundId);
        break;
      }

      case 'payment.failed': {
        const paymentEntity = payload.payment?.entity;
        const orderId = paymentEntity?.order_id;
        if (orderId) {
          console.log(`Payment attempt failed for order ${orderId}: ${paymentEntity.error_description}`);
        }
        break;
      }

      default:
        console.log(`Unhandled webhook event: ${eventName}`);
    }

    return new Response(JSON.stringify({ status: 'ok', event: eventName }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  } catch (err: any) {
    console.error('Unhandled webhook error:', err);
    return new Response(JSON.stringify({ error: err.message || 'Internal server error' }), {
      status: 500,
      headers: { 'Content-Type': 'application/json' },
    });
  }
});

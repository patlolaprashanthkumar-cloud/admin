// Supabase Edge Function: verify-razorpay-payment
// Description: Cryptographically verifies Razorpay HMAC SHA-256 signature, validates payment capture
// against Razorpay API, executes authoritative course fee allocation (retained tuition vs excess),
// fulfills checkout reservations, queues excess refund liability if late capture occurs, and records payment.

import { serve } from 'https://deno.land/std@0.177.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.38.4';
import { crypto } from 'https://deno.land/std@0.177.0/crypto/mod.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

interface VerifyPaymentPayload {
  paymentId?: string;
  razorpayPaymentId: string;
  razorpayOrderId: string;
  razorpaySignature: string;
}

function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let result = 0;
  for (let i = 0; i < a.length; i++) {
    result |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return result === 0;
}

serve(async (req: Request) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const razorpayKeyId = Deno.env.get('RAZORPAY_KEY_ID');
    const razorpayKeySecret = Deno.env.get('RAZORPAY_KEY_SECRET');

    if (!supabaseUrl || !serviceRoleKey) {
      return new Response(
        JSON.stringify({ error: 'Server configuration missing' }),
        { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    if (!razorpayKeyId || !razorpayKeySecret) {
      return new Response(
        JSON.stringify({
          error: 'Razorpay credentials not configured (RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET).',
          status: 'CONFIG_REQUIRED',
        }),
        { status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 1. Authenticate caller
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) {
      return new Response(
        JSON.stringify({ error: 'Authorization header is required' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const token = authHeader.replace(/^Bearer\s+/i, '');
    const adminClient = createClient(supabaseUrl, serviceRoleKey);
    const { data: { user }, error: authError } = await adminClient.auth.getUser(token);

    if (authError || !user) {
      return new Response(
        JSON.stringify({ error: 'Authentication failed or session expired' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 2. Parse payload
    const payload: VerifyPaymentPayload = await req.json();
    const { razorpayPaymentId, razorpayOrderId, razorpaySignature } = payload;

    if (!razorpayPaymentId || !razorpayOrderId || !razorpaySignature) {
      return new Response(
        JSON.stringify({
          error: 'Missing required parameters: razorpayPaymentId, razorpayOrderId, razorpaySignature',
        }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 3. Cryptographic HMAC SHA-256 Signature Verification
    const textToSign = `${razorpayOrderId}|${razorpayPaymentId}`;
    const encoder = new TextEncoder();
    const keyData = encoder.encode(razorpayKeySecret);
    const cryptoKey = await crypto.subtle.importKey(
      'raw',
      keyData,
      { name: 'HMAC', hash: 'SHA-256' },
      false,
      ['sign']
    );

    const signatureBuffer = await crypto.subtle.sign('HMAC', cryptoKey, encoder.encode(textToSign));
    const expectedSignature = Array.from(new Uint8Array(signatureBuffer))
      .map((b) => b.toString(16).padStart(2, '0'))
      .join('');

    if (!constantTimeEqual(expectedSignature, razorpaySignature)) {
      console.warn(`Cryptographic signature mismatch for payment ${razorpayPaymentId}, order ${razorpayOrderId}`);
      return new Response(
        JSON.stringify({ error: 'Cryptographic signature verification failed' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 4. Query Razorpay API to confirm capture status, amount, and order ID
    const basicAuth = btoa(`${razorpayKeyId}:${razorpayKeySecret}`);
    const rzpRes = await fetch(`https://api.razorpay.com/v1/payments/${razorpayPaymentId}`, {
      headers: { Authorization: `Basic ${basicAuth}` },
    });

    if (!rzpRes.ok) {
      return new Response(
        JSON.stringify({ error: 'Failed to verify payment status with Razorpay API' }),
        { status: 502, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const rzpPayment = await rzpRes.json();

    if (rzpPayment.order_id !== razorpayOrderId) {
      return new Response(
        JSON.stringify({ error: 'Payment does not belong to the referenced Razorpay order' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    if (rzpPayment.currency !== 'INR') {
      return new Response(
        JSON.stringify({ error: `Invalid currency: expected INR, received ${rzpPayment.currency}` }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Auto-capture if authorized
    let finalRzpPayment = rzpPayment;
    if (rzpPayment.status === 'authorized') {
      const captureRes = await fetch(`https://api.razorpay.com/v1/payments/${razorpayPaymentId}/capture`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': `Basic ${basicAuth}`,
        },
        body: JSON.stringify({ amount: rzpPayment.amount, currency: 'INR' }),
      });
      if (captureRes.ok) {
        finalRzpPayment = await captureRes.json();
      }
    }

    if (finalRzpPayment.status !== 'captured') {
      return new Response(
        JSON.stringify({ error: `Payment is not captured on gateway (status: ${finalRzpPayment.status})` }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const capturedAmountPaise: number = finalRzpPayment.amount;
    const capturedAmount: number = Math.round(capturedAmountPaise) / 100;
    const now = new Date().toISOString();

    // =========================================================================
    // 5. Global Idempotency Check: Already verified in authoritative payments ledger
    // =========================================================================
    const { data: existingPayment } = await adminClient
      .from('payments')
      .select('*')
      .eq('transaction_ref', razorpayPaymentId)
      .maybeSingle();

    if (existingPayment) {
      return new Response(
        JSON.stringify({
          success: true,
          idempotent: true,
          message: 'Payment has already been verified and recorded.',
          payment: existingPayment,
          paymentId: existingPayment.id,
          transactionRef: razorpayPaymentId,
          receiptNumber: existingPayment.raw_provider_payload?.receipt_number || null,
          amount: Number(existingPayment.amount) || capturedAmount,
          retainedTuition: Number(existingPayment.retained_tuition_amount) || 0,
          excessRefundQueued: Number(existingPayment.excess_unrefunded_amount) || 0,
          status: 'verified',
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // =========================================================================
    // 6. Look up Checkout Reservation (Primary Course Fee Workflow)
    // =========================================================================
    const { data: reservations } = await adminClient
      .from('fee_payment_reservations')
      .select('*, fee_payment_requests(*)')
      .eq('razorpay_order_id', razorpayOrderId)
      .limit(1);

    const reservation = reservations && reservations.length > 0 ? reservations[0] : null;

    if (reservation) {
      // 6a. Fetch Student and Course Enrollment
      const { data: student } = await adminClient
        .from('students')
        .select('id, full_name, student_id, profile_id')
        .eq('id', reservation.student_id)
        .single();

      const { data: enrollment } = await adminClient
        .from('course_enrollments')
        .select('id, agreed_fee, fee_category, course_id, courses(id, title)')
        .eq('id', reservation.enrollment_id)
        .single();

      const courseTitle = enrollment?.courses?.title || 'Course';
      const agreedFee = Number(enrollment?.agreed_fee) || 0;

      // 6b. Calculate real-time outstanding tuition balance on this enrollment
      const { data: existingPayments } = await adminClient
        .from('payments')
        .select('retained_tuition_amount')
        .eq('enrollment_id', reservation.enrollment_id)
        .eq('status', 'verified');

      const totalRetainedTuition = (existingPayments || []).reduce(
        (sum: number, p: any) => sum + (Number(p.retained_tuition_amount) || 0),
        0
      );

      const { data: confirmedRefunds } = await adminClient
        .from('fee_refund_operations')
        .select('refund_amount')
        .eq('enrollment_id', reservation.enrollment_id)
        .eq('refund_type', 'tuition_refund')
        .eq('status', 'completed');

      const totalTuitionRefunds = (confirmedRefunds || []).reduce(
        (sum: number, r: any) => sum + (Number(r.refund_amount) || 0),
        0
      );

      const outstandingBalance = Math.max(0, agreedFee - (totalRetainedTuition - totalTuitionRefunds));

      // 6c. Partition payment into Retained Tuition and Excess Liability
      const retainedTuition = Math.round(Math.min(capturedAmount, outstandingBalance) * 100) / 100;
      const excessRefund = Math.round((capturedAmount - retainedTuition) * 100) / 100;
      const retainedPaise = Math.round(retainedTuition * 100);
      const excessPaise = Math.round(excessRefund * 100);

      const paymentRecordId = crypto.randomUUID();

      // 6d. Insert authoritative payment transaction into public.payments and retrieve created record
      const { data: insertedPayment, error: insertPayErr } = await adminClient
        .from('payments')
        .insert({
          id: paymentRecordId,
          transaction_ref: razorpayPaymentId,
          student_id: student?.id,
          student_name: student?.full_name || 'Student',
          course_id: enrollment?.course_id,
          course_name: courseTitle,
          enrollment_id: reservation.enrollment_id,
          payment_request_id: reservation.payment_request_id,
          amount: capturedAmount,
          currency: 'INR',
          payment_method: 'razorpay',
          status: 'verified',
          payment_date: now,
          verified_by: 'Razorpay Verification API',
          retained_tuition_amount: retainedTuition,
          excess_unrefunded_amount: excessRefund,
          retained_tuition_paise: retainedPaise,
          excess_unrefunded_paise: excessPaise,
          raw_provider_payload: {
            ...finalRzpPayment,
            razorpay_order_id: razorpayOrderId,
            receipt_number: reservation.receipt_reference,
            reservation_id: reservation.id,
            retained_tuition: retainedTuition,
            excess_refund: excessRefund,
          },
          created_at: now,
          updated_at: now,
        })
        .select()
        .single();

      if (insertPayErr) {
        console.error('Failed to insert payment record:', insertPayErr);
        throw insertPayErr;
      }

      // 6e. Mark reservation fulfilled
      await adminClient
        .from('fee_payment_reservations')
        .update({ status: 'fulfilled', updated_at: now })
        .eq('id', reservation.id);

      // 6f. If excess exists (late capture overpayment), queue excess refund operation
      let refundOpId: string | null = null;
      if (excessRefund > 0) {
        refundOpId = crypto.randomUUID();
        const idempotencyKey = `ref_${refundOpId.replace(/-/g, '')}`;

        await adminClient
          .from('fee_refund_operations')
          .insert({
            id: refundOpId,
            payment_id: paymentRecordId,
            enrollment_id: reservation.enrollment_id,
            student_id: reservation.student_id,
            payment_request_id: reservation.payment_request_id,
            refund_type: 'excess_refund',
            refund_amount: excessRefund,
            refund_amount_paise: excessPaise,
            status: 'pending',
            idempotency_key: idempotencyKey,
            requires_institutional_resolution: true,
            created_at: now,
            updated_at: now,
          });
      }

      // 6g. Emit Student Notification atomically
      if (student?.profile_id) {
        const notifMessage = excessRefund > 0
          ? `Payment of ₹${capturedAmount.toFixed(2)} received. ₹${retainedTuition.toFixed(2)} applied to ${courseTitle} tuition; excess ₹${excessRefund.toFixed(2)} queued for institutional refund.`
          : `Payment of ₹${capturedAmount.toFixed(2)} for ${courseTitle} tuition has been successfully verified. Receipt: ${reservation.receipt_reference}`;

        await adminClient
          .from('notifications')
          .insert({
            user_id: student.profile_id,
            title: excessRefund > 0 ? 'Payment Verified with Excess Balance' : 'Payment Verified Successfully',
            message: notifMessage,
            type: 'payment',
            read: false,
            created_at: now,
          });
      }

      // 6h. Emit Admin-Facing Notification (broadcast to staff/admins via user_id: null)
      await adminClient
        .from('notifications')
        .insert({
          user_id: null,
          title: 'Payment Received',
          message: `Payment received! ${student?.full_name || 'Student'} has successfully paid ₹${capturedAmount.toFixed(2)}. Ref: ${razorpayPaymentId}, Receipt: ${reservation.receipt_reference}.`,
          type: 'payment',
          priority: 'high',
          read: false,
          created_at: now,
        });

      return new Response(
        JSON.stringify({
          success: true,
          payment: insertedPayment,
          paymentId: paymentRecordId,
          transactionRef: razorpayPaymentId,
          receiptNumber: reservation.receipt_reference,
          amount: capturedAmount,
          retainedTuition,
          excessRefundQueued: excessRefund,
          refundOperationId: refundOpId,
          status: 'verified',
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // =========================================================================
    // 7. Fallback: Legacy Payment Verification (by order transaction reference)
    // =========================================================================
    const { data: legacyRecords } = await adminClient
      .from('payments')
      .select('*')
      .eq('transaction_ref', `order_${razorpayOrderId}`)
      .limit(1);

    const legacyPayment = legacyRecords && legacyRecords.length > 0 ? legacyRecords[0] : null;

    if (legacyPayment) {
      if (legacyPayment.status === 'verified') {
        return new Response(
          JSON.stringify({
            success: true,
            idempotent: true,
            message: 'Payment already verified.',
            payment: legacyPayment,
            paymentId: legacyPayment.id,
            transactionRef: razorpayPaymentId,
            receiptNumber: `REC-${razorpayPaymentId.replace(/^pay_/, '')}`,
            amount: capturedAmount,
            status: 'verified',
          }),
          { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }

      const receiptNum = `REC-${razorpayPaymentId.replace(/^pay_/, '')}`;

      const { data: updatedLegacy, error: updateLegacyErr } = await adminClient
        .from('payments')
        .update({
          status: 'verified',
          transaction_ref: razorpayPaymentId,
          retained_tuition_amount: capturedAmount,
          excess_unrefunded_amount: 0.00,
          retained_tuition_paise: capturedAmountPaise,
          excess_unrefunded_paise: 0,
          verified_by: 'Razorpay Verification API (Legacy)',
          raw_provider_payload: {
            ...finalRzpPayment,
            receipt_number: receiptNum,
          },
          updated_at: now,
        })
        .eq('id', legacyPayment.id)
        .select()
        .single();

      if (updateLegacyErr) {
        console.error('Failed to update legacy payment record:', updateLegacyErr);
        throw updateLegacyErr;
      }

      return new Response(
        JSON.stringify({
          success: true,
          payment: updatedLegacy || legacyPayment,
          paymentId: legacyPayment.id,
          transactionRef: razorpayPaymentId,
          receiptNumber: receiptNum,
          amount: capturedAmount,
          status: 'verified',
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 8. Payment has no reservation and no pending order: Genuine unmatched gateway capture
    // Handled by webhook or administrative reconciliation
    return new Response(
      JSON.stringify({
        error: 'No active reservation or pending order found for this gateway transaction. Please contact administration.',
      }),
      { status: 404, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  } catch (err: any) {
    console.error('Unhandled verify-razorpay-payment error:', err);
    return new Response(
      JSON.stringify({ error: err.message || 'Internal server error' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});

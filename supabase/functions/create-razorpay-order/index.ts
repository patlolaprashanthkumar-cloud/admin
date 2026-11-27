// Supabase Edge Function: create-razorpay-order
// Description: Authenticates caller (Student or Admin), acquires checkout reservation with 15-minute TTL,
// creates official Razorpay Order, and binds order to the reservation.

import { serve } from 'https://deno.land/std@0.177.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.38.4';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

interface CreateOrderPayload {
  action?: string;
  reservationId?: string;
  orderId?: string;
  paymentRequestId?: string;
  studentId?: string;
  courseId?: string;
  amount?: number;
  notes?: string;
}

serve(async (req: Request) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY') || serviceRoleKey;
    const razorpayKeyId = Deno.env.get('RAZORPAY_KEY_ID');
    const razorpayKeySecret = Deno.env.get('RAZORPAY_KEY_SECRET');

    if (!supabaseUrl || !serviceRoleKey) {
      return new Response(
        JSON.stringify({ error: 'Server configuration missing: SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY' }),
        { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    if (!razorpayKeyId || !razorpayKeySecret) {
      return new Response(
        JSON.stringify({
          error: 'Razorpay credentials not configured. Please set RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET in Supabase secrets.',
          status: 'CONFIG_REQUIRED',
        }),
        { status: 503, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 1. Authenticate caller using JWT
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) {
      return new Response(
        JSON.stringify({ error: 'Authorization header is required' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const token = authHeader.replace(/^Bearer\s+/i, '');
    const client = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: `Bearer ${token}` } },
    });
    const adminClient = createClient(supabaseUrl, serviceRoleKey);
    const { data: { user }, error: authError } = await adminClient.auth.getUser(token);

    if (authError || !user) {
      return new Response(
        JSON.stringify({ error: 'Invalid authentication session or token expired' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 2. Parse payload
    const payload: CreateOrderPayload = await req.json();

    // =========================================================================
    // CASE 0: Cancel / Release Checkout Reservation on Dismissal or Abandonment
    // =========================================================================
    if (payload.action === 'cancel' || payload.action === 'cancel_reservation') {
      const reservationId = payload.reservationId;
      const orderId = payload.orderId;

      if (!reservationId) {
        return new Response(
          JSON.stringify({ error: 'reservationId is required for cancellation' }),
          { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }

      // Authoritative atomic database RPC executed under the authenticated user's session
      // (Enforces transaction isolation, SELECT ... FOR UPDATE row-level locking, and ownership)
      const { data: rpcData, error: rpcErr } = await client.rpc(
        'cancel_course_fee_checkout_reservation',
        {
          p_reservation_id: reservationId,
          p_order_id: orderId || null,
        }
      );

      if (rpcErr) {
        console.error('Cancellation RPC failed:', rpcErr);
        const errMsg = rpcErr.message || 'Failed to cancel checkout reservation';
        const isForbidden = errMsg.includes('Access denied');
        const statusCode = isForbidden ? 403 : 400;

        return new Response(
          JSON.stringify({ error: errMsg }),
          { status: statusCode, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }

      return new Response(
        JSON.stringify(rpcData),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const { paymentRequestId, studentId, courseId, amount, notes } = payload;

    if (typeof amount !== 'number' || !Number.isFinite(amount) || amount <= 0) {
      return new Response(
        JSON.stringify({ error: 'Amount must be a positive finite numeric value' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Amount must have at most 2 decimal places
    if (Math.abs(Math.round(amount * 100) - amount * 100) > 1e-6) {
      return new Response(
        JSON.stringify({ error: 'Amount cannot have more than two decimal places' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // =========================================================================
    // CASE A: Course Fee Payment Request Checkout (Primary Workflow)
    // =========================================================================
    if (paymentRequestId) {
      // Execute atomic reservation RPC as the authenticated user (enforces RLS and ownership)
      const { data: reservation, error: rpcError } = await client.rpc(
        'create_course_fee_checkout_reservation',
        {
          p_request_id: paymentRequestId,
          p_amount: amount,
        }
      );

      if (rpcError || !reservation) {
        console.error('Reservation RPC failed:', rpcError);
        return new Response(
          JSON.stringify({ error: rpcError?.message || 'Failed to create checkout reservation' }),
          { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }

      const receiptRef: string = reservation.receipt_reference;
      const amountPaise: number = reservation.amount_paise;
      const basicAuth = btoa(`${razorpayKeyId}:${razorpayKeySecret}`);

      // Call Razorpay API to create official order
      const rzpRes = await fetch('https://api.razorpay.com/v1/orders', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': `Basic ${basicAuth}`,
        },
        body: JSON.stringify({
          amount: amountPaise,
          currency: 'INR',
          receipt: receiptRef,
          notes: {
            reservation_id: String(reservation.reservation_id || ''),
            payment_request_id: String(reservation.payment_request_id || ''),
            enrollment_id: String(reservation.enrollment_id || ''),
            student_id: String(reservation.student_id || ''),
            student_code: String(reservation.student_code || ''),
            student_name: String(reservation.student_name || ''),
            notes: String(notes || ''),
          },
        }),
      });

      if (!rzpRes.ok) {
        const errText = await rzpRes.text();
        console.error('Razorpay Order Creation Failed:', rzpRes.status, errText);
        // Release reservation if gateway creation failed
        await adminClient
          .from('fee_payment_reservations')
          .update({ status: 'cancelled', updated_at: new Date().toISOString() })
          .eq('id', reservation.reservation_id);

        return new Response(
          JSON.stringify({ error: 'Payment gateway rejected order creation. Please retry.', details: errText }),
          { status: 502, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }

      const rzpOrder = await rzpRes.json();

      // Bind official Razorpay order ID to the reservation
      await adminClient
        .from('fee_payment_reservations')
        .update({
          razorpay_order_id: rzpOrder.id,
          updated_at: new Date().toISOString(),
        })
        .eq('id', reservation.reservation_id);

      return new Response(
        JSON.stringify({
          success: true,
          orderId: rzpOrder.id,
          amount: reservation.amount,
          amountPaise: reservation.amount_paise,
          currency: 'INR',
          receiptReference: receiptRef,
          reservationId: reservation.reservation_id,
          paymentRequestId: reservation.payment_request_id,
          keyId: razorpayKeyId,
          studentName: reservation.student_name,
          studentCode: reservation.student_code,
          expiresAt: reservation.expires_at,
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // =========================================================================
    // CASE B: Legacy Student Direct Course Fee Checkout
    // =========================================================================
    if (!studentId) {
      return new Response(
        JSON.stringify({ error: 'Either paymentRequestId or studentId is required' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Verify student exists
    const { data: student, error: studentError } = await adminClient
      .from('students')
      .select('id, full_name, student_id, profile_id')
      .eq('id', studentId)
      .single();

    if (studentError || !student) {
      return new Response(
        JSON.stringify({ error: 'Student not found' }),
        { status: 404, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Authorization: User must be Admin or the Student themselves
    const { data: profile } = await adminClient
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single();

    const isAdmin = profile && ['admin', 'super_admin'].includes(profile.role);
    const isOwner = student.profile_id === user.id;

    if (!isAdmin && !isOwner) {
      return new Response(
        JSON.stringify({ error: 'Forbidden: You do not have permission to initiate checkout for this student' }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const amountPaise = Math.round(amount * 100);
    const receiptRef = `rcpt_legacy_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
    const basicAuth = btoa(`${razorpayKeyId}:${razorpayKeySecret}`);

    const rzpRes = await fetch('https://api.razorpay.com/v1/orders', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Authorization': `Basic ${basicAuth}`,
      },
      body: JSON.stringify({
        amount: amountPaise,
        currency: 'INR',
        receipt: receiptRef.substring(0, 40),
        notes: {
          student_id: student.id,
          student_code: student.student_id,
          course_id: courseId || '',
          notes: notes || '',
        },
      }),
    });

    if (!rzpRes.ok) {
      const errText = await rzpRes.text();
      return new Response(
        JSON.stringify({ error: 'Failed to create Razorpay order', details: errText }),
        { status: 502, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const rzpOrder = await rzpRes.json();

    return new Response(
      JSON.stringify({
        success: true,
        orderId: rzpOrder.id,
        amount,
        amountPaise,
        currency: 'INR',
        receiptReference: receiptRef,
        keyId: razorpayKeyId,
        studentName: student.full_name,
        studentCode: student.student_id,
      }),
      { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  } catch (err: any) {
    console.error('Unhandled create-razorpay-order error:', err);
    return new Response(
      JSON.stringify({ error: err.message || 'Internal server error' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});

-- ============================================================================
-- Migration: 20261127060000_cancel_course_fee_checkout_reservation.sql
-- Description: Authoritative atomic RPCs for checkout reservation lifecycle:
--              1. cancel_course_fee_checkout_reservation: releases unfulfilled reservations (authenticated)
--              2. fulfill_course_fee_checkout_reservation: transitions active reservations (service_role only)
--              3. record_verified_razorpay_course_fee_payment: atomic payment capture,
--                 concurrency-safe idempotency, strict order ID validation, ledger insertion,
--                 reservation resolution, and excess/late-capture refund queueing (service_role only).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Cancel / Release Checkout Reservation RPC
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.cancel_course_fee_checkout_reservation(
  p_reservation_id UUID,
  p_order_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id UUID := auth.uid();
  v_res RECORD;
BEGIN
  IF p_reservation_id IS NULL THEN
    RAISE EXCEPTION 'p_reservation_id is required';
  END IF;

  -- 1. Fetch and lock reservation row FOR UPDATE to prevent race conditions
  SELECT * INTO v_res
  FROM public.fee_payment_reservations
  WHERE id = p_reservation_id
  FOR UPDATE;

  -- Idempotent return if record does not exist
  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', TRUE,
      'status', 'not_found',
      'message', 'Reservation not found or already purged'
    );
  END IF;

  -- 2. Authorization check: Caller must be Super Admin, Admin, or the owning Student
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_caller_id AND role IN ('super_admin', 'admin')
  ) THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.students
      WHERE id = v_res.student_id AND profile_id = v_caller_id
    ) THEN
      RAISE EXCEPTION 'Access denied: You do not own this checkout reservation';
    END IF;
  END IF;

  -- 3. Order ID verification:
  -- When the reservation has an assigned Razorpay order ID, the caller MUST provide the exact matching order ID.
  -- Reject missing order ID (NULL or empty string) when reservation has an order ID.
  -- Reject mismatched order ID using IS DISTINCT FROM to handle all SQL NULL edge cases.
  IF v_res.razorpay_order_id IS NOT NULL AND TRIM(v_res.razorpay_order_id) != '' THEN
    IF p_order_id IS NULL OR TRIM(p_order_id) = '' THEN
      RAISE EXCEPTION 'Order mismatch: order ID is required to cancel reservation % with bound order %',
        v_res.id, v_res.razorpay_order_id;
    ELSIF TRIM(p_order_id) IS DISTINCT FROM TRIM(v_res.razorpay_order_id) THEN
      RAISE EXCEPTION 'Order mismatch: provided order ID (%) does not match reservation order ID (%)',
        p_order_id, v_res.razorpay_order_id;
    END IF;
  ELSIF p_order_id IS NOT NULL AND TRIM(p_order_id) != '' THEN
    RAISE EXCEPTION 'Order mismatch: reservation has no order ID but order ID (%) was supplied', p_order_id;
  END IF;

  -- 4. Safety Guard: Reject if the reservation is already fulfilled
  IF v_res.status = 'fulfilled' THEN
    RAISE EXCEPTION 'Cannot cancel reservation: checkout payment has already been verified and fulfilled';
  END IF;

  -- 5. Safety Guard: Reject if a verified payment record exists for this order or reservation
  IF EXISTS (
    SELECT 1 FROM public.payments
    WHERE (
      (v_res.razorpay_order_id IS NOT NULL AND (
        raw_provider_payload->>'razorpay_order_id' = v_res.razorpay_order_id
        OR raw_provider_payload->>'order_id' = v_res.razorpay_order_id
        OR transaction_ref = 'order_' || v_res.razorpay_order_id
      ))
      OR raw_provider_payload->>'reservation_id' = v_res.id::text
    )
    AND status = 'verified'
  ) THEN
    RAISE EXCEPTION 'Cannot cancel reservation: verified payment record already exists for order %', v_res.razorpay_order_id;
  END IF;

  -- 6. Idempotent return if already cancelled or expired
  IF v_res.status IN ('cancelled', 'expired') THEN
    RETURN jsonb_build_object(
      'success', TRUE,
      'reservation_id', v_res.id,
      'status', v_res.status,
      'idempotent', TRUE,
      'released_amount', 0.00,
      'message', 'Reservation is already ' || v_res.status
    );
  END IF;

  -- 7. Safely cancel the active reservation
  UPDATE public.fee_payment_reservations
  SET status = 'cancelled',
      updated_at = NOW()
  WHERE id = v_res.id
    AND status = 'active';

  RETURN jsonb_build_object(
    'success', TRUE,
    'reservation_id', v_res.id,
    'status', 'cancelled',
    'released_amount', v_res.reserved_amount
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Fulfill Checkout Reservation RPC (Privileged: service_role only)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.fulfill_course_fee_checkout_reservation(
  p_reservation_id UUID,
  p_order_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_res RECORD;
BEGIN
  IF p_reservation_id IS NULL THEN
    RAISE EXCEPTION 'p_reservation_id is required';
  END IF;

  -- 1. Fetch and lock reservation row FOR UPDATE (compatible with cancel RPC lock)
  SELECT * INTO v_res
  FROM public.fee_payment_reservations
  WHERE id = p_reservation_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reservation % not found', p_reservation_id;
  END IF;

  -- 2. Require an exact matching order ID whenever the reservation has one.
  -- Reject missing or mismatched order IDs using IS DISTINCT FROM.
  IF v_res.razorpay_order_id IS NOT NULL AND TRIM(v_res.razorpay_order_id) != '' THEN
    IF p_order_id IS NULL OR TRIM(p_order_id) = '' THEN
      RAISE EXCEPTION 'Order mismatch: order ID is required to fulfill reservation % with bound order %',
        v_res.id, v_res.razorpay_order_id;
    ELSIF TRIM(p_order_id) IS DISTINCT FROM TRIM(v_res.razorpay_order_id) THEN
      RAISE EXCEPTION 'Order mismatch: provided order ID (%) does not match reservation order ID (%)',
        p_order_id, v_res.razorpay_order_id;
    END IF;
  ELSIF p_order_id IS NOT NULL AND TRIM(p_order_id) != '' THEN
    RAISE EXCEPTION 'Order mismatch: reservation has no order ID but order ID (%) was supplied', p_order_id;
  END IF;

  -- 3. Keep idempotent handling for already fulfilled reservations
  IF v_res.status = 'fulfilled' THEN
    RETURN jsonb_build_object(
      'success', TRUE,
      'reservation_id', v_res.id,
      'status', 'fulfilled',
      'idempotent', TRUE
    );
  END IF;

  -- 4. Do not fulfil cancelled or expired reservations
  IF v_res.status IN ('cancelled', 'expired') THEN
    RAISE EXCEPTION 'Cannot fulfill reservation: reservation is %', v_res.status;
  END IF;

  -- 5. Atomically mark fulfilled
  UPDATE public.fee_payment_reservations
  SET status = 'fulfilled',
      updated_at = NOW()
  WHERE id = v_res.id
    AND status = 'active';

  RETURN jsonb_build_object(
    'success', TRUE,
    'reservation_id', v_res.id,
    'status', 'fulfilled',
    'previous_status', v_res.status
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Authoritative Capture, Ledger Insertion, and Reservation Resolution RPC (service_role only)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.record_verified_razorpay_course_fee_payment(
  p_reservation_id UUID,
  p_order_id TEXT,
  p_payment_id TEXT,
  p_captured_amount NUMERIC,
  p_verified_by TEXT,
  p_raw_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_res RECORD;
  v_enrollment RECORD;
  v_student RECORD;
  v_course RECORD;
  v_existing_payment RECORD;
  v_total_retained NUMERIC(10,2) := 0.00;
  v_total_tuition_refunds NUMERIC(10,2) := 0.00;
  v_outstanding_balance NUMERIC(10,2) := 0.00;
  v_retained_tuition NUMERIC(10,2) := 0.00;
  v_excess_refund NUMERIC(10,2) := 0.00;
  v_retained_paise BIGINT := 0;
  v_excess_paise BIGINT := 0;
  v_payment_id UUID := gen_random_uuid();
  v_refund_op_id UUID;
  v_idempotency_key TEXT;
  v_is_late_capture BOOLEAN := FALSE;
  v_final_payload JSONB;
BEGIN
  IF p_reservation_id IS NULL THEN
    RAISE EXCEPTION 'p_reservation_id is required';
  END IF;

  IF p_order_id IS NULL OR TRIM(p_order_id) = '' THEN
    RAISE EXCEPTION 'p_order_id is required and cannot be empty';
  END IF;

  IF p_payment_id IS NULL OR TRIM(p_payment_id) = '' THEN
    RAISE EXCEPTION 'p_payment_id is required and cannot be empty';
  END IF;

  IF p_captured_amount IS NULL OR p_captured_amount <= 0.00 OR p_captured_amount != ROUND(p_captured_amount, 2) THEN
    RAISE EXCEPTION 'p_captured_amount must be a positive numeric with at most two decimal places';
  END IF;

  -- 1. Fetch and lock reservation row FOR UPDATE FIRST to serialize concurrent operations
  SELECT * INTO v_res
  FROM public.fee_payment_reservations
  WHERE id = p_reservation_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Checkout reservation % not found', p_reservation_id;
  END IF;

  -- 2. Validate exact Razorpay order ID using IS DISTINCT FROM
  IF v_res.razorpay_order_id IS NOT NULL AND TRIM(v_res.razorpay_order_id) != '' THEN
    IF TRIM(p_order_id) IS DISTINCT FROM TRIM(v_res.razorpay_order_id) THEN
      RAISE EXCEPTION 'Order mismatch: payment order ID (%) does not match reservation order ID (%)',
        p_order_id, v_res.razorpay_order_id;
    END IF;
  ELSIF p_order_id IS NOT NULL AND TRIM(p_order_id) != '' THEN
    RAISE EXCEPTION 'Order mismatch: reservation has no order ID but order ID (%) was supplied', p_order_id;
  END IF;

  -- 3. Idempotency Check UNDER LOCK: Has this payment ID already been recorded?
  SELECT * INTO v_existing_payment
  FROM public.payments
  WHERE transaction_ref = p_payment_id;

  IF FOUND THEN
    -- Concurrency & Conflict Protection:
    -- Verify that the existing payment belongs to the exact same reservation, order ID, and amount.
    -- If conflicting details are detected, strictly reject to prevent fraudulent reuse.
    IF (v_existing_payment.raw_provider_payload->>'reservation_id' IS DISTINCT FROM p_reservation_id::text)
       OR (v_existing_payment.raw_provider_payload->>'razorpay_order_id' IS DISTINCT FROM p_order_id)
       OR (v_existing_payment.amount IS DISTINCT FROM p_captured_amount) THEN
      RAISE EXCEPTION 'Payment conflict: payment % is already recorded with conflicting details (expected reservation %, order %, amount %; found reservation %, order %, amount %)',
        p_payment_id, p_reservation_id, p_order_id, p_captured_amount,
        v_existing_payment.raw_provider_payload->>'reservation_id',
        v_existing_payment.raw_provider_payload->>'razorpay_order_id',
        v_existing_payment.amount;
    END IF;

    RETURN jsonb_build_object(
      'success', TRUE,
      'idempotent', TRUE,
      'payment_id', v_existing_payment.id,
      'transaction_ref', v_existing_payment.transaction_ref,
      'status', v_existing_payment.status,
      'amount', v_existing_payment.amount,
      'retained_tuition', v_existing_payment.retained_tuition_amount,
      'excess_refund', v_existing_payment.excess_unrefunded_amount,
      'receipt_number', v_existing_payment.raw_provider_payload->>'receipt_number',
      'reservation_id', p_reservation_id,
      'reservation_status', v_res.status,
      'is_late_capture', (v_res.status IN ('cancelled', 'expired')),
      'message', 'Payment already verified and recorded'
    );
  END IF;

  -- 4. Check if reservation is late-capture (cancelled or expired)
  IF v_res.status IN ('cancelled', 'expired') THEN
    v_is_late_capture := TRUE;
  END IF;

  -- 5. Fetch enrollment, student, and course details
  SELECT * INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = v_res.enrollment_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Enrollment % not found for reservation %', v_res.enrollment_id, p_reservation_id;
  END IF;

  SELECT * INTO v_student
  FROM public.students
  WHERE id = v_res.student_id;

  SELECT * INTO v_course
  FROM public.courses
  WHERE id = v_enrollment.course_id;

  -- 6. Calculate real-time outstanding tuition balance on enrollment
  SELECT COALESCE(SUM(retained_tuition_amount), 0.00)
  INTO v_total_retained
  FROM public.payments
  WHERE enrollment_id = v_enrollment.id
    AND status = 'verified';

  SELECT COALESCE(SUM(refund_amount), 0.00)
  INTO v_total_tuition_refunds
  FROM public.fee_refund_operations
  WHERE enrollment_id = v_enrollment.id
    AND refund_type = 'tuition_refund'
    AND status = 'completed';

  v_outstanding_balance := GREATEST(0.00, COALESCE(v_enrollment.agreed_fee, 0.00) - (v_total_retained - v_total_tuition_refunds));

  -- 7. Partition captured amount into Retained Tuition and Excess Liability
  v_retained_tuition := LEAST(p_captured_amount, v_outstanding_balance);
  v_excess_refund := p_captured_amount - v_retained_tuition;
  v_retained_paise := (v_retained_tuition * 100)::BIGINT;
  v_excess_paise := (v_excess_refund * 100)::BIGINT;

  -- 8. Prepare augmented provider payload
  v_final_payload := COALESCE(p_raw_payload, '{}'::jsonb) || jsonb_build_object(
    'razorpay_order_id', p_order_id,
    'receipt_number', v_res.receipt_reference,
    'reservation_id', v_res.id::text,
    'retained_tuition', v_retained_tuition,
    'excess_refund', v_excess_refund,
    'late_capture', v_is_late_capture,
    'original_reservation_status', v_res.status
  );

  -- 9. Insert authoritative payment record with unique_violation concurrency protection
  BEGIN
    INSERT INTO public.payments (
      id,
      transaction_ref,
      student_id,
      student_name,
      course_id,
      course_name,
      enrollment_id,
      payment_request_id,
      amount,
      currency,
      payment_method,
      status,
      payment_date,
      verified_by,
      retained_tuition_amount,
      excess_unrefunded_amount,
      retained_tuition_paise,
      excess_unrefunded_paise,
      notes,
      raw_provider_payload,
      created_at,
      updated_at
    )
    VALUES (
      v_payment_id,
      p_payment_id,
      v_student.id,
      COALESCE(v_student.full_name, 'Student'),
      v_enrollment.course_id,
      COALESCE(v_course.title, 'Course'),
      v_enrollment.id,
      v_res.payment_request_id,
      p_captured_amount,
      'INR',
      'razorpay'::public.payment_method,
      'verified'::public.payment_status,
      NOW(),
      p_verified_by,
      v_retained_tuition,
      v_excess_refund,
      v_retained_paise,
      v_excess_paise,
      CASE 
        WHEN v_is_late_capture THEN 'LATE CAPTURE: Gateway captured funds on ' || v_res.status || ' reservation (' || v_res.receipt_reference || ').'
        ELSE NULL
      END,
      v_final_payload,
      NOW(),
      NOW()
    );
  EXCEPTION
    WHEN unique_violation THEN
      -- In the event of a simultaneous cross-reservation attempt with the same payment ID,
      -- re-fetch the committed payment and validate conflict vs idempotency
      SELECT * INTO v_existing_payment
      FROM public.payments
      WHERE transaction_ref = p_payment_id;

      IF FOUND THEN
        IF (v_existing_payment.raw_provider_payload->>'reservation_id' IS DISTINCT FROM p_reservation_id::text)
           OR (v_existing_payment.raw_provider_payload->>'razorpay_order_id' IS DISTINCT FROM p_order_id)
           OR (v_existing_payment.amount IS DISTINCT FROM p_captured_amount) THEN
          RAISE EXCEPTION 'Payment conflict: concurrent payment % already exists with conflicting details', p_payment_id;
        ELSE
          RETURN jsonb_build_object(
            'success', TRUE,
            'idempotent', TRUE,
            'payment_id', v_existing_payment.id,
            'transaction_ref', v_existing_payment.transaction_ref,
            'status', v_existing_payment.status,
            'amount', v_existing_payment.amount,
            'retained_tuition', v_existing_payment.retained_tuition_amount,
            'excess_refund', v_existing_payment.excess_unrefunded_amount,
            'receipt_number', v_existing_payment.raw_provider_payload->>'receipt_number',
            'reservation_id', p_reservation_id,
            'reservation_status', v_res.status,
            'is_late_capture', v_is_late_capture,
            'message', 'Payment already verified and recorded'
          );
        END IF;
      ELSE
        RAISE;
      END IF;
  END;

  -- 10. Update reservation: transition active -> fulfilled, but NEVER overwrite cancelled/expired
  IF v_res.status = 'active' THEN
    UPDATE public.fee_payment_reservations
    SET status = 'fulfilled',
        updated_at = NOW()
    WHERE id = v_res.id;
  END IF;

  -- 10. Update reservation: transition active -> fulfilled, but NEVER overwrite cancelled/expired
  IF v_res.status = 'active' THEN
    UPDATE public.fee_payment_reservations
    SET status = 'fulfilled',
        updated_at = NOW()
    WHERE id = v_res.id;
  END IF;

  -- 11. Queue excess refund operation if overpayment or late capture excess
  IF v_excess_refund > 0.00 THEN
    v_refund_op_id := gen_random_uuid();
    v_idempotency_key := 'ref_' || REPLACE(v_refund_op_id::text, '-', '');

    INSERT INTO public.fee_refund_operations (
      id,
      payment_id,
      enrollment_id,
      student_id,
      payment_request_id,
      refund_type,
      refund_amount,
      refund_amount_paise,
      status,
      idempotency_key,
      requires_institutional_resolution,
      resolution_notes,
      created_at,
      updated_at
    )
    VALUES (
      v_refund_op_id,
      v_payment_id,
      v_enrollment.id,
      v_student.id,
      v_res.payment_request_id,
      'excess_refund',
      v_excess_refund,
      v_excess_paise,
      'pending',
      v_idempotency_key,
      TRUE,
      CASE
        WHEN v_is_late_capture THEN 'LATE_CAPTURE_EXCESS: Capture arrived on ' || v_res.status || ' reservation (' || v_res.id || '). Institutional refund required.'
        ELSE 'Excess payment over course fee obligation. Institutional refund required.'
      END,
      NOW(),
      NOW()
    );
  END IF;

  -- 12. Send notifications
  IF v_student.profile_id IS NOT NULL THEN
    INSERT INTO public.notifications (
      user_id,
      title,
      message,
      type,
      read,
      created_at
    )
    VALUES (
      v_student.profile_id,
      CASE
        WHEN v_excess_refund > 0 THEN 'Payment Verified with Excess Balance'
        WHEN v_is_late_capture THEN 'Payment Received (Late Capture)'
        ELSE 'Payment Verified Successfully'
      END,
      CASE
        WHEN v_excess_refund > 0 THEN 'Payment of ₹' || p_captured_amount::text || ' received. ₹' || v_retained_tuition::text || ' applied to tuition; excess ₹' || v_excess_refund::text || ' queued for refund.'
        WHEN v_is_late_capture THEN 'Payment of ₹' || p_captured_amount::text || ' was captured and credited to tuition. Ref: ' || p_payment_id
        ELSE 'Payment of ₹' || p_captured_amount::text || ' for ' || COALESCE(v_course.title, 'Course') || ' tuition has been successfully verified. Receipt: ' || v_res.receipt_reference
      END,
      'payment',
      FALSE,
      NOW()
    );
  END IF;

  -- Broadcast admin notification
  INSERT INTO public.notifications (
    user_id,
    title,
    message,
    type,
    priority,
    read,
    created_at
  )
  VALUES (
    NULL,
    CASE WHEN v_is_late_capture THEN 'Late Capture Payment Received' ELSE 'Payment Received' END,
    'Payment of ₹' || p_captured_amount::text || ' received for student ' || COALESCE(v_student.full_name, 'Student') || '. Ref: ' || p_payment_id || ', Receipt: ' || v_res.receipt_reference || CASE WHEN v_is_late_capture THEN ' [LATE CAPTURE ON ' || UPPER(v_res.status) || ' RESERVATION]' ELSE '' END,
    'payment',
    'high',
    FALSE,
    NOW()
  );

  RETURN jsonb_build_object(
    'success', TRUE,
    'idempotent', FALSE,
    'reconciled_unmatched', v_is_unmatched_reconciliation,
    'payment_id', v_payment_id,
    'transaction_ref', p_payment_id,
    'status', 'verified',
    'amount', p_captured_amount,
    'retained_tuition', v_retained_tuition,
    'excess_refund', v_excess_refund,
    'refund_operation_id', v_refund_op_id,
    'receipt_number', v_res.receipt_reference,
    'reservation_id', v_res.id,
    'reservation_status', CASE WHEN v_is_late_capture THEN v_res.status ELSE 'fulfilled' END,
    'is_late_capture', v_is_late_capture
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. Function Execution Privileges (Strictly Hardened)
-- ----------------------------------------------------------------------------

-- cancel_course_fee_checkout_reservation: Student cancellation requires authenticated session
REVOKE ALL ON FUNCTION public.cancel_course_fee_checkout_reservation(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_course_fee_checkout_reservation(UUID, TEXT) TO authenticated, service_role;

-- fulfill_course_fee_checkout_reservation: Privileged payment resolution, strictly service_role only
REVOKE ALL ON FUNCTION public.fulfill_course_fee_checkout_reservation(UUID, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fulfill_course_fee_checkout_reservation(UUID, TEXT) TO service_role;

-- record_verified_razorpay_course_fee_payment: Privileged payment recording, strictly service_role only
REVOKE ALL ON FUNCTION public.record_verified_razorpay_course_fee_payment(UUID, TEXT, TEXT, NUMERIC, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_verified_razorpay_course_fee_payment(UUID, TEXT, TEXT, NUMERIC, TEXT, JSONB) TO service_role;

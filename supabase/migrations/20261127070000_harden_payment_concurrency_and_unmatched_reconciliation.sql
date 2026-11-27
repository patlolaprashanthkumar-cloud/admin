-- ============================================================================
-- Migration: 20261127070000_harden_payment_concurrency_and_unmatched_reconciliation.sql
-- Description: Hardens record_verified_razorpay_course_fee_payment with:
--              1. Strict Global Lock Hierarchy:
--                 - Unlocked fetch of reservation to discover enrollment ID.
--                 - Lock Level 1: course_enrollments FOR UPDATE (serializes enrollment payments).
--                 - Lock Level 3: fee_payment_reservations FOR UPDATE.
--                 - Revalidation of ownership, enrollment ID, order ID, and status under lock.
--              2. Unmatched Webhook Capture In-Place Reconciliation:
--                 - Detects genuine unmatched captures (student_id IS NULL).
--                 - Revalidates exact transaction_ref, amount, and order ID where recorded.
--                 - Updates payment record in-place to allocate tuition & excess.
--                 - Preserves raw provider webhook payload and appends audit trail.
--                 - Fulfills reservation and triggers accounting sync (trg_payments_sync_request_accounting).
--                 - Queues excess refund exactly once.
--              3. Security: Execution strictly restricted to service_role only.
-- ============================================================================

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
  v_res_unlocked RECORD;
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
  v_is_unmatched_reconciliation BOOLEAN := FALSE;
  v_final_payload JSONB;
BEGIN
  -- 0. Validate input parameters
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

  -- 1. Step 1: Obtain reservation details and enrollment ID WITHOUT locking the reservation row
  SELECT enrollment_id, razorpay_order_id, student_id
  INTO v_res_unlocked
  FROM public.fee_payment_reservations
  WHERE id = p_reservation_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Checkout reservation % not found', p_reservation_id;
  END IF;

  -- Preliminary validation of order ID before acquiring locks
  IF v_res_unlocked.razorpay_order_id IS NOT NULL AND TRIM(v_res_unlocked.razorpay_order_id) != '' THEN
    IF TRIM(p_order_id) IS DISTINCT FROM TRIM(v_res_unlocked.razorpay_order_id) THEN
      RAISE EXCEPTION 'Order mismatch: payment order ID (%) does not match reservation order ID (%)',
        p_order_id, v_res_unlocked.razorpay_order_id;
    END IF;
  ELSIF p_order_id IS NOT NULL AND TRIM(p_order_id) != '' THEN
    RAISE EXCEPTION 'Order mismatch: reservation has no order ID but order ID (%) was supplied', p_order_id;
  END IF;

  -- 2. Step 2: Strict Global Lock Hierarchy: Lock Level 1 (course_enrollments) FOR UPDATE
  -- Enforces enrollment-level mutual exclusion so concurrent reservations for the same enrollment
  -- cannot race and double-allocate the outstanding tuition balance.
  SELECT * INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = v_res_unlocked.enrollment_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Enrollment % not found for reservation %', v_res_unlocked.enrollment_id, p_reservation_id;
  END IF;

  -- 3. Step 3: Strict Global Lock Hierarchy: Lock Level 3 (fee_payment_reservations) FOR UPDATE
  -- Locks this specific reservation row under the enrollment lock.
  SELECT * INTO v_res
  FROM public.fee_payment_reservations
  WHERE id = p_reservation_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Checkout reservation % not found under lock', p_reservation_id;
  END IF;

  -- 4. Step 4: Revalidate under lock: verify enrollment ID has not changed and order ID matches
  IF v_res.enrollment_id IS DISTINCT FROM v_enrollment.id THEN
    RAISE EXCEPTION 'Concurrency violation: reservation enrollment ID (%) changed under lock', v_res.enrollment_id;
  END IF;

  IF v_res.student_id IS DISTINCT FROM v_enrollment.student_id THEN
    RAISE EXCEPTION 'Integrity violation: reservation student ID (%) does not match enrollment student ID (%)',
      v_res.student_id, v_enrollment.student_id;
  END IF;

  IF v_res.razorpay_order_id IS NOT NULL AND TRIM(v_res.razorpay_order_id) != '' THEN
    IF TRIM(p_order_id) IS DISTINCT FROM TRIM(v_res.razorpay_order_id) THEN
      RAISE EXCEPTION 'Order mismatch: payment order ID (%) does not match locked reservation order ID (%)',
        p_order_id, v_res.razorpay_order_id;
    END IF;
  ELSIF p_order_id IS NOT NULL AND TRIM(p_order_id) != '' THEN
    RAISE EXCEPTION 'Order mismatch: locked reservation has no order ID but order ID (%) was supplied', p_order_id;
  END IF;

  -- 5. Idempotency & Unmatched Check UNDER LOCK
  SELECT * INTO v_existing_payment
  FROM public.payments
  WHERE transaction_ref = p_payment_id;

  IF FOUND THEN
    IF v_existing_payment.student_id IS NOT NULL THEN
      -- Case 5A: Standard Idempotent Replay (already attributed to a student/enrollment)
      -- Verify that the existing payment belongs to the exact same reservation, order ID, and amount.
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
    ELSE
      -- Case 5B: Unmatched Gateway Capture In-Place Reconciliation
      -- A webhook previously inserted this payment without student attribution (student_id IS NULL).
      -- Validate that captured amount matches and that any recorded gateway order ID matches.
      IF v_existing_payment.amount IS DISTINCT FROM p_captured_amount THEN
        RAISE EXCEPTION 'Payment conflict: unmatched payment % amount (%) does not match captured amount (%)',
          p_payment_id, v_existing_payment.amount, p_captured_amount;
      END IF;

      IF (v_existing_payment.raw_provider_payload->>'order_id') IS NOT NULL
         AND TRIM(v_existing_payment.raw_provider_payload->>'order_id') != '' THEN
        IF TRIM(p_order_id) IS DISTINCT FROM TRIM(v_existing_payment.raw_provider_payload->>'order_id') THEN
          RAISE EXCEPTION 'Payment conflict: unmatched payment % order ID (%) does not match reservation order ID (%)',
            p_payment_id, v_existing_payment.raw_provider_payload->>'order_id', p_order_id;
        END IF;
      END IF;

      v_is_unmatched_reconciliation := TRUE;
      v_payment_id := v_existing_payment.id;
    END IF;
  END IF;

  -- 6. Check if reservation is late-capture (cancelled or expired)
  IF v_res.status IN ('cancelled', 'expired') THEN
    v_is_late_capture := TRUE;
  END IF;

  -- 7. Fetch student and course details
  SELECT * INTO v_student
  FROM public.students
  WHERE id = v_res.student_id;

  SELECT * INTO v_course
  FROM public.courses
  WHERE id = v_enrollment.course_id;

  -- 8. Calculate real-time outstanding tuition balance on enrollment
  -- (Strictly serialized by Lock Level 1 on course_enrollments)
  SELECT COALESCE(SUM(retained_tuition_amount), 0.00)
  INTO v_total_retained
  FROM public.payments
  WHERE enrollment_id = v_enrollment.id
    AND status = 'verified'
    AND id != v_payment_id;

  SELECT COALESCE(SUM(refund_amount), 0.00)
  INTO v_total_tuition_refunds
  FROM public.fee_refund_operations
  WHERE enrollment_id = v_enrollment.id
    AND refund_type = 'tuition_refund'
    AND status = 'completed';

  v_outstanding_balance := GREATEST(0.00, COALESCE(v_enrollment.agreed_fee, 0.00) - (v_total_retained - v_total_tuition_refunds));

  -- 9. Partition captured amount into Retained Tuition and Excess Liability
  v_retained_tuition := LEAST(p_captured_amount, v_outstanding_balance);
  v_excess_refund := p_captured_amount - v_retained_tuition;
  v_retained_paise := (v_retained_tuition * 100)::BIGINT;
  v_excess_paise := (v_excess_refund * 100)::BIGINT;

  -- 10. Prepare augmented provider payload (merges webhook payload + reconciliation metadata)
  IF v_is_unmatched_reconciliation THEN
    v_final_payload := COALESCE(v_existing_payment.raw_provider_payload, '{}'::jsonb) || COALESCE(p_raw_payload, '{}'::jsonb) || jsonb_build_object(
      'razorpay_order_id', p_order_id,
      'receipt_number', v_res.receipt_reference,
      'reservation_id', v_res.id::text,
      'retained_tuition', v_retained_tuition,
      'excess_refund', v_excess_refund,
      'late_capture', v_is_late_capture,
      'original_reservation_status', v_res.status,
      'reconciled_from_unmatched', TRUE,
      'unmatched_recorded_at', v_existing_payment.created_at,
      'reconciled_at', NOW()
    );
  ELSE
    v_final_payload := COALESCE(p_raw_payload, '{}'::jsonb) || jsonb_build_object(
      'razorpay_order_id', p_order_id,
      'receipt_number', v_res.receipt_reference,
      'reservation_id', v_res.id::text,
      'retained_tuition', v_retained_tuition,
      'excess_refund', v_excess_refund,
      'late_capture', v_is_late_capture,
      'original_reservation_status', v_res.status
    );
  END IF;

  -- 11. Authoritatively Record Payment: Update existing unmatched payment OR Insert new payment
  IF v_is_unmatched_reconciliation THEN
    UPDATE public.payments
    SET
      student_id = v_student.id,
      student_name = COALESCE(v_student.full_name, 'Student'),
      course_id = v_enrollment.course_id,
      course_name = COALESCE(v_course.title, 'Course'),
      enrollment_id = v_enrollment.id,
      payment_request_id = v_res.payment_request_id,
      amount = p_captured_amount,
      retained_tuition_amount = v_retained_tuition,
      excess_unrefunded_amount = v_excess_refund,
      retained_tuition_paise = v_retained_paise,
      excess_unrefunded_paise = v_excess_paise,
      verified_by = p_verified_by || ' (Reconciled Unmatched Capture)',
      notes = CASE 
        WHEN v_is_late_capture THEN 'LATE CAPTURE (Reconciled): Gateway captured funds on ' || v_res.status || ' reservation (' || v_res.receipt_reference || ').'
        ELSE 'Reconciled from unmatched gateway capture (' || v_res.receipt_reference || ').'
      END,
      raw_provider_payload = v_final_payload,
      updated_at = NOW()
    WHERE id = v_existing_payment.id;
  ELSE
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
        -- re-fetch the committed payment under lock and validate conflict vs idempotency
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
  END IF;

  -- 12. Update reservation: transition active -> fulfilled, but NEVER overwrite cancelled/expired
  IF v_res.status = 'active' THEN
    UPDATE public.fee_payment_reservations
    SET status = 'fulfilled',
        updated_at = NOW()
    WHERE id = v_res.id;
  END IF;

  -- 13. Queue excess refund operation if overpayment or late capture excess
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

  -- 14. Send notifications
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

-- Function Execution Privileges (Strictly service_role only)
REVOKE ALL ON FUNCTION public.record_verified_razorpay_course_fee_payment(UUID, TEXT, TEXT, NUMERIC, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_verified_razorpay_course_fee_payment(UUID, TEXT, TEXT, NUMERIC, TEXT, JSONB) TO service_role;


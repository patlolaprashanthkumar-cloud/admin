-- ============================================================================
-- Test Suite: verify_cancellation_flow_scenarios.sql
-- Description: Isolated SQL test script covering all 9 payment verification,
--              cancellation, late capture, and concurrency scenarios:
--              1. Normal successful payment.
--              2. Duplicate verification (idempotency).
--              3. Duplicate webhook (idempotency).
--              4. Cancellation winning the reservation lock first.
--              5. Payment fulfillment winning the reservation lock first.
--              6. Captured payment arriving after reservation cancellation (late capture).
--              7. Missing/wrong order ID guards.
--              8. RPC failure atomicity (zero partial mutation).
--              9. Preservation of payment ledger and refund accounting.
--
-- TARGET ENVIRONMENT: Local PostgreSQL 15+ / Supabase Test Environment ONLY.
-- Runs inside a single transaction and issues a ROLLBACK at the end (zero persistence).
-- ============================================================================

BEGIN;

DO $$
DECLARE
  -- Identities
  v_admin_id UUID := gen_random_uuid();
  v_student_profile_id UUID := gen_random_uuid();
  v_student_id UUID := gen_random_uuid();

  -- Academic Fixtures
  v_course_id UUID := gen_random_uuid();
  v_enrollment_id UUID := gen_random_uuid();
  v_request_id UUID := gen_random_uuid();

  -- Reservation IDs
  v_res1_id UUID := gen_random_uuid(); -- Normal payment (Scenario 1, 2, 3)
  v_res2_id UUID := gen_random_uuid(); -- Cancellation wins lock (Scenario 4)
  v_res3_id UUID := gen_random_uuid(); -- Fulfillment wins lock (Scenario 5)
  v_res4_id UUID := gen_random_uuid(); -- Late capture on cancelled reservation (Scenario 6)
  v_res5_id UUID := gen_random_uuid(); -- Order ID guards (Scenario 7)
  v_res6_id UUID := gen_random_uuid(); -- Refund & excess accounting (Scenario 9)
  v_res10a_id UUID := gen_random_uuid(); -- Concurrent enrollment reservation A (Scenario 10)
  v_res10b_id UUID := gen_random_uuid(); -- Concurrent enrollment reservation B (Scenario 10)
  v_res12_id UUID := gen_random_uuid(); -- Unmatched capture reconciliation (Scenario 12)
  v_res13_id UUID := gen_random_uuid(); -- Conflict validation (Scenario 13)

  -- Additional Academic Fixtures for Concurrent Enrollment Testing
  v_enrollment2_id UUID := gen_random_uuid();
  v_request2_id UUID := gen_random_uuid();

  -- Test Execution Helpers
  v_rpc_res JSONB;
  v_failed_as_expected BOOLEAN;
  v_status_check TEXT;
  v_pay_record RECORD;
  v_refund_count INT;
BEGIN
  RAISE NOTICE '================================================================';
  RAISE NOTICE '>>> STARTING ATOMIC PAYMENT & CANCELLATION TEST SUITE (1 - 9) <<<';
  RAISE NOTICE '================================================================';

  -- --------------------------------------------------------------------------
  -- 0. Setup Mock Environment Fixtures
  -- --------------------------------------------------------------------------
  INSERT INTO public.profiles (id, email, full_name, role)
  VALUES (v_admin_id, 'admin_test@iiecm.local', 'Admin Controller', 'admin');

  INSERT INTO public.profiles (id, email, full_name, role)
  VALUES (v_student_profile_id, 'student_test@iiecm.local', 'Test Student', 'student');

  INSERT INTO public.students (id, student_id, full_name, email, phone, profile_id)
  VALUES (v_student_id, 'STU-TEST-999', 'Test Student', 'student_test@iiecm.local', '+919876543210', v_student_profile_id);

  INSERT INTO public.courses (id, title, description, category_name, fee, is_tuition_free, status)
  VALUES (v_course_id, 'Masterclass in Critical Care', 'Mock Course', 'Fellowship', 50000.00, FALSE, 'published');

  INSERT INTO public.course_enrollments (id, student_id, course_id, status, agreed_fee, fee_category, enrolled_at)
  VALUES (v_enrollment_id, v_student_id, v_course_id, 'active', 50000.00, 'standard', NOW());

  INSERT INTO public.fee_payment_requests (
    id, enrollment_id, student_id, request_number, amount_requested, amount_mode,
    total_paid_amount, status, due_date, requested_by
  )
  VALUES (
    v_request_id, v_enrollment_id, v_student_id, 'REQ-TEST-001', 50000.00, 'flexible',
    0.00, 'pending', NOW() + INTERVAL '7 days', v_admin_id
  );

  -- Res 1: For Scenarios 1, 2, 3 (amount 10,000)
  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res1_id, v_request_id, v_enrollment_id, v_student_id, 10000.00, 1000000,
    'order_test_res1', 'rcpt_res1', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  -- Res 2: For Scenario 4 (amount 10,000)
  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res2_id, v_request_id, v_enrollment_id, v_student_id, 10000.00, 1000000,
    'order_test_res2', 'rcpt_res2', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  -- Res 3: For Scenario 5 (amount 10,000)
  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res3_id, v_request_id, v_enrollment_id, v_student_id, 10000.00, 1000000,
    'order_test_res3', 'rcpt_res3', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  -- Res 4: For Scenario 6 (amount 10,000, will be cancelled before payment)
  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res4_id, v_request_id, v_enrollment_id, v_student_id, 10000.00, 1000000,
    'order_test_res4', 'rcpt_res4', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  -- Res 5: For Scenario 7 (amount 10,000, order ID guards)
  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res5_id, v_request_id, v_enrollment_id, v_student_id, 10000.00, 1000000,
    'order_test_res5', 'rcpt_res5', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  -- Res 6: For Scenario 9 (amount 50,000, excess payment testing)
  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res6_id, v_request_id, v_enrollment_id, v_student_id, 50000.00, 5000000,
    'order_test_res6', 'rcpt_res6', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  -- Enrollment 2 & Request 2: For Scenario 10, 11, 12 (agreed fee 50,000)
  INSERT INTO public.course_enrollments (id, student_id, course_id, status, agreed_fee, fee_category, enrolled_at)
  VALUES (v_enrollment2_id, v_student_id, v_course_id, 'active', 50000.00, 'standard', NOW());

  INSERT INTO public.fee_payment_requests (
    id, enrollment_id, student_id, request_number, amount_requested, amount_mode,
    total_paid_amount, status, due_date, requested_by
  )
  VALUES (
    v_request2_id, v_enrollment2_id, v_student_id, 'REQ-TEST-002', 50000.00, 'flexible',
    0.00, 'pending', NOW() + INTERVAL '7 days', v_admin_id
  );

  -- Res 10A & 10B: Two distinct active reservations for the SAME enrollment (30,000 each)
  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res10a_id, v_request2_id, v_enrollment2_id, v_student_id, 30000.00, 3000000,
    'order_test_res10a', 'rcpt_res10a', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res10b_id, v_request2_id, v_enrollment2_id, v_student_id, 30000.00, 3000000,
    'order_test_res10b', 'rcpt_res10b', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  -- Res 12: For Scenario 12 (unmatched capture reconciliation, amount 15,000)
  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res12_id, v_request2_id, v_enrollment2_id, v_student_id, 15000.00, 1500000,
    'order_test_res12', 'rcpt_res12', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  -- Res 13: For Scenario 13 (conflict validation)
  INSERT INTO public.fee_payment_reservations (
    id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise,
    razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at
  )
  VALUES (
    v_res13_id, v_request2_id, v_enrollment2_id, v_student_id, 10000.00, 1000000,
    'order_test_res13', 'rcpt_res13', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW()
  );

  -- ==========================================================================
  -- Scenario 1: Normal successful payment
  -- ==========================================================================
  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res1_id, 'order_test_res1', 'pay_scen1_001', 10000.00, 'Razorpay Verification API', '{"method":"upi"}'::jsonb
  );

  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'status') != 'verified' THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 1]: record_verified_razorpay_course_fee_payment failed: %', v_rpc_res;
  END IF;

  SELECT status INTO v_status_check FROM public.fee_payment_reservations WHERE id = v_res1_id;
  IF v_status_check != 'fulfilled' THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 1]: Reservation was not marked fulfilled';
  END IF;

  SELECT * INTO v_pay_record FROM public.payments WHERE transaction_ref = 'pay_scen1_001';
  IF v_pay_record.status != 'verified' OR v_pay_record.retained_tuition_amount != 10000.00 THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 1]: Payment record missing or retained amount incorrect';
  END IF;

  RAISE NOTICE 'PASS: Scenario 1 - Normal payment recorded and fulfilled atomically';

  -- ==========================================================================
  -- Scenario 2: Duplicate verification (Idempotency)
  -- ==========================================================================
  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res1_id, 'order_test_res1', 'pay_scen1_001', 10000.00, 'Razorpay Verification API', '{"method":"upi"}'::jsonb
  );

  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'idempotent')::boolean != TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 2]: Duplicate verification was not handled idempotently: %', v_rpc_res;
  END IF;

  RAISE NOTICE 'PASS: Scenario 2 - Duplicate verification handled idempotently';

  -- ==========================================================================
  -- Scenario 3: Duplicate webhook (Idempotency)
  -- ==========================================================================
  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res1_id, 'order_test_res1', 'pay_scen1_001', 10000.00, 'Razorpay Webhook (payment.captured)', '{"event":"payment.captured"}'::jsonb
  );

  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'idempotent')::boolean != TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 3]: Duplicate webhook was not handled idempotently: %', v_rpc_res;
  END IF;

  RAISE NOTICE 'PASS: Scenario 3 - Duplicate webhook handled idempotently';

  -- ==========================================================================
  -- Scenario 4: Cancellation winning the reservation lock first
  -- ==========================================================================
  -- Set auth context to Student
  PERFORM set_config('request.jwt.claim.sub', v_student_profile_id::text, true);
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_student_profile_id::text)::text, true);

  -- Student cancels reservation 2
  v_rpc_res := public.cancel_course_fee_checkout_reservation(v_res2_id, 'order_test_res2');
  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'status') != 'cancelled' THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 4]: Cancel failed: %', v_rpc_res;
  END IF;

  -- Subsequent fulfillment attempt on cancelled reservation MUST be rejected
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.fulfill_course_fee_checkout_reservation(v_res2_id, 'order_test_res2');
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Cannot fulfill reservation: reservation is cancelled%' THEN
        v_failed_as_expected := TRUE;
      ELSE
        RAISE EXCEPTION 'TEST FAILED [Scenario 4]: Unexpected fulfill exception: %', SQLERRM;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 4]: Fulfill succeeded on a cancelled reservation!';
  END IF;

  -- Repeated cancel on res2 succeeds idempotently
  v_rpc_res := public.cancel_course_fee_checkout_reservation(v_res2_id, 'order_test_res2');
  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'idempotent')::boolean != TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 4]: Repeated cancel not idempotent: %', v_rpc_res;
  END IF;

  RAISE NOTICE 'PASS: Scenario 4 - Cancellation won lock; fulfillment safely blocked';

  -- ==========================================================================
  -- Scenario 5: Payment fulfillment winning the reservation lock first
  -- ==========================================================================
  -- Fulfill reservation 3 atomically
  v_rpc_res := public.fulfill_course_fee_checkout_reservation(v_res3_id, 'order_test_res3');
  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'status') != 'fulfilled' THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 5]: Fulfill RPC failed: %', v_rpc_res;
  END IF;

  -- Subsequent cancellation attempt MUST be rejected
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.cancel_course_fee_checkout_reservation(v_res3_id, 'order_test_res3');
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Cannot cancel reservation: checkout payment has already been verified and fulfilled%' THEN
        v_failed_as_expected := TRUE;
      ELSE
        RAISE EXCEPTION 'TEST FAILED [Scenario 5]: Unexpected cancel exception: %', SQLERRM;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 5]: Cancel succeeded on fulfilled reservation!';
  END IF;

  RAISE NOTICE 'PASS: Scenario 5 - Fulfillment won lock; cancellation safely rejected';

  -- ==========================================================================
  -- Scenario 6: Captured payment arriving after reservation cancellation (Late Capture)
  -- ==========================================================================
  -- First, cancel reservation 4
  PERFORM public.cancel_course_fee_checkout_reservation(v_res4_id, 'order_test_res4');

  SELECT status INTO v_status_check FROM public.fee_payment_reservations WHERE id = v_res4_id;
  IF v_status_check != 'cancelled' THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 6]: Setup failed: res 4 not cancelled';
  END IF;

  -- Genuine gateway capture arrives for cancelled reservation
  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res4_id, 'order_test_res4', 'pay_scen6_late_capture', 10000.00, 'Razorpay Webhook (payment.captured)', '{}'::jsonb
  );

  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'is_late_capture')::boolean != TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 6]: Late capture RPC did not succeed or flag late capture: %', v_rpc_res;
  END IF;

  -- Verify reservation was NEVER overwritten to fulfilled (remains cancelled)
  SELECT status INTO v_status_check FROM public.fee_payment_reservations WHERE id = v_res4_id;
  IF v_status_check != 'cancelled' THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 6]: Cancelled reservation was overwritten to %!', v_status_check;
  END IF;

  -- Verify payment WAS recorded in public.payments (money is safe)
  SELECT * INTO v_pay_record FROM public.payments WHERE transaction_ref = 'pay_scen6_late_capture';
  IF v_pay_record.id IS NULL OR v_pay_record.status != 'verified' THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 6]: Late capture payment was not saved in payments ledger';
  END IF;

  -- Verify subsequent cancellation attempt is now blocked because verified payment exists
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.cancel_course_fee_checkout_reservation(v_res4_id, 'order_test_res4');
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Cannot cancel reservation: verified payment record already exists%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 6]: Cancellation succeeded after late capture recorded!';
  END IF;

  RAISE NOTICE 'PASS: Scenario 6 - Late capture recorded in ledger without overwriting cancelled state';

  -- ==========================================================================
  -- Scenario 7: Missing / wrong order ID guards
  -- ==========================================================================
  -- 7A: Wrong order ID on record_verified_razorpay_course_fee_payment
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.record_verified_razorpay_course_fee_payment(
      v_res5_id, 'order_WRONG_123', 'pay_scen7_fail', 5000.00, 'Razorpay Verification API'
    );
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Order mismatch: payment order ID%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;
  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 7A]: Payment recorded with wrong order ID!';
  END IF;

  -- 7B: Missing order ID on cancel when reservation has order ID
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.cancel_course_fee_checkout_reservation(v_res5_id, NULL);
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Order mismatch: order ID is required%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;
  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 7B]: Missing order ID bypassed cancel check!';
  END IF;

  -- 7C: Wrong order ID on cancel
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.cancel_course_fee_checkout_reservation(v_res5_id, 'order_MISMATCH_999');
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Order mismatch: provided order ID%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;
  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 7C]: Wrong order ID allowed cancel!';
  END IF;

  -- 7D: Wrong order ID on fulfill
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.fulfill_course_fee_checkout_reservation(v_res5_id, 'order_MISMATCH_999');
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Order mismatch: provided order ID%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;
  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 7D]: Wrong order ID allowed fulfill!';
  END IF;

  RAISE NOTICE 'PASS: Scenario 7 - Strict order ID guards enforced across all RPCs';

  -- ==========================================================================
  -- Scenario 8: RPC failure without unsafe fallback (Atomicity check)
  -- ==========================================================================
  -- An invalid payment amount (negative or null) aborts the transaction without persisting
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.record_verified_razorpay_course_fee_payment(
      v_res5_id, 'order_test_res5', 'pay_invalid_amount', -500.00, 'Razorpay Verification API'
    );
  EXCEPTION
    WHEN OTHERS THEN
      v_failed_as_expected := TRUE;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 8]: Invalid payment amount did not abort transaction!';
  END IF;

  PERFORM 1 FROM public.payments WHERE transaction_ref = 'pay_invalid_amount';
  IF FOUND THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 8]: Partial payment persisted despite RPC failure!';
  END IF;

  SELECT status INTO v_status_check FROM public.fee_payment_reservations WHERE id = v_res5_id;
  IF v_status_check != 'active' THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 8]: Reservation state mutated despite aborted RPC!';
  END IF;

  RAISE NOTICE 'PASS: Scenario 8 - RPC failure rolled back cleanly with zero partial mutations';

  -- ==========================================================================
  -- Scenario 9: Preservation of payment ledger, refund & excess accounting
  -- ==========================================================================
  -- Current agreed fee: 50,000.
  -- Payments so far: 10,000 (Scenario 1) + 10,000 (Scenario 6) = 20,000 retained.
  -- Remaining balance: 30,000.
  -- Student captures 45,000 on reservation 6.
  -- Expected: 30,000 retained tuition, 15,000 excess refund queued.
  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res6_id, 'order_test_res6', 'pay_scen9_excess', 45000.00, 'Razorpay Verification API'
  );

  IF (v_rpc_res->>'success')::boolean != TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 9]: Excess payment capture failed: %', v_rpc_res;
  END IF;

  IF (v_rpc_res->>'retained_tuition')::numeric != 30000.00 OR (v_rpc_res->>'excess_refund')::numeric != 15000.00 THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 9]: Accounting partition incorrect: expected 30000 retained, 15000 excess, got: %', v_rpc_res;
  END IF;

  -- Verify excess refund operation was queued in public.fee_refund_operations
  SELECT COUNT(*) INTO v_refund_count
  FROM public.fee_refund_operations
  WHERE refund_amount = 15000.00
    AND refund_type = 'excess_refund'
    AND status = 'pending'
    AND requires_institutional_resolution = TRUE;

  IF v_refund_count < 1 THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 9]: Excess refund operation was not queued in fee_refund_operations';
  END IF;

  RAISE NOTICE 'PASS: Scenario 9 - Tuition partition (30,000) and excess refund (15,000) queued accurately';

  -- ==========================================================================
  -- Scenario 10: Concurrent/Multiple Reservations on the Same Enrollment
  -- ==========================================================================
  -- Enrollment 2 has agreed fee = 50,000.
  -- Reservation 10A captures 30,000.
  -- Reservation 10B captures 30,000.
  -- Due to Level 1 enrollment-level locking:
  -- Payment 10A retains 30,000 tuition (0 excess).
  -- Payment 10B sees the updated balance (20,000 remaining); retains 20,000 tuition and queues 10,000 excess refund.
  -- Total retained tuition = 50,000 (never double-allocated or exceeding agreed fee).
  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res10a_id, 'order_test_res10a', 'pay_scen10_a', 30000.00, 'Razorpay Verification API'
  );

  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'retained_tuition')::numeric != 30000.00 THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 10A]: Payment 10A did not retain expected 30000 tuition: %', v_rpc_res;
  END IF;

  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res10b_id, 'order_test_res10b', 'pay_scen10_b', 30000.00, 'Razorpay Verification API'
  );

  IF (v_rpc_res->>'success')::boolean != TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 10B]: Payment 10B failed: %', v_rpc_res;
  END IF;

  IF (v_rpc_res->>'retained_tuition')::numeric != 20000.00 OR (v_rpc_res->>'excess_refund')::numeric != 10000.00 THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 10B]: Concurrent enrollment payment did not partition correctly under enrollment lock! Expected 20000 retained, 10000 excess; got: %', v_rpc_res;
  END IF;

  RAISE NOTICE 'PASS: Scenario 10 - Multiple reservations on same enrollment serialized under Level 1 lock without double-allocating tuition';

  -- ==========================================================================
  -- Scenario 11: Duplicate Webhook & Verification Requests (Idempotency)
  -- ==========================================================================
  -- Calling record_verified_razorpay_course_fee_payment again with identical details returns idempotent success
  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res10a_id, 'order_test_res10a', 'pay_scen10_a', 30000.00, 'Razorpay Webhook (payment.captured)'
  );

  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'idempotent')::boolean != TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 11]: Replay did not return idempotent: true! Got: %', v_rpc_res;
  END IF;

  RAISE NOTICE 'PASS: Scenario 11 - Duplicate webhook and verification calls handled idempotently';

  -- ==========================================================================
  -- Scenario 12: Unmatched Webhook Capture Reconciliation
  -- ==========================================================================
  -- 12A: Insert an unmatched capture into public.payments (Case 2: student_id is null)
  INSERT INTO public.payments (
    id, transaction_ref, student_id, student_name, course_id, course_name, enrollment_id, payment_request_id,
    amount, currency, payment_method, status, payment_date, verified_by, retained_tuition_amount, excess_unrefunded_amount,
    retained_tuition_paise, excess_unrefunded_paise, raw_provider_payload, created_at, updated_at
  )
  VALUES (
    gen_random_uuid(), 'pay_scen12_unmatched', NULL, NULL, NULL, NULL, NULL, NULL,
    15000.00, 'INR', 'razorpay'::public.payment_method, 'verified'::public.payment_status, NOW(),
    'Razorpay Webhook (Unmatched Capture)', 0.00, 15000.00, 0, 1500000,
    jsonb_build_object('id', 'pay_scen12_unmatched', 'order_id', 'order_test_res12', 'unmatched', true), NOW(), NOW()
  );

  -- 12B: Subsequent verification arrives with valid reservation
  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res12_id, 'order_test_res12', 'pay_scen12_unmatched', 15000.00, 'Razorpay Verification API'
  );

  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'reconciled_unmatched')::boolean != TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 12B]: Unmatched capture was not reconciled! Got: %', v_rpc_res;
  END IF;

  -- 12C: Verify zero duplicate records (exactly 1 record for pay_scen12_unmatched)
  SELECT COUNT(*) INTO v_status_check FROM public.payments WHERE transaction_ref = 'pay_scen12_unmatched';
  IF v_status_check::int != 1 THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 12C]: Duplicate payment records created during unmatched reconciliation!';
  END IF;

  -- 12D: Verify payment is now attributed to student & enrollment
  SELECT * INTO v_pay_record FROM public.payments WHERE transaction_ref = 'pay_scen12_unmatched';
  IF v_pay_record.student_id IS DISTINCT FROM v_student_id OR v_pay_record.enrollment_id IS DISTINCT FROM v_enrollment2_id THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 12D]: Reconciled payment missing student or enrollment attribution!';
  END IF;

  -- 12E: Verify reservation is now fulfilled
  SELECT status INTO v_status_check FROM public.fee_payment_reservations WHERE id = v_res12_id;
  IF v_status_check != 'fulfilled' THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 12E]: Reservation was not fulfilled after unmatched reconciliation!';
  END IF;

  -- 12F: Verify follow-up verification call returns idempotent: true
  v_rpc_res := public.record_verified_razorpay_course_fee_payment(
    v_res12_id, 'order_test_res12', 'pay_scen12_unmatched', 15000.00, 'Razorpay Verification API'
  );

  IF (v_rpc_res->>'success')::boolean != TRUE OR (v_rpc_res->>'idempotent')::boolean != TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 12F]: Replay after unmatched reconciliation failed idempotency check! Got: %', v_rpc_res;
  END IF;

  RAISE NOTICE 'PASS: Scenario 12 - Unmatched webhook capture reconciled in-place with zero duplicate records and verified attribution';

  -- ==========================================================================
  -- Scenario 13: Conflicting Payment Details Rejection
  -- ==========================================================================
  -- 13A: Existing payment replayed against different reservation
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.record_verified_razorpay_course_fee_payment(
      v_res13_id, 'order_test_res13', 'pay_scen1_001', 10000.00, 'Razorpay Verification API'
    );
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Payment conflict: payment pay_scen1_001 is already recorded with conflicting details%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 13A]: Conflicting reservation ID allowed to reuse payment ID!';
  END IF;

  -- 13B: Existing payment replayed with conflicting amount
  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.record_verified_razorpay_course_fee_payment(
      v_res1_id, 'order_test_res1', 'pay_scen1_001', 99999.00, 'Razorpay Verification API'
    );
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Payment conflict: payment pay_scen1_001 is already recorded with conflicting details%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 13B]: Conflicting amount allowed to reuse payment ID!';
  END IF;

  -- 13C: Unmatched payment with conflicting order ID
  INSERT INTO public.payments (
    id, transaction_ref, student_id, student_name, course_id, course_name, enrollment_id, payment_request_id,
    amount, currency, payment_method, status, payment_date, verified_by, retained_tuition_amount, excess_unrefunded_amount,
    retained_tuition_paise, excess_unrefunded_paise, raw_provider_payload, created_at, updated_at
  )
  VALUES (
    gen_random_uuid(), 'pay_scen13_mismatch', NULL, NULL, NULL, NULL, NULL, NULL,
    10000.00, 'INR', 'razorpay'::public.payment_method, 'verified'::public.payment_status, NOW(),
    'Razorpay Webhook (Unmatched Capture)', 0.00, 10000.00, 0, 1000000,
    jsonb_build_object('id', 'pay_scen13_mismatch', 'order_id', 'order_OTHER_ORDER', 'unmatched', true), NOW(), NOW()
  );

  v_failed_as_expected := FALSE;
  BEGIN
    PERFORM public.record_verified_razorpay_course_fee_payment(
      v_res13_id, 'order_test_res13', 'pay_scen13_mismatch', 10000.00, 'Razorpay Verification API'
    );
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Payment conflict: unmatched payment pay_scen13_mismatch order ID%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario 13C]: Unmatched payment with conflicting order ID was reconciled!';
  END IF;

  RAISE NOTICE 'PASS: Scenario 13 - Conflicting payment ID, reservation, order ID, and amount strictly rejected';

  RAISE NOTICE '================================================================';
  RAISE NOTICE '>>> ALL 13 ATOMIC PAYMENT & CONCURRENCY SCENARIOS PASSED <<<';
  RAISE NOTICE '================================================================';
END $$;

ROLLBACK;

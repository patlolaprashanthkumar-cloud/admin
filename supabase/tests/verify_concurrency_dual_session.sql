-- ============================================================================
-- Test Script: verify_concurrency_dual_session.sql
-- Description: Interactive dual-session concurrency test script for PostgreSQL.
--              Demonstrates genuine lock blocking, serial execution, and balance
--              re-evaluation across two independent database connections.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- STEP 0: Run Fixture Setup (Run once before opening sessions)
-- ----------------------------------------------------------------------------
/*
BEGIN;
  DO $$
  DECLARE
    v_admin_id UUID := gen_random_uuid();
    v_student_profile_id UUID := gen_random_uuid();
    v_student_id UUID := gen_random_uuid();
    v_course_id UUID := gen_random_uuid();
    v_enrollment_id UUID := 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'::uuid;
    v_request_id UUID := gen_random_uuid();
    v_res_a UUID := '11111111-2222-3333-4444-555555555555'::uuid;
    v_res_b UUID := '66666666-7777-8888-9999-000000000000'::uuid;
  BEGIN
    INSERT INTO public.profiles (id, email, full_name, role)
    VALUES (v_admin_id, 'admin_conc@iiecm.local', 'Admin', 'admin'),
           (v_student_profile_id, 'student_conc@iiecm.local', 'Student Conc', 'student')
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.students (id, student_id, full_name, email, phone, profile_id)
    VALUES (v_student_id, 'STU-CONC-01', 'Student Conc', 'student_conc@iiecm.local', '+919999999999', v_student_profile_id)
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.courses (id, title, description, category_name, fee, is_tuition_free, status)
    VALUES (v_course_id, 'Concurrency Test Course', 'Mock', 'Fellowship', 50000.00, FALSE, 'published')
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.course_enrollments (id, student_id, course_id, status, agreed_fee, fee_category, enrolled_at)
    VALUES (v_enrollment_id, v_student_id, v_course_id, 'active', 50000.00, 'standard', NOW())
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.fee_payment_requests (id, enrollment_id, student_id, request_number, amount_requested, amount_mode, total_paid_amount, status, due_date, requested_by)
    VALUES (v_request_id, v_enrollment_id, v_student_id, 'REQ-CONC-001', 50000.00, 'flexible', 0.00, 'pending', NOW() + INTERVAL '7 days', v_admin_id)
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.fee_payment_reservations (id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise, razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at)
    VALUES (v_res_a, v_request_id, v_enrollment_id, v_student_id, 30000.00, 3000000, 'order_conc_a', 'rcpt_conc_a', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW())
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.fee_payment_reservations (id, payment_request_id, enrollment_id, student_id, reserved_amount, reserved_amount_paise, razorpay_order_id, receipt_reference, status, expires_at, created_at, updated_at)
    VALUES (v_res_b, v_request_id, v_enrollment_id, v_student_id, 30000.00, 3000000, 'order_conc_b', 'rcpt_conc_b', 'active', NOW() + INTERVAL '15 minutes', NOW(), NOW())
    ON CONFLICT (id) DO NOTHING;
  END $$;
COMMIT;
*/

-- ----------------------------------------------------------------------------
-- STEP 1: TERMINAL 1 (Session A)
-- ----------------------------------------------------------------------------
/*
BEGIN;
-- Executes Payment A (30,000 on 50,000 agreed fee).
-- Acquires Level 1 lock on course_enrollments 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'.
SELECT public.record_verified_razorpay_course_fee_payment(
  '11111111-2222-3333-4444-555555555555'::uuid,
  'order_conc_a',
  'pay_session_1_conc',
  30000.00,
  'Razorpay Verification API'
);

-- Result expected in Session 1:
-- retained_tuition = 30000.00, excess_refund = 0.00, status = verified.
-- DO NOT COMMIT YET. Keep this terminal open while running Terminal 2.
*/

-- ----------------------------------------------------------------------------
-- STEP 2: TERMINAL 2 (Session B) — Run while Session A is still UNCOMMITTED
-- ----------------------------------------------------------------------------
/*
BEGIN;
-- Attempts Payment B (30,000 on the same enrollment).
-- Tries to acquire Level 1 lock on course_enrollments.
-- OBSERVATION: Terminal 2 BLOCKS and waits because Session A holds the row lock!
SELECT public.record_verified_razorpay_course_fee_payment(
  '66666666-7777-8888-9999-000000000000'::uuid,
  'order_conc_b',
  'pay_session_2_conc',
  30000.00,
  'Razorpay Verification API'
);
*/

-- ----------------------------------------------------------------------------
-- STEP 3: TERMINAL 1 (Session A) — Commit
-- ----------------------------------------------------------------------------
/*
COMMIT;
*/

-- ----------------------------------------------------------------------------
-- STEP 4: TERMINAL 2 (Session B) — Observes Unblock & Re-evaluation
-- ----------------------------------------------------------------------------
/*
-- As soon as Terminal 1 commits, Terminal 2 UNBLOCKS instantly!
-- Result in Terminal 2:
-- retained_tuition = 20000.00, excess_refund = 10000.00
-- Total retained tuition = 50,000.00 (exactly matching agreed_fee).
-- Excess refund of 10,000.00 queued in fee_refund_operations.
COMMIT;
*/


-- ============================================================================
-- Migration: 20261126000002_fix_historical_enrollment_agreed_fee.sql
-- Description: Backfill historical course_enrollments agreed_fee and auto-heal
--              legacy enrollments in payment request and checkout reservation RPCs.
--              Add request_id compatibility column to fee_payment_reservations.
-- ============================================================================

-- 1. Ensure fee_payment_reservations has BOTH request_id AND payment_request_id
ALTER TABLE public.fee_payment_reservations 
  ADD COLUMN IF NOT EXISTS request_id UUID REFERENCES public.fee_payment_requests(id) ON DELETE RESTRICT;

-- Populate existing reservation records if any
UPDATE public.fee_payment_reservations
SET request_id = payment_request_id
WHERE request_id IS NULL AND payment_request_id IS NOT NULL;

UPDATE public.fee_payment_reservations
SET payment_request_id = request_id
WHERE payment_request_id IS NULL AND request_id IS NOT NULL;

-- 2. Upgrade trg_fn_course_enrollments_immutability to allow initial snapshot for standard paid courses
CREATE OR REPLACE FUNCTION public.trg_fn_course_enrollments_immutability()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_correction_id UUID;
  v_course RECORD;
  v_is_legitimate_initial_snapshot BOOLEAN := FALSE;
BEGIN
  -- Relational identities are strictly immutable
  IF NEW.course_id IS DISTINCT FROM OLD.course_id THEN
    RAISE EXCEPTION 'course_id is immutable on course_enrollments (id=%)', OLD.id;
  END IF;

  IF NEW.student_id IS DISTINCT FROM OLD.student_id THEN
    RAISE EXCEPTION 'student_id is immutable on course_enrollments (id=%)', OLD.id;
  END IF;

  -- Financial metadata updates are permitted ONLY when authenticated by a valid, unconsumed correction token OR during legitimate initial snapshot
  IF (NEW.agreed_fee IS DISTINCT FROM OLD.agreed_fee
      OR NEW.fee_category IS DISTINCT FROM OLD.fee_category
      OR NEW.waiver_reason IS DISTINCT FROM OLD.waiver_reason
      OR NEW.waiver_approved_by IS DISTINCT FROM OLD.waiver_approved_by
      OR NEW.waiver_approved_at IS DISTINCT FROM OLD.waiver_approved_at) THEN

    -- Permitted initial snapshot when OLD.agreed_fee IS NULL (legacy enrollments created prior to snapshot system)
    IF OLD.agreed_fee IS NULL
       AND NEW.waiver_reason IS NULL AND OLD.waiver_reason IS NULL
       AND NEW.waiver_approved_by IS NULL AND OLD.waiver_approved_by IS NULL
       AND NEW.waiver_approved_at IS NULL AND OLD.waiver_approved_at IS NULL THEN

      SELECT fee, is_tuition_free INTO v_course
      FROM public.courses
      WHERE id = NEW.course_id;

      IF (v_course.is_tuition_free = TRUE AND NEW.agreed_fee = 0.00 AND NEW.fee_category = 'universal_free')
         OR (COALESCE(v_course.is_tuition_free, FALSE) = FALSE AND NEW.agreed_fee = v_course.fee AND NEW.fee_category = 'standard') THEN
        v_is_legitimate_initial_snapshot := TRUE;
      END IF;
    END IF;

    -- All other financial modifications strictly require a valid, unconsumed correction token
    IF NOT v_is_legitimate_initial_snapshot THEN
      IF NEW.last_correction_token IS NULL OR NEW.last_correction_token IS NOT DISTINCT FROM OLD.last_correction_token THEN
        RAISE EXCEPTION 'Enrollment financial metadata is strictly immutable. Corrections must be executed via public.reconcile_enrollment_agreed_fee().';
      END IF;

      -- Verify that the correction token exists in the append-only audit ledger, matches this exact update, and is unconsumed
      SELECT id INTO v_correction_id
      FROM public.course_enrollment_fee_corrections
      WHERE correction_token = NEW.last_correction_token
        AND enrollment_id = NEW.id
        AND new_agreed_fee = NEW.agreed_fee
        AND new_fee_category = NEW.fee_category
        AND is_consumed = FALSE;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Invalid or previously consumed correction token for enrollment %', NEW.id;
      END IF;

      -- Mark token as consumed atomically within this transaction
      UPDATE public.course_enrollment_fee_corrections
      SET is_consumed = TRUE,
          consumed_at = NOW()
      WHERE id = v_correction_id;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- 3. Safe Backfill for Existing Paid Course Enrollments
UPDATE public.course_enrollments ce
SET 
  agreed_fee = c.fee,
  fee_category = 'standard',
  fee_snapshot_at = COALESCE(ce.enrolled_at, NOW())
FROM public.courses c
WHERE ce.course_id = c.id
  AND ce.agreed_fee IS NULL
  AND COALESCE(c.is_tuition_free, FALSE) = FALSE
  AND c.fee > 0.00;

-- 4. Safe Backfill for Any Remaining Free Course Enrollments
UPDATE public.course_enrollments ce
SET 
  agreed_fee = 0.00,
  fee_category = 'universal_free',
  fee_snapshot_at = COALESCE(ce.enrolled_at, NOW())
FROM public.courses c
WHERE ce.course_id = c.id
  AND ce.agreed_fee IS NULL
  AND c.is_tuition_free = TRUE;

-- 5. Update create_fee_payment_request with auto-healing for legacy enrollments
CREATE OR REPLACE FUNCTION public.create_fee_payment_request(
  p_enrollment_id UUID,
  p_amount_requested NUMERIC,
  p_due_date TIMESTAMPTZ,
  p_amount_mode TEXT DEFAULT 'exact',
  p_min_flexible_amount NUMERIC DEFAULT NULL,
  p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id UUID := auth.uid();
  v_enrollment RECORD;
  v_course RECORD;
  v_student RECORD;
  v_total_retained NUMERIC(10,2) := 0.00;
  v_total_tuition_refunds NUMERIC(10,2) := 0.00;
  v_outstanding_balance NUMERIC(10,2) := 0.00;
  v_request_id UUID := gen_random_uuid();
  v_request_number TEXT;
BEGIN
  -- 1. Authorization: Only verified Admins or Super Admins
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_admin_id AND role IN ('super_admin', 'admin')
  ) THEN
    RAISE EXCEPTION 'Access denied: Only administrators can issue fee payment requests';
  END IF;

  -- 2. Validate input parameters
  IF p_amount_requested IS NULL OR p_amount_requested <= 0.00 OR p_amount_requested != ROUND(p_amount_requested, 2) THEN
    RAISE EXCEPTION 'amount_requested must be strictly positive with at most two decimal places';
  END IF;

  IF p_due_date IS NULL OR p_due_date <= NOW() THEN
    RAISE EXCEPTION 'due_date must be in the future';
  END IF;

  IF p_amount_mode NOT IN ('exact', 'flexible') THEN
    RAISE EXCEPTION 'amount_mode must be "exact" or "flexible"';
  END IF;

  IF p_amount_mode = 'flexible' THEN
    IF p_min_flexible_amount IS NULL OR p_min_flexible_amount <= 0.00 OR p_min_flexible_amount != ROUND(p_min_flexible_amount, 2) THEN
      RAISE EXCEPTION 'min_flexible_amount must be positive with at most two decimal places';
    END IF;
    IF p_min_flexible_amount > p_amount_requested THEN
      RAISE EXCEPTION 'min_flexible_amount cannot exceed amount_requested';
    END IF;
  ELSE
    p_min_flexible_amount := NULL;
  END IF;

  -- 3. Strict Global Lock Hierarchy: Lock Level 1 (course_enrollments)
  SELECT * INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = p_enrollment_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Enrollment % not found', p_enrollment_id;
  END IF;

  SELECT id, title, fee, is_tuition_free INTO v_course FROM public.courses WHERE id = v_enrollment.course_id;
  SELECT id, student_id AS code, full_name, profile_id INTO v_student FROM public.students WHERE id = v_enrollment.student_id;

  -- Auto-heal legacy enrollments where agreed_fee is NULL
  IF v_enrollment.agreed_fee IS NULL THEN
    IF COALESCE(v_course.is_tuition_free, FALSE) = TRUE THEN
      UPDATE public.course_enrollments
      SET agreed_fee = 0.00, fee_category = 'universal_free', fee_snapshot_at = COALESCE(enrolled_at, NOW())
      WHERE id = v_enrollment.id;
      v_enrollment.agreed_fee := 0.00;
    ELSE
      UPDATE public.course_enrollments
      SET agreed_fee = COALESCE(v_course.fee, 0.00), fee_category = 'standard', fee_snapshot_at = COALESCE(enrolled_at, NOW())
      WHERE id = v_enrollment.id;
      v_enrollment.agreed_fee := COALESCE(v_course.fee, 0.00);
    END IF;
  END IF;

  -- 4. Calculate current outstanding tuition balance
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

  IF v_outstanding_balance <= 0.00 THEN
    RAISE EXCEPTION 'Cannot issue fee request: Student has zero outstanding tuition liability for this course';
  END IF;

  IF p_amount_requested > v_outstanding_balance THEN
    RAISE EXCEPTION 'amount_requested (₹%) exceeds total outstanding course tuition balance (₹%)',
      p_amount_requested, v_outstanding_balance;
  END IF;

  -- 5. Generate unique request number and insert request (Level 2)
  v_request_number := 'REQ-' || TO_CHAR(NOW(), 'YYYYMMDD') || '-' || SUBSTRING(v_request_id::text, 1, 8);

  INSERT INTO public.fee_payment_requests (
    id,
    enrollment_id,
    student_id,
    request_number,
    amount_requested,
    amount_mode,
    min_flexible_amount,
    total_paid_amount,
    status,
    due_date,
    notes,
    requested_by,
    created_at,
    updated_at
  )
  VALUES (
    v_request_id,
    v_enrollment.id,
    v_student.id,
    v_request_number,
    p_amount_requested,
    p_amount_mode,
    p_min_flexible_amount,
    0.00,
    'pending',
    p_due_date,
    p_notes,
    v_admin_id,
    NOW(),
    NOW()
  );

  -- 6. Atomically emit student notification using valid enum value 'payment'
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
      'Fee Payment Request: ' || COALESCE(v_course.title, 'Course Tuition'),
      'A payment request of ₹' || TO_CHAR(p_amount_requested, 'FM999,999,990.00') || ' has been issued for ' || COALESCE(v_course.title, 'your course') || '. Due date: ' || TO_CHAR(p_due_date, 'DD Mon YYYY') || '.',
      'payment'::public.notification_type,
      FALSE,
      NOW()
    );
  END IF;

  RETURN jsonb_build_object(
    'success', TRUE,
    'request_id', v_request_id,
    'request_number', v_request_number,
    'enrollment_id', v_enrollment.id,
    'student_id', v_student.id,
    'amount_requested', p_amount_requested,
    'due_date', p_due_date
  );
END;
$$;

-- 6. Update create_course_fee_checkout_reservation using payment_request_id
CREATE OR REPLACE FUNCTION public.create_course_fee_checkout_reservation(
  p_request_id UUID,
  p_amount NUMERIC
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id UUID := auth.uid();
  v_enrollment_id UUID;
  v_request RECORD;
  v_enrollment RECORD;
  v_course RECORD;
  v_student RECORD;
  v_total_retained NUMERIC(10,2) := 0.00;
  v_total_tuition_refunds NUMERIC(10,2) := 0.00;
  v_outstanding_balance NUMERIC(10,2) := 0.00;
  v_active_reserved NUMERIC(10,2) := 0.00;
  v_available_balance NUMERIC(10,2) := 0.00;
  v_reservation_id UUID := gen_random_uuid();
  v_receipt_reference TEXT;
  v_amount_paise BIGINT;
  v_expires_at TIMESTAMPTZ := NOW() + INTERVAL '15 minutes';
  v_active_unresolved_refunds_count INT := 0;
BEGIN
  IF p_amount IS NULL OR p_amount <= 0.00 OR p_amount != ROUND(p_amount, 2) THEN
    RAISE EXCEPTION 'Checkout reservation amount must be strictly greater than 0 with at most two decimal places';
  END IF;

  -- 1. Read enrollment_id without locking to determine Level 1 target
  SELECT enrollment_id INTO v_enrollment_id
  FROM public.fee_payment_requests
  WHERE id = p_request_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fee payment request % not found', p_request_id;
  END IF;

  -- 2. Lock Level 1: course_enrollments FOR UPDATE
  SELECT * INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = v_enrollment_id
  FOR UPDATE;

  -- Auto-heal legacy enrollments where agreed_fee is NULL
  IF v_enrollment.agreed_fee IS NULL THEN
    SELECT id, title, fee, is_tuition_free INTO v_course FROM public.courses WHERE id = v_enrollment.course_id;
    IF COALESCE(v_course.is_tuition_free, FALSE) = TRUE THEN
      UPDATE public.course_enrollments
      SET agreed_fee = 0.00, fee_category = 'universal_free', fee_snapshot_at = COALESCE(enrolled_at, NOW())
      WHERE id = v_enrollment.id;
      v_enrollment.agreed_fee := 0.00;
    ELSE
      UPDATE public.course_enrollments
      SET agreed_fee = COALESCE(v_course.fee, 0.00), fee_category = 'standard', fee_snapshot_at = COALESCE(enrolled_at, NOW())
      WHERE id = v_enrollment.id;
      v_enrollment.agreed_fee := COALESCE(v_course.fee, 0.00);
    END IF;
  END IF;

  -- 3. Lock Level 2: fee_payment_requests FOR UPDATE
  SELECT * INTO v_request
  FROM public.fee_payment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_request.status IN ('completed', 'cancelled', 'closed') THEN
    RAISE EXCEPTION 'Fee payment request is % and cannot accept checkouts', v_request.status;
  END IF;

  SELECT s.id, s.student_id AS code, s.full_name, s.email, s.phone
  INTO v_student
  FROM public.students s
  WHERE s.id = v_request.student_id;

  -- Authorization check: Caller must be Super Admin, Admin, or the owning Student
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_caller_id AND role IN ('super_admin', 'admin')
  ) THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.students
      WHERE id = v_request.student_id AND profile_id = v_caller_id
    ) THEN
      RAISE EXCEPTION 'Access denied: You do not own this fee payment request';
    END IF;
  END IF;

  -- Expire stale reservations
  UPDATE public.fee_payment_reservations
  SET status = 'expired', updated_at = NOW()
  WHERE status = 'active'
    AND expires_at < NOW();

  -- Block checkout if active unresolved refunds exist on this enrollment
  SELECT COUNT(*) INTO v_active_unresolved_refunds_count
  FROM public.fee_refund_operations
  WHERE enrollment_id = v_enrollment.id
    AND status IN ('pending', 'initiated', 'gateway_processing', 'manual_action_required', 'failed_action_required');

  IF v_active_unresolved_refunds_count > 0 THEN
    RAISE EXCEPTION 'Checkout blocked: Active unresolved refund is currently pending on this enrollment.';
  END IF;

  -- Calculate real-time outstanding tuition balance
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

  v_outstanding_balance := GREATEST(
    0.00,
    COALESCE(v_enrollment.agreed_fee, 0.00)
      - (v_total_retained - v_total_tuition_refunds)
  );

  IF v_outstanding_balance <= 0.00 THEN
    RAISE EXCEPTION 'Course fee obligation is already fully settled (outstanding balance: 0.00)';
  END IF;

  -- Check remaining unfulfilled request liability
  IF (v_request.total_paid_amount + p_amount) > v_request.amount_requested THEN
    RAISE EXCEPTION 'Checkout amount ₹% exceeds remaining request liability (₹%)',
      p_amount, (v_request.amount_requested - v_request.total_paid_amount);
  END IF;

  -- Calculate active reservations across ALL requests belonging to this enrollment
  SELECT COALESCE(SUM(reserved_amount), 0.00)
  INTO v_active_reserved
  FROM public.fee_payment_reservations
  WHERE enrollment_id = v_enrollment.id
    AND status = 'active'
    AND expires_at >= NOW();

  v_available_balance := GREATEST(0.00, v_outstanding_balance - v_active_reserved);

  IF p_amount > v_available_balance THEN
    RAISE EXCEPTION 'Requested checkout amount (₹%) exceeds available unreserved balance (₹%). Active checkout reservation holds these funds.',
      p_amount, v_available_balance;
  END IF;

  IF v_request.amount_mode = 'exact' AND p_amount != v_request.amount_requested THEN
    RAISE EXCEPTION 'Exact payment mode requires checkout amount to match requested sum of ₹%', v_request.amount_requested;
  ELSIF v_request.amount_mode = 'flexible' THEN
    IF p_amount > v_request.amount_requested THEN
      RAISE EXCEPTION 'Flexible payment amount cannot exceed request ceiling of ₹%', v_request.amount_requested;
    END IF;
    IF v_request.min_flexible_amount IS NOT NULL AND p_amount < v_request.min_flexible_amount THEN
      RAISE EXCEPTION 'Flexible payment amount cannot be less than minimum allowed instalment of ₹%', v_request.min_flexible_amount;
    END IF;
  END IF;

  v_receipt_reference := 'rcpt_' || REPLACE(v_reservation_id::text, '-', '');
  v_amount_paise := (p_amount * 100)::BIGINT;

  -- Insert Level 3 reservation (using canonical payment_request_id)
  INSERT INTO public.fee_payment_reservations (
    id,
    payment_request_id,
    enrollment_id,
    student_id,
    reserved_amount,
    reserved_amount_paise,
    razorpay_order_id,
    receipt_reference,
    status,
    expires_at,
    created_at,
    updated_at
  )
  VALUES (
    v_reservation_id,
    v_request.id,
    v_enrollment.id,
    v_student.id,
    p_amount,
    v_amount_paise,
    'order_pending_' || v_receipt_reference,
    v_receipt_reference,
    'active',
    v_expires_at,
    NOW(),
    NOW()
  );

  RETURN jsonb_build_object(
    'success', TRUE,
    'reservation_id', v_reservation_id,
    'payment_request_id', v_request.id,
    'request_id', v_request.id,
    'enrollment_id', v_enrollment.id,
    'student_id', v_student.id,
    'student_code', v_student.code,
    'student_name', v_student.full_name,
    'amount', p_amount,
    'amount_paise', v_amount_paise,
    'receipt_reference', v_receipt_reference,
    'expires_at', v_expires_at
  );
END;
$$;

-- Grant execution privileges
REVOKE ALL ON FUNCTION public.create_fee_payment_request(UUID, NUMERIC, TIMESTAMPTZ, TEXT, NUMERIC, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_fee_payment_request(UUID, NUMERIC, TIMESTAMPTZ, TEXT, NUMERIC, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.create_course_fee_checkout_reservation(UUID, NUMERIC) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_course_fee_checkout_reservation(UUID, NUMERIC) TO authenticated, service_role;

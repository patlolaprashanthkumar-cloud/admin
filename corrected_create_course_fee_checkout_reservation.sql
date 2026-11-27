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

-- Migration: 20261125000002_harden_invoice_deletion_guardrails.sql
-- Description: Phase 1A.2 — Harden Student Deletion Guardrails for Billing Invoices & Checkout Reservations
--
-- Security & Integrity Safeguards:
-- 1. Hardened Foreign Key Constraints (ON DELETE RESTRICT):
--    - public.invoices: Strictly restricts deletion of student records if any billing invoices exist.
--    - public.invoice_payments: Strictly restricts deletion of invoices or payments if allocations exist.
--    - public.invoice_payment_reservations: Strictly restricts deletion of students if reservations exist.
-- 2. Extended Student Deletion Eligibility RPC (public.check_student_deletion_eligibility):
--    - Audits public.invoices as a first-class protected ledger dependency.
--    - Formulates transparent blocking reasons if invoice records are found.
--    - Exposes invoice counts in structured administrative responses.
-- 3. Extended Atomic Safe Deletion RPC (public.safe_delete_student):
--    - Evaluates invoice dependencies inside transaction advisory lock and FOR UPDATE row lock.
--    - Halts irreversible deletion attempts with PROTECTED_DEPENDENCIES_EXIST if invoices exist.

-- ============================================================================
-- 1. Hardened Foreign Key Constraints (Physical Relational Safeguards)
-- ============================================================================

-- A. Harden public.invoices -> public.students (ON DELETE RESTRICT)
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'invoices_student_id_fkey'
      AND conrelid = 'public.invoices'::regclass
  ) THEN
    ALTER TABLE public.invoices
      DROP CONSTRAINT invoices_student_id_fkey;
  END IF;

  ALTER TABLE public.invoices
    ADD CONSTRAINT invoices_student_id_fkey
    FOREIGN KEY (student_id)
    REFERENCES public.students(id)
    ON DELETE RESTRICT;
END $$;

COMMENT ON CONSTRAINT invoices_student_id_fkey ON public.invoices IS
  'Guarantees institutional financial ledger immutability by restricting student deletion if invoices exist.';

-- B. Harden public.invoice_payments -> public.invoices (ON DELETE RESTRICT)
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'invoice_payments_invoice_id_fkey'
      AND conrelid = 'public.invoice_payments'::regclass
  ) THEN
    ALTER TABLE public.invoice_payments
      DROP CONSTRAINT invoice_payments_invoice_id_fkey;
  END IF;

  ALTER TABLE public.invoice_payments
    ADD CONSTRAINT invoice_payments_invoice_id_fkey
    FOREIGN KEY (invoice_id)
    REFERENCES public.invoices(id)
    ON DELETE RESTRICT;
END $$;

COMMENT ON CONSTRAINT invoice_payments_invoice_id_fkey ON public.invoice_payments IS
  'Protects payment settlement history by restricting invoice deletion if payment allocations exist.';

-- C. Harden public.invoice_payments -> public.payments (ON DELETE RESTRICT)
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'invoice_payments_payment_id_fkey'
      AND conrelid = 'public.invoice_payments'::regclass
  ) THEN
    ALTER TABLE public.invoice_payments
      DROP CONSTRAINT invoice_payments_payment_id_fkey;
  END IF;

  ALTER TABLE public.invoice_payments
    ADD CONSTRAINT invoice_payments_payment_id_fkey
    FOREIGN KEY (payment_id)
    REFERENCES public.payments(id)
    ON DELETE RESTRICT;
END $$;

COMMENT ON CONSTRAINT invoice_payments_payment_id_fkey ON public.invoice_payments IS
  'Protects transaction allocation links by restricting payment record deletion while allocated to an invoice.';

-- D. Harden public.invoice_payment_reservations -> public.students (ON DELETE RESTRICT)
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'invoice_payment_reservations_student_id_fkey'
      AND conrelid = 'public.invoice_payment_reservations'::regclass
  ) THEN
    ALTER TABLE public.invoice_payment_reservations
      DROP CONSTRAINT invoice_payment_reservations_student_id_fkey;
  END IF;

  ALTER TABLE public.invoice_payment_reservations
    ADD CONSTRAINT invoice_payment_reservations_student_id_fkey
    FOREIGN KEY (student_id)
    REFERENCES public.students(id)
    ON DELETE RESTRICT;
END $$;

COMMENT ON CONSTRAINT invoice_payment_reservations_student_id_fkey ON public.invoice_payment_reservations IS
  'Guarantees checkout integrity by restricting student deletion if payment reservations exist.';

-- ============================================================================
-- 2. Updated Student Deletion Eligibility RPC
-- ============================================================================

CREATE OR REPLACE FUNCTION public.check_student_deletion_eligibility(p_student_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_student RECORD;
  v_payments_count INTEGER := 0;
  v_invoices_count INTEGER := 0;
  v_enrollments_count INTEGER := 0;
  v_assessment_results_count INTEGER := 0;
  v_subscriptions_count INTEGER := 0;
  v_career_appointments_count INTEGER := 0;
  v_career_action_plans_count INTEGER := 0;
  v_notifications_count INTEGER := 0;
  v_student_categories_count INTEGER := 0;
  v_lesson_progress_count INTEGER := 0;
  v_live_class_attendees_count INTEGER := 0;
  v_assignment_submissions_count INTEGER := 0;
  v_activity_logs_count INTEGER := 0;
  v_is_eligible BOOLEAN := FALSE;
  v_reasons JSONB := '[]'::JSONB;
BEGIN
  -- 1. Server-Side Authorization Check
  IF NOT public.is_admin_or_super() THEN
    RAISE EXCEPTION 'Access denied. Only authorized administrators can check student deletion eligibility.';
  END IF;

  -- 2. Validate student existence
  SELECT * INTO v_student
  FROM public.students
  WHERE id = p_student_id;

  IF NOT FOUND THEN
    -- Check if a deletion recovery record exists for this student ID
    IF EXISTS (SELECT 1 FROM public.student_deletion_records WHERE student_id = p_student_id) THEN
      RETURN jsonb_build_object(
        'exists', FALSE,
        'is_eligible', FALSE,
        'student_id', p_student_id,
        'has_recovery_record', TRUE,
        'reasons', jsonb_build_array('Student database row has already been deleted. A durable recovery record exists for Auth cleanup.'),
        'counts', jsonb_build_object()
      );
    END IF;

    RETURN jsonb_build_object(
      'exists', FALSE,
      'is_eligible', FALSE,
      'student_id', p_student_id,
      'has_recovery_record', FALSE,
      'reasons', jsonb_build_array('Student record does not exist.'),
      'counts', jsonb_build_object()
    );
  END IF;

  -- 3. Query all protected relationship tables
  SELECT COUNT(*) INTO v_payments_count FROM public.payments WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_invoices_count FROM public.invoices WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_enrollments_count FROM public.course_enrollments WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_assessment_results_count FROM public.assessment_results WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_subscriptions_count FROM public.student_subscriptions WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_career_appointments_count FROM public.career_appointments WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_career_action_plans_count FROM public.career_action_plans WHERE student_id = p_student_id;

  -- 4. Check personal notifications linked to the student profile
  IF v_student.profile_id IS NOT NULL THEN
    SELECT COUNT(*) INTO v_notifications_count
    FROM public.notifications
    WHERE user_id = v_student.profile_id;
  END IF;

  -- 5. Query optional tables
  IF to_regclass('public.student_categories') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.student_categories WHERE student_id = $1'
      INTO v_student_categories_count USING p_student_id;
  END IF;

  IF to_regclass('public.lesson_progress') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.lesson_progress WHERE student_id = $1'
      INTO v_lesson_progress_count USING p_student_id;
  END IF;

  IF to_regclass('public.live_class_attendees') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.live_class_attendees WHERE student_id = $1'
      INTO v_live_class_attendees_count USING p_student_id;
  END IF;

  IF to_regclass('public.assignment_submissions') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.assignment_submissions WHERE student_id = $1'
      INTO v_assignment_submissions_count USING p_student_id;
  END IF;

  IF to_regclass('public.activity_logs') IS NOT NULL AND v_student.profile_id IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.activity_logs WHERE admin_id = $1'
      INTO v_activity_logs_count USING v_student.profile_id;
  END IF;

  -- 6. Evaluate blocking dependencies
  IF v_payments_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      format('Student has %s recorded financial payment transaction(s). Institutional compliance requires keeping financial ledgers.', v_payments_count)
    );
  END IF;

  IF v_invoices_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      format('Student has %s billing invoice record(s) on file. Accounting compliance regulations mandate preserving billing and invoice ledgers.', v_invoices_count)
    );
  END IF;

  IF v_enrollments_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      format('Student has %s course enrollment record(s). Deletion would erase academic enrollment tracking.', v_enrollments_count)
    );
  END IF;

  IF v_assessment_results_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      format('Student has %s completed assessment examination result(s). Deletion would erase graded evaluations.', v_assessment_results_count)
    );
  END IF;

  IF v_subscriptions_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      format('Student has %s active or historical subscription record(s).', v_subscriptions_count)
    );
  END IF;

  IF v_career_appointments_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      format('Student has %s career counseling appointment(s).', v_career_appointments_count)
    );
  END IF;

  IF v_career_action_plans_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      'Student has a career action plan on record.'
    );
  END IF;

  IF v_lesson_progress_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      format('Student has %s lesson progress record(s).', v_lesson_progress_count)
    );
  END IF;

  IF v_live_class_attendees_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      format('Student has attended or registered for %s live class webinar(s).', v_live_class_attendees_count)
    );
  END IF;

  IF v_assignment_submissions_count > 0 THEN
    v_reasons := v_reasons || jsonb_build_array(
      format('Student has submitted %s assignment coursework item(s).', v_assignment_submissions_count)
    );
  END IF;

  -- Eligibility is TRUE ONLY IF all critical academic, financial, billing, advisory, and progress records are ZERO
  IF v_payments_count = 0
     AND v_invoices_count = 0
     AND v_enrollments_count = 0
     AND v_assessment_results_count = 0
     AND v_subscriptions_count = 0
     AND v_career_appointments_count = 0
     AND v_career_action_plans_count = 0
     AND v_lesson_progress_count = 0
     AND v_live_class_attendees_count = 0
     AND v_assignment_submissions_count = 0 THEN
    v_is_eligible := TRUE;
    v_reasons := jsonb_build_array(
      'Student has zero dependent financial, billing, academic, advisory, or progress records. Account is eligible for safe permanent deletion via the Super Admin Edge Function.'
    );
    IF v_student_categories_count > 0 OR v_notifications_count > 0 THEN
      v_reasons := v_reasons || jsonb_build_array(
        format('Disposable records (%s category stream assignment(s), %s personal in-app notification(s)) will be automatically cleaned up during deletion.', v_student_categories_count, v_notifications_count)
      );
    END IF;
  END IF;

  -- 7. Return structured audit payload
  RETURN jsonb_build_object(
    'exists', TRUE,
    'student_id', p_student_id,
    'student_code', v_student.student_id,
    'full_name', v_student.full_name,
    'email', v_student.email,
    'account_status', v_student.account_status,
    'profile_id', v_student.profile_id,
    'is_eligible', v_is_eligible,
    'reasons', v_reasons,
    'counts', jsonb_build_object(
      'payments', v_payments_count,
      'invoices', v_invoices_count,
      'course_enrollments', v_enrollments_count,
      'assessment_results', v_assessment_results_count,
      'student_subscriptions', v_subscriptions_count,
      'career_appointments', v_career_appointments_count,
      'career_action_plans', v_career_action_plans_count,
      'notifications', v_notifications_count,
      'student_categories', v_student_categories_count,
      'lesson_progress', v_lesson_progress_count,
      'live_class_attendees', v_live_class_attendees_count,
      'assignment_submissions', v_assignment_submissions_count,
      'activity_logs', v_activity_logs_count
    ),
    'blocking_dependencies', jsonb_build_object(
      'has_payments', (v_payments_count > 0),
      'has_invoices', (v_invoices_count > 0),
      'has_enrollments', (v_enrollments_count > 0),
      'has_assessments', (v_assessment_results_count > 0),
      'has_subscriptions', (v_subscriptions_count > 0),
      'has_career_records', (v_career_appointments_count > 0 OR v_career_action_plans_count > 0),
      'has_progress', (v_lesson_progress_count > 0),
      'has_live_attendance', (v_live_class_attendees_count > 0),
      'has_assignment_submissions', (v_assignment_submissions_count > 0)
    ),
    'recommendation', CASE
      WHEN v_is_eligible THEN 'PERMIT_HARD_DELETE_VIA_EDGE_FUNCTION'
      ELSE 'DEACTIVATE_OR_SUSPEND'
    END
  );
END;
$$;

COMMENT ON FUNCTION public.check_student_deletion_eligibility(UUID) IS
  'Performs an administrative audit of all dependencies linked to a student, including invoices, and determines deletion safety.';

REVOKE ALL ON FUNCTION public.check_student_deletion_eligibility(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.check_student_deletion_eligibility(UUID) TO authenticated, service_role;

-- ============================================================================
-- 3. Updated Safe Student Deletion RPC (public.safe_delete_student)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.safe_delete_student(p_student_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_student RECORD;
  v_payments_count INT := 0;
  v_invoices_count INT := 0;
  v_enrollments_count INT := 0;
  v_assessments_count INT := 0;
  v_subscriptions_count INT := 0;
  v_career_appointments_count INT := 0;
  v_career_action_plans_count INT := 0;
  v_lesson_progress_count INT := 0;
  v_live_class_attendees_count INT := 0;
  v_assignment_submissions_count INT := 0;
  v_categories_count INT := 0;
  v_notifications_count INT := 0;
  v_deletion_record_id UUID;
  v_admin_id UUID;
BEGIN
  -- 1. Authorization: Only verified Super Admins can execute
  IF NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Access denied. Super Admin authority is strictly required to permanently delete student records.';
  END IF;

  v_admin_id := auth.uid();

  -- 2. Concurrency Protection:
  -- A. Acquire transaction-level advisory lock on student UUID hash
  PERFORM pg_advisory_xact_lock(hashtext('safe_delete_student_' || p_student_id::text));

  -- B. Lock the target student row FOR UPDATE
  SELECT * INTO v_student
  FROM public.students
  WHERE id = p_student_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'STUDENT_NOT_FOUND',
      'message', 'Student record does not exist or has already been removed.'
    );
  END IF;

  -- Prevent Super Admin from deleting their own linked account
  IF v_student.profile_id IS NOT NULL AND v_student.profile_id = v_admin_id THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'SELF_DELETION_PROHIBITED',
      'message', 'Super Administrators cannot delete their own account.'
    );
  END IF;

  -- 3. Re-verify ALL protected dependencies within the locked transaction
  SELECT COUNT(*) INTO v_payments_count FROM public.payments WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_invoices_count FROM public.invoices WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_enrollments_count FROM public.course_enrollments WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_assessments_count FROM public.assessment_results WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_subscriptions_count FROM public.student_subscriptions WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_career_appointments_count FROM public.career_appointments WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_career_action_plans_count FROM public.career_action_plans WHERE student_id = p_student_id;

  IF to_regclass('public.lesson_progress') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.lesson_progress WHERE student_id = $1'
      INTO v_lesson_progress_count USING p_student_id;
  END IF;

  IF to_regclass('public.live_class_attendees') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.live_class_attendees WHERE student_id = $1'
      INTO v_live_class_attendees_count USING p_student_id;
  END IF;

  IF to_regclass('public.assignment_submissions') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.assignment_submissions WHERE student_id = $1'
      INTO v_assignment_submissions_count USING p_student_id;
  END IF;

  -- If ANY protected academic, financial, or billing dependency exists, REJECT deletion immediately
  IF v_payments_count > 0
     OR v_invoices_count > 0
     OR v_enrollments_count > 0
     OR v_assessments_count > 0
     OR v_subscriptions_count > 0
     OR v_career_appointments_count > 0
     OR v_career_action_plans_count > 0
     OR v_lesson_progress_count > 0
     OR v_live_class_attendees_count > 0
     OR v_assignment_submissions_count > 0 THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'PROTECTED_DEPENDENCIES_EXIST',
      'message', format('Student "%s" (%s) cannot be deleted because protected academic, financial, or billing records exist. Deactivate or suspend the account instead.', v_student.full_name, v_student.student_id),
      'counts', jsonb_build_object(
        'payments', v_payments_count,
        'invoices', v_invoices_count,
        'course_enrollments', v_enrollments_count,
        'assessment_results', v_assessments_count,
        'student_subscriptions', v_subscriptions_count,
        'career_appointments', v_career_appointments_count,
        'career_action_plans', v_career_action_plans_count,
        'lesson_progress', v_lesson_progress_count,
        'live_class_attendees', v_live_class_attendees_count,
        'assignment_submissions', v_assignment_submissions_count
      )
    );
  END IF;

  -- 4. Create durable pre-deletion recovery record in public.student_deletion_records
  INSERT INTO public.student_deletion_records (
    student_id,
    student_code,
    profile_id,
    email,
    full_name,
    status,
    requested_by,
    created_at,
    updated_at
  )
  VALUES (
    p_student_id,
    v_student.student_id,
    v_student.profile_id,
    LOWER(v_student.email),
    v_student.full_name,
    'db_deleted',
    v_admin_id,
    NOW(),
    NOW()
  )
  RETURNING id INTO v_deletion_record_id;

  -- 5. Clean up genuinely disposable junction and transient personal records
  IF to_regclass('public.student_categories') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.student_categories WHERE student_id = $1'
      USING p_student_id;
    GET DIAGNOSTICS v_categories_count = ROW_COUNT;
  END IF;

  IF v_student.profile_id IS NOT NULL THEN
    DELETE FROM public.notifications WHERE user_id = v_student.profile_id;
    GET DIAGNOSTICS v_notifications_count = ROW_COUNT;
  END IF;

  -- 6. Perform physical deletion of public.students row
  -- Protected by physical ON DELETE RESTRICT on invoices, payments, enrollments, assessments, reservations, etc.
  DELETE FROM public.students WHERE id = p_student_id;

  -- 7. Return structured operational payload
  RETURN jsonb_build_object(
    'success', TRUE,
    'deletion_record_id', v_deletion_record_id,
    'student_id', p_student_id,
    'student_code', v_student.student_id,
    'profile_id', v_student.profile_id,
    'email', LOWER(v_student.email),
    'full_name', v_student.full_name,
    'disposable_cleaned', jsonb_build_object(
      'student_categories', v_categories_count,
      'personal_notifications', v_notifications_count
    ),
    'message', format('Student "%s" (%s) database records have been permanently deleted.', v_student.full_name, v_student.student_id)
  );
END;
$$;

COMMENT ON FUNCTION public.safe_delete_student(UUID) IS
  'Performs an atomic, dependency-guarded deletion of a student and creates a durable Auth deletion recovery record, strictly guarding against invoice or payment history deletion.';

REVOKE ALL ON FUNCTION public.safe_delete_student(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.safe_delete_student(UUID) TO authenticated, service_role;

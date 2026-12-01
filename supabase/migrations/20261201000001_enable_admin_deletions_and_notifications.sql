-- Migration: 20261201000001_enable_admin_deletions_and_notifications.sql
-- Description:
--   1. Enables reliable administrative deletion of categories, courses (even with enrolled students or assigned categories),
--      and students (even with enrolled courses, categories, progress, assessments, or fee records).
--   2. Enhances notifications schema & RLS with target_role, course_id, per-user broadcast read receipts (notification_reads),
--      and SECURITY DEFINER dispatch/read RPCs for Admin, Instructor, and Student apps.

-- ============================================================================
-- PART 1: CATEGORY, COURSE, AND STUDENT DELETION SUPPORT
-- ============================================================================

-- 1A. Ensure course_categories grants & FK behavior allow safe detachment
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'courses_category_id_fkey'
      AND conrelid = 'public.courses'::regclass
  ) THEN
    ALTER TABLE public.courses DROP CONSTRAINT courses_category_id_fkey;
  END IF;

  ALTER TABLE public.courses
    ADD CONSTRAINT courses_category_id_fkey
    FOREIGN KEY (category_id)
    REFERENCES public.course_categories(id)
    ON DELETE SET NULL;
END $$;

GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.course_categories TO authenticated;
GRANT ALL ON TABLE public.course_categories TO service_role;

-- 1B. Atomic Safe Category Deletion RPC
CREATE OR REPLACE FUNCTION public.safe_delete_category(p_category_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cat RECORD;
  v_detached_courses INT := 0;
  v_detached_students INT := 0;
  v_detached_instructors INT := 0;
  v_admin_name TEXT;
BEGIN
  IF NOT public.is_admin_or_super() THEN
    RAISE EXCEPTION 'Access denied. Only administrators can delete course categories.';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('safe_delete_category_' || p_category_id::text));

  SELECT * INTO v_cat
  FROM public.course_categories
  WHERE id = p_category_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'CATEGORY_NOT_FOUND',
      'message', 'Category does not exist or has already been removed.'
    );
  END IF;

  -- Detach courses belonging to this category so courses remain accessible
  UPDATE public.courses
  SET
    category_id = NULL,
    category_name = 'Uncategorized',
    updated_at = NOW()
  WHERE category_id = p_category_id;
  GET DIAGNOSTICS v_detached_courses = ROW_COUNT;

  -- Clean up student & instructor category assignments
  IF to_regclass('public.student_categories') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.student_categories WHERE category_id = $1'
      USING p_category_id;
    GET DIAGNOSTICS v_detached_students = ROW_COUNT;
  END IF;

  IF to_regclass('public.instructor_categories') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.instructor_categories WHERE category_id = $1'
      USING p_category_id;
    GET DIAGNOSTICS v_detached_instructors = ROW_COUNT;
  END IF;

  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'students' AND column_name = 'category_id'
  ) THEN
    EXECUTE 'UPDATE public.students SET category_id = NULL WHERE category_id = $1'
      USING p_category_id;
  END IF;

  DELETE FROM public.course_categories WHERE id = p_category_id;

  SELECT COALESCE(full_name, email, 'Administrator') INTO v_admin_name
  FROM public.profiles
  WHERE id = auth.uid();

  IF to_regclass('public.activity_logs') IS NOT NULL THEN
    INSERT INTO public.activity_logs (admin_id, admin_name, action, target, metadata)
    VALUES (
      auth.uid(),
      COALESCE(v_admin_name, 'Administrator'),
      'DELETE_CATEGORY',
      v_cat.name,
      jsonb_build_object(
        'category_id', p_category_id,
        'category_name', v_cat.name,
        'detached_courses', v_detached_courses,
        'detached_students', v_detached_students,
        'detached_instructors', v_detached_instructors
      )
    );
  END IF;

  RETURN jsonb_build_object(
    'success', TRUE,
    'category_id', p_category_id,
    'deleted_name', v_cat.name,
    'detached_courses', v_detached_courses,
    'message', format('Category "%s" permanently deleted (%s courses detached).', v_cat.name, v_detached_courses)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.safe_delete_category(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.safe_delete_category(UUID) TO authenticated, service_role;

-- 1C. Update invoice immutability triggers so controlled admin deletion RPCs can clean up
CREATE OR REPLACE FUNCTION public.trg_fn_enforce_invoice_immutability()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF current_setting('app.bypass_immutability_for_admin_delete', true) = 'true' THEN
      RETURN OLD;
    END IF;
    IF OLD.status != 'draft' THEN
      RAISE EXCEPTION 'Cannot delete invoice "%" with status "%". Invoices that have been issued, paid, or cancelled are immutable financial records.',
        OLD.invoice_number, OLD.status;
    END IF;
    RETURN OLD;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.invoice_number IS DISTINCT FROM OLD.invoice_number THEN
      RAISE EXCEPTION 'Invoice reference number (%) is immutable and cannot be altered.', OLD.invoice_number;
    END IF;

    IF NEW.student_id IS DISTINCT FROM OLD.student_id THEN
      RAISE EXCEPTION 'Student assignment on invoice "%" cannot be modified.', OLD.invoice_number;
    END IF;

    IF OLD.status IN ('issued', 'partially_paid', 'paid', 'overdue', 'cancelled') THEN
      IF NEW.subtotal IS DISTINCT FROM OLD.subtotal
         OR NEW.discount_amount IS DISTINCT FROM OLD.discount_amount
         OR NEW.tax_amount IS DISTINCT FROM OLD.tax_amount
         OR NEW.total_amount IS DISTINCT FROM OLD.total_amount
         OR NEW.currency IS DISTINCT FROM OLD.currency
         OR NEW.issue_date IS DISTINCT FROM OLD.issue_date THEN
        RAISE EXCEPTION 'Cannot modify financial amounts, currency, or issue date on invoice "%" in status "%". Issued invoices are immutable.',
          OLD.invoice_number, OLD.status;
      END IF;
    END IF;

    IF OLD.status = 'cancelled' AND NEW.status != 'cancelled' THEN
      RAISE EXCEPTION 'Invoice "%" has been cancelled and cannot be reopened.', OLD.invoice_number;
    END IF;

    IF NEW.status = 'cancelled' AND OLD.status != 'cancelled' THEN
      IF OLD.status = 'paid' THEN
        RAISE EXCEPTION 'Invoice "%" is fully paid and cannot be cancelled. Issue a refund or credit adjustment instead.', OLD.invoice_number;
      END IF;

      IF EXISTS (
        SELECT 1 FROM public.invoice_payments ip
        JOIN public.payments p ON p.id = ip.payment_id
        WHERE ip.invoice_id = OLD.id
          AND p.status = 'verified'
      ) THEN
        RAISE EXCEPTION 'Cannot cancel invoice "%" while verified payment allocations exist. Reverse allocations or refund payments prior to cancellation.',
          OLD.invoice_number;
      END IF;

      IF NEW.cancellation_reason IS NULL OR length(trim(NEW.cancellation_reason)) = 0 THEN
        RAISE EXCEPTION 'Cancellation reason is mandatory when cancelling invoice "%".', OLD.invoice_number;
      END IF;

      IF NEW.cancelled_at IS NULL THEN
        NEW.cancelled_at := NOW();
      END IF;
    END IF;

    IF NEW.status IN ('issued', 'partially_paid', 'paid', 'overdue') AND OLD.status = 'draft' THEN
      IF NEW.issued_at IS NULL THEN
        NEW.issued_at := NOW();
      END IF;
    END IF;

    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_fn_enforce_invoice_items_immutability()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice_status TEXT;
  v_invoice_number TEXT;
BEGIN
  IF TG_OP = 'DELETE' AND current_setting('app.bypass_immutability_for_admin_delete', true) = 'true' THEN
    RETURN OLD;
  END IF;

  SELECT status::TEXT, invoice_number INTO v_invoice_status, v_invoice_number
  FROM public.invoices
  WHERE id = COALESCE(NEW.invoice_id, OLD.invoice_id);

  IF v_invoice_status IS NOT NULL AND v_invoice_status != 'draft' THEN
    RAISE EXCEPTION 'Cannot modify line items on invoice "%". Line items are immutable because the invoice is in "%" status.',
      v_invoice_number, v_invoice_status;
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

-- 1D. Atomic Course Deletion RPC (deletes course even when enrolled students, category, classes, or assessments exist)
CREATE OR REPLACE FUNCTION public.safe_delete_course(p_course_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_course RECORD;
  v_enrollments_count INT := 0;
  v_modules_count INT := 0;
  v_lessons_count INT := 0;
  v_enrollment_ids UUID[];
  v_module_ids UUID[];
  v_lesson_ids UUID[];
  v_admin_name TEXT;
BEGIN
  IF NOT public.is_admin_or_super() THEN
    RAISE EXCEPTION 'Access denied. Only administrators can delete courses.';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('safe_delete_course_' || p_course_id::text));

  SELECT * INTO v_course
  FROM public.courses
  WHERE id = p_course_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'COURSE_NOT_FOUND',
      'message', 'Course does not exist or has already been removed.'
    );
  END IF;

  SET LOCAL app.bypass_immutability_for_admin_delete = 'true';

  SELECT COALESCE(array_agg(id), ARRAY[]::UUID[]) INTO v_enrollment_ids
  FROM public.course_enrollments
  WHERE course_id = p_course_id;
  v_enrollments_count := COALESCE(array_length(v_enrollment_ids, 1), 0);

  SELECT COALESCE(array_agg(id), ARRAY[]::UUID[]) INTO v_module_ids
  FROM public.course_modules
  WHERE course_id = p_course_id;
  v_modules_count := COALESCE(array_length(v_module_ids, 1), 0);

  IF v_modules_count > 0 THEN
    SELECT COALESCE(array_agg(id), ARRAY[]::UUID[]) INTO v_lesson_ids
    FROM public.course_lessons
    WHERE module_id = ANY(v_module_ids);
    v_lessons_count := COALESCE(array_length(v_lesson_ids, 1), 0);
  ELSE
    v_lesson_ids := ARRAY[]::UUID[];
  END IF;

  -- Clean up lesson progress & lesson assignment submissions
  IF v_lessons_count > 0 THEN
    IF to_regclass('public.lesson_progress') IS NOT NULL THEN
      EXECUTE 'DELETE FROM public.lesson_progress WHERE lesson_id = ANY($1)' USING v_lesson_ids;
    END IF;
    IF to_regclass('public.assignment_submissions') IS NOT NULL THEN
      EXECUTE 'DELETE FROM public.assignment_submissions WHERE lesson_id = ANY($1)' USING v_lesson_ids;
    END IF;
  END IF;

  -- Clean up standalone course assignments if table exists
  IF to_regclass('public.assignments') IS NOT NULL THEN
    IF to_regclass('public.assignment_submissions') IS NOT NULL THEN
      EXECUTE 'DELETE FROM public.assignment_submissions WHERE assignment_id IN (SELECT id FROM public.assignments WHERE course_id = $1)' USING p_course_id;
    END IF;
    EXECUTE 'DELETE FROM public.assignments WHERE course_id = $1' USING p_course_id;
  END IF;

  -- Clean up live classes & attendees for this course
  IF to_regclass('public.live_class_attendees') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.live_class_attendees WHERE live_class_id IN (SELECT id FROM public.live_classes WHERE course_id = $1)' USING p_course_id;
  END IF;
  DELETE FROM public.live_classes WHERE course_id = p_course_id;

  -- Clean up assessment course mappings
  IF to_regclass('public.assessment_course_assignments') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.assessment_course_assignments WHERE course_id = $1' USING p_course_id;
  END IF;

  -- Detach payments & clean enrollment-scoped fee records so enrollments can be removed cleanly
  IF v_enrollments_count > 0 THEN
    IF to_regclass('public.payment_reconciliations') IS NOT NULL THEN
      EXECUTE 'DELETE FROM public.payment_reconciliations WHERE enrollment_id = ANY($1)' USING v_enrollment_ids;
    END IF;
    IF to_regclass('public.fee_refund_operations') IS NOT NULL THEN
      EXECUTE 'DELETE FROM public.fee_refund_operations WHERE enrollment_id = ANY($1)' USING v_enrollment_ids;
    END IF;
    IF to_regclass('public.fee_payment_reservations') IS NOT NULL THEN
      EXECUTE 'DELETE FROM public.fee_payment_reservations WHERE enrollment_id = ANY($1)' USING v_enrollment_ids;
    END IF;
    IF to_regclass('public.payments') IS NOT NULL THEN
      EXECUTE 'UPDATE public.payments SET course_id = NULL, enrollment_id = NULL, payment_request_id = NULL WHERE course_id = $1 OR enrollment_id = ANY($2)'
        USING p_course_id, v_enrollment_ids;
    END IF;
    IF to_regclass('public.fee_payment_requests') IS NOT NULL THEN
      EXECUTE 'DELETE FROM public.fee_payment_requests WHERE enrollment_id = ANY($1)' USING v_enrollment_ids;
    END IF;
  ELSE
    IF to_regclass('public.payments') IS NOT NULL THEN
      EXECUTE 'UPDATE public.payments SET course_id = NULL WHERE course_id = $1' USING p_course_id;
    END IF;
  END IF;

  -- Clean notifications pointing to this course
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'notifications' AND column_name = 'course_id'
  ) THEN
    EXECUTE 'UPDATE public.notifications SET course_id = NULL WHERE course_id = $1' USING p_course_id;
  END IF;

  -- Delete enrollments, lessons, modules, and course
  DELETE FROM public.course_enrollments WHERE course_id = p_course_id;
  IF v_lessons_count > 0 THEN
    DELETE FROM public.course_lessons WHERE id = ANY(v_lesson_ids);
  END IF;
  IF v_modules_count > 0 THEN
    DELETE FROM public.course_modules WHERE id = ANY(v_module_ids);
  END IF;
  DELETE FROM public.courses WHERE id = p_course_id;

  SELECT COALESCE(full_name, email, 'Administrator') INTO v_admin_name
  FROM public.profiles
  WHERE id = auth.uid();

  IF to_regclass('public.activity_logs') IS NOT NULL THEN
    INSERT INTO public.activity_logs (admin_id, admin_name, action, target, metadata)
    VALUES (
      auth.uid(),
      COALESCE(v_admin_name, 'Administrator'),
      'DELETE_COURSE',
      v_course.title,
      jsonb_build_object(
        'course_id', p_course_id,
        'course_title', v_course.title,
        'deleted_enrollments_count', v_enrollments_count,
        'deleted_modules_count', v_modules_count,
        'deleted_lessons_count', v_lessons_count,
        'timestamp', NOW()
      )
    );
  END IF;

  RETURN jsonb_build_object(
    'success', TRUE,
    'course_id', p_course_id,
    'deleted_title', v_course.title,
    'deleted_enrollments_count', v_enrollments_count,
    'deleted_modules_count', v_modules_count,
    'deleted_lessons_count', v_lessons_count,
    'message', format('Course "%s" and its associated records (%s enrollments, %s modules, %s lessons) have been permanently deleted.', v_course.title, v_enrollments_count, v_modules_count, v_lessons_count)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.safe_delete_course(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.safe_delete_course(UUID) TO authenticated, service_role;

-- 1E. Allow Admins & Super Admins to delete students even when enrolled in courses
CREATE OR REPLACE FUNCTION public.check_student_deletion_eligibility(p_student_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_student RECORD;
  v_enrollments_count INT := 0;
  v_payments_count INT := 0;
  v_invoices_count INT := 0;
BEGIN
  IF NOT public.is_admin_or_super() THEN
    RAISE EXCEPTION 'Access denied. Only authorized administrators can check student deletion eligibility.';
  END IF;

  SELECT * INTO v_student FROM public.students WHERE id = p_student_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'exists', FALSE,
      'is_eligible', FALSE,
      'student_id', p_student_id,
      'reasons', jsonb_build_array('Student record does not exist.'),
      'counts', jsonb_build_object()
    );
  END IF;

  SELECT COUNT(*) INTO v_enrollments_count FROM public.course_enrollments WHERE student_id = p_student_id;
  SELECT COUNT(*) INTO v_payments_count FROM public.payments WHERE student_id = p_student_id;
  IF to_regclass('public.invoices') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.invoices WHERE student_id = $1' INTO v_invoices_count USING p_student_id;
  END IF;

  RETURN jsonb_build_object(
    'exists', TRUE,
    'student_id', p_student_id,
    'student_code', v_student.student_id,
    'full_name', v_student.full_name,
    'email', v_student.email,
    'account_status', v_student.account_status,
    'profile_id', v_student.profile_id,
    'is_eligible', TRUE,
    'reasons', jsonb_build_array('Student is eligible for permanent deletion by administrator.'),
    'counts', jsonb_build_object(
      'course_enrollments', v_enrollments_count,
      'payments', v_payments_count,
      'invoices', v_invoices_count
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.check_student_deletion_eligibility(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_student_deletion_eligibility(UUID) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.safe_delete_student(p_student_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_admin_id UUID := auth.uid();
  v_student RECORD;
  v_deletion_record_id UUID;
  v_enrollments_count INT := 0;
  v_categories_count INT := 0;
  v_notifications_count INT := 0;
BEGIN
  IF NOT public.is_admin_or_super() THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'PERMISSION_DENIED',
      'message', 'Only Administrators can perform student deletion.'
    );
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('safe_delete_student_' || p_student_id::text));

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

  IF v_student.profile_id IS NOT NULL AND v_student.profile_id = v_admin_id THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'SELF_DELETION_PROHIBITED',
      'message', 'Administrators cannot delete their own account.'
    );
  END IF;

  SET LOCAL app.bypass_immutability_for_admin_delete = 'true';

  -- Create durable recovery record for Auth user deletion
  IF to_regclass('public.student_deletion_records') IS NOT NULL THEN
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
  END IF;

  -- Clean up student learning, assessment, attendance, and career dependencies
  IF to_regclass('public.lesson_progress') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.lesson_progress WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.assignment_submissions') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.assignment_submissions WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.assessment_results') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.assessment_results WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.live_class_attendees') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.live_class_attendees WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.career_appointments') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.career_appointments WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.career_action_plans') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.career_action_plans WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.student_subscriptions') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.student_subscriptions WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.student_categories') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.student_categories WHERE student_id = $1' USING p_student_id;
    GET DIAGNOSTICS v_categories_count = ROW_COUNT;
  END IF;

  -- Clean up notifications linked to the student profile
  IF v_student.profile_id IS NOT NULL THEN
    IF to_regclass('public.notification_reads') IS NOT NULL THEN
      EXECUTE 'DELETE FROM public.notification_reads WHERE user_id = $1' USING v_student.profile_id;
    END IF;
    IF to_regclass('public.notifications') IS NOT NULL THEN
      EXECUTE 'DELETE FROM public.notifications WHERE user_id = $1' USING v_student.profile_id;
      GET DIAGNOSTICS v_notifications_count = ROW_COUNT;
    END IF;
  END IF;

  -- Clean up invoices & fee workflow tables, and anonymize payments ledger
  IF to_regclass('public.invoice_payments') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.invoice_payments WHERE invoice_id IN (SELECT id FROM public.invoices WHERE student_id = $1)' USING p_student_id;
  END IF;
  IF to_regclass('public.invoice_payment_reservations') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.invoice_payment_reservations WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.invoice_items') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.invoice_items WHERE invoice_id IN (SELECT id FROM public.invoices WHERE student_id = $1)' USING p_student_id;
  END IF;
  IF to_regclass('public.invoices') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.invoices WHERE student_id = $1' USING p_student_id;
  END IF;

  IF to_regclass('public.payment_reconciliations') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.payment_reconciliations WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.fee_refund_operations') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.fee_refund_operations WHERE student_id = $1' USING p_student_id;
  END IF;
  IF to_regclass('public.fee_payment_reservations') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.fee_payment_reservations WHERE student_id = $1' USING p_student_id;
  END IF;

  IF to_regclass('public.payments') IS NOT NULL THEN
    EXECUTE 'UPDATE public.payments SET student_id = NULL, enrollment_id = NULL, payment_request_id = NULL, course_id = NULL WHERE student_id = $1' USING p_student_id;
  END IF;

  IF to_regclass('public.fee_payment_requests') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.fee_payment_requests WHERE student_id = $1' USING p_student_id;
  END IF;

  -- Remove course enrollments & student record
  DELETE FROM public.course_enrollments WHERE student_id = p_student_id;
  GET DIAGNOSTICS v_enrollments_count = ROW_COUNT;

  DELETE FROM public.students WHERE id = p_student_id;

  RETURN jsonb_build_object(
    'success', TRUE,
    'deletion_record_id', v_deletion_record_id,
    'deleted_student_id', p_student_id,
    'student_id', p_student_id,
    'student_code', v_student.student_id,
    'profile_id', v_student.profile_id,
    'email', LOWER(v_student.email),
    'full_name', v_student.full_name,
    'deleted_enrollments', v_enrollments_count,
    'disposable_cleaned', jsonb_build_object(
      'student_categories', v_categories_count,
      'personal_notifications', v_notifications_count,
      'course_enrollments', v_enrollments_count
    ),
    'message', format('Student "%s" (%s) and associated enrollments have been permanently removed.', v_student.full_name, v_student.student_id)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.safe_delete_student(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.safe_delete_student(UUID) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_student_deletion_recovery_record(p_student_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_record RECORD;
BEGIN
  IF NOT public.is_admin_or_super() THEN
    RAISE EXCEPTION 'Access denied. Administrator authority is required.';
  END IF;

  SELECT * INTO v_record
  FROM public.student_deletion_records
  WHERE student_id = p_student_id
  ORDER BY created_at DESC
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('exists', FALSE);
  END IF;

  RETURN jsonb_build_object(
    'exists', TRUE,
    'id', v_record.id,
    'student_id', v_record.student_id,
    'student_code', v_record.student_code,
    'profile_id', v_record.profile_id,
    'email', v_record.email,
    'full_name', v_record.full_name,
    'status', v_record.status,
    'error_message', v_record.error_message,
    'retry_count', v_record.retry_count,
    'created_at', v_record.created_at,
    'completed_at', v_record.completed_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.update_student_deletion_status(
  p_record_id UUID,
  p_status TEXT,
  p_error_message TEXT DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_admin_or_super() THEN
    RAISE EXCEPTION 'Access denied. Administrator authority is required.';
  END IF;

  UPDATE public.student_deletion_records
  SET
    status = p_status,
    error_message = p_error_message,
    completed_at = CASE WHEN p_status = 'completed' THEN NOW() ELSE completed_at END,
    retry_count = CASE WHEN p_status = 'failed_auth' THEN retry_count + 1 ELSE retry_count END,
    updated_at = NOW()
  WHERE id = p_record_id;

  RETURN FOUND;
END;
$$;

-- ============================================================================
-- PART 2: STUDENT, INSTRUCTOR & ADMIN NOTIFICATIONS RELIABILITY
-- ============================================================================

-- 2A. Add role targeting & optional course scope to public.notifications
ALTER TABLE public.notifications
  ADD COLUMN IF NOT EXISTS target_role TEXT DEFAULT 'all',
  ADD COLUMN IF NOT EXISTS course_id UUID REFERENCES public.courses(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_notifications_target_role ON public.notifications(target_role);
CREATE INDEX IF NOT EXISTS idx_notifications_course_id ON public.notifications(course_id);
CREATE INDEX IF NOT EXISTS idx_notifications_created_at ON public.notifications(created_at DESC);

-- 2B. Per-user read receipts table for broadcast notifications (user_id IS NULL)
CREATE TABLE IF NOT EXISTS public.notification_reads (
  notification_id UUID NOT NULL REFERENCES public.notifications(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  read_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (notification_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_notification_reads_user ON public.notification_reads(user_id);

ALTER TABLE public.notification_reads ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users read own notification receipts" ON public.notification_reads;
CREATE POLICY "Users read own notification receipts"
  ON public.notification_reads
  FOR SELECT
  TO authenticated
  USING (user_id = auth.uid() OR public.is_admin_or_super());

DROP POLICY IF EXISTS "Users insert own notification receipts" ON public.notification_reads;
CREATE POLICY "Users insert own notification receipts"
  ON public.notification_reads
  FOR INSERT
  TO authenticated
  WITH CHECK (user_id = auth.uid());

GRANT SELECT, INSERT, DELETE ON TABLE public.notification_reads TO authenticated;
GRANT ALL ON TABLE public.notification_reads TO service_role;

-- 2C. Refined Notifications RLS Policies
DROP POLICY IF EXISTS "Users read their personal or system-wide notifications" ON public.notifications;
DROP POLICY IF EXISTS "Users read their personal or role-scoped notifications" ON public.notifications;
CREATE POLICY "Users read their personal or role-scoped notifications"
  ON public.notifications
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR user_id = auth.uid()
    OR (
      user_id IS NULL
      AND (
        (
          public.get_auth_role() = 'instructor'
          AND COALESCE(target_role, 'all') IN ('all', 'instructor')
          AND type NOT IN ('payment', 'student')
        )
        OR (
          COALESCE(public.get_auth_role(), 'student') = 'student'
          AND COALESCE(target_role, 'all') IN ('all', 'student')
          AND type != 'instructor'
        )
      )
    )
  );

-- 2D. Mark single or all notifications as read (works for both personal & broadcasts!)
CREATE OR REPLACE FUNCTION public.mark_notification_read(p_notification_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_notif RECORD;
BEGIN
  IF v_uid IS NULL THEN
    RETURN FALSE;
  END IF;

  SELECT id, user_id INTO v_notif FROM public.notifications WHERE id = p_notification_id;
  IF NOT FOUND THEN
    RETURN FALSE;
  END IF;

  IF v_notif.user_id = v_uid OR public.is_admin_or_super() THEN
    UPDATE public.notifications SET read = TRUE WHERE id = p_notification_id;
  END IF;

  INSERT INTO public.notification_reads (notification_id, user_id, read_at)
  VALUES (p_notification_id, v_uid, NOW())
  ON CONFLICT (notification_id, user_id) DO NOTHING;

  RETURN TRUE;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_notification_read(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_notification_read(UUID) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.mark_all_notifications_read()
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_role TEXT := COALESCE(public.get_auth_role(), 'student');
  v_count INT := 0;
BEGIN
  IF v_uid IS NULL THEN
    RETURN 0;
  END IF;

  IF public.is_admin_or_super() THEN
    UPDATE public.notifications SET read = TRUE WHERE read = FALSE;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
  END IF;

  UPDATE public.notifications
  SET read = TRUE
  WHERE user_id = v_uid AND read = FALSE;
  GET DIAGNOSTICS v_count = ROW_COUNT;

  INSERT INTO public.notification_reads (notification_id, user_id, read_at)
  SELECT n.id, v_uid, NOW()
  FROM public.notifications n
  WHERE n.user_id IS NULL
    AND (
      (v_role = 'instructor' AND COALESCE(n.target_role, 'all') IN ('all', 'instructor') AND n.type NOT IN ('payment', 'student'))
      OR (v_role != 'instructor' AND COALESCE(n.target_role, 'all') IN ('all', 'student') AND n.type != 'instructor')
    )
  ON CONFLICT (notification_id, user_id) DO NOTHING;

  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_all_notifications_read() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_all_notifications_read() TO authenticated, service_role;

-- 2E. Dispatch Course-Scoped Notification RPC (usable by Admins & Instructors assigned to the course/category)
CREATE OR REPLACE FUNCTION public.dispatch_course_notification(
  p_course_id UUID,
  p_title TEXT,
  p_message TEXT,
  p_type public.notification_type DEFAULT 'class',
  p_priority public.notification_priority DEFAULT 'high',
  p_action_url TEXT DEFAULT NULL,
  p_include_instructor BOOLEAN DEFAULT TRUE
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_is_admin BOOLEAN := public.is_admin_or_super();
  v_course RECORD;
  v_inserted INT := 0;
  v_rows INT := 0;
  v_instructor_profile_id UUID;
BEGIN
  IF NOT v_is_admin AND NOT public.instructor_has_course_access(p_course_id) THEN
    RAISE EXCEPTION 'Access denied. You do not have permission to send notifications for this course.';
  END IF;

  SELECT id, instructor_id INTO v_course FROM public.courses WHERE id = p_course_id;
  IF NOT FOUND THEN
    RETURN 0;
  END IF;

  -- Notify all actively enrolled students (using profile_id -> auth.users.id)
  INSERT INTO public.notifications (user_id, title, message, type, priority, read, action_url, target_role, course_id)
  SELECT DISTINCT
    s.profile_id,
    p_title,
    p_message,
    p_type,
    p_priority,
    FALSE,
    p_action_url,
    'student',
    p_course_id
  FROM public.course_enrollments ce
  JOIN public.students s ON s.id = ce.student_id
  WHERE ce.course_id = p_course_id
    AND ce.status = 'active'
    AND s.profile_id IS NOT NULL;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  v_inserted := v_inserted + v_rows;

  -- Notify assigned instructor if requested and caller is admin (or different from instructor)
  IF p_include_instructor AND v_course.instructor_id IS NOT NULL THEN
    SELECT profile_id INTO v_instructor_profile_id
    FROM public.instructors
    WHERE id = v_course.instructor_id;

    IF v_instructor_profile_id IS NOT NULL AND v_instructor_profile_id IS DISTINCT FROM auth.uid() THEN
      INSERT INTO public.notifications (user_id, title, message, type, priority, read, action_url, target_role, course_id)
      VALUES (
        v_instructor_profile_id,
        p_title,
        p_message,
        'instructor',
        p_priority,
        FALSE,
        p_action_url,
        'instructor',
        p_course_id
      );
      v_inserted := v_inserted + 1;
    END IF;
  END IF;

  RETURN v_inserted;
END;
$$;

REVOKE ALL ON FUNCTION public.dispatch_course_notification(UUID, TEXT, TEXT, public.notification_type, public.notification_priority, TEXT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.dispatch_course_notification(UUID, TEXT, TEXT, public.notification_type, public.notification_priority, TEXT, BOOLEAN) TO authenticated, service_role;

-- 2F. Admin Broadcast Dispatch RPC (to 'all', 'student', or 'instructor')
CREATE OR REPLACE FUNCTION public.dispatch_role_broadcast(
  p_target_role TEXT,
  p_title TEXT,
  p_message TEXT,
  p_type public.notification_type DEFAULT 'system',
  p_priority public.notification_priority DEFAULT 'medium',
  p_action_url TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id UUID;
BEGIN
  IF NOT public.is_admin_or_super() THEN
    RAISE EXCEPTION 'Access denied. Only administrators can send broadcasts.';
  END IF;

  INSERT INTO public.notifications (user_id, title, message, type, priority, read, action_url, target_role)
  VALUES (
    NULL,
    p_title,
    p_message,
    p_type,
    p_priority,
    FALSE,
    p_action_url,
    COALESCE(NULLIF(trim(p_target_role), ''), 'all')
  )
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.dispatch_role_broadcast(TEXT, TEXT, TEXT, public.notification_type, public.notification_priority, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.dispatch_role_broadcast(TEXT, TEXT, TEXT, public.notification_type, public.notification_priority, TEXT) TO authenticated, service_role;

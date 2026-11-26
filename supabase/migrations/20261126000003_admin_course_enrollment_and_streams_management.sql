-- ============================================================================
-- Migration: 20261126000003_admin_course_enrollment_and_streams_management.sql
-- Description:
-- 1. Explicit DELETE RLS policy for admins on public.course_enrollments
-- 2. Create atomic RPC public.manage_student_streams_and_courses to manage
--    assigned streams and multi-course enrollments safely without breaking
--    financial foreign keys or unique constraints.
-- ============================================================================

-- 1. Explicit DELETE RLS policy for Admins on public.course_enrollments
DROP POLICY IF EXISTS "Admins delete unreferenced enrollments" ON public.course_enrollments;
CREATE POLICY "Admins delete unreferenced enrollments"
  ON public.course_enrollments
  FOR DELETE
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  );

-- 2. RPC to atomically synchronize student categories and course enrollments
CREATE OR REPLACE FUNCTION public.manage_student_streams_and_courses(
  p_student_id UUID,
  p_category_ids UUID[],
  p_course_ids UUID[]
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_role TEXT;
  v_student_exists BOOLEAN;
  v_cat_id UUID;
  v_course_id UUID;
  v_rec RECORD;
  v_has_financials BOOLEAN;
  v_primary_cat_name TEXT;
  v_assigned_cat_count INT := 0;
  v_active_course_count INT := 0;
BEGIN
  -- A. Authorization verification
  SELECT role INTO v_caller_role
  FROM public.profiles
  WHERE id = auth.uid();

  IF v_caller_role IS NULL OR v_caller_role NOT IN ('super_admin', 'admin') THEN
    RAISE EXCEPTION 'Access denied: Only administrators can manage student streams and course registrations.';
  END IF;

  -- B. Verify student existence
  SELECT EXISTS (
    SELECT 1 FROM public.students WHERE id = p_student_id
  ) INTO v_student_exists;

  IF NOT v_student_exists THEN
    RAISE EXCEPTION 'Student record not found for id: %', p_student_id;
  END IF;

  -- C. Synchronize student_categories
  -- Remove categories no longer selected
  IF p_category_ids IS NULL OR array_length(p_category_ids, 1) IS NULL THEN
    DELETE FROM public.student_categories
    WHERE student_id = p_student_id;
  ELSE
    DELETE FROM public.student_categories
    WHERE student_id = p_student_id
      AND category_id != ALL(p_category_ids);

    -- Insert newly selected categories
    FOREACH v_cat_id IN ARRAY p_category_ids LOOP
      IF NOT EXISTS (
        SELECT 1 FROM public.student_categories
        WHERE student_id = p_student_id AND category_id = v_cat_id
      ) THEN
        INSERT INTO public.student_categories (student_id, category_id, created_at)
        VALUES (p_student_id, v_cat_id, NOW());
      END IF;
    END LOOP;

    -- Update preferred_category on public.students for legacy backwards compatibility
    SELECT name INTO v_primary_cat_name
    FROM public.course_categories
    WHERE id = p_category_ids[1];

    IF v_primary_cat_name IS NOT NULL THEN
      UPDATE public.students
      SET preferred_category = v_primary_cat_name,
          updated_at = NOW()
      WHERE id = p_student_id;
    END IF;
  END IF;

  -- D. Synchronize course_enrollments
  -- 1. Handle course activations and new enrollments
  IF p_course_ids IS NOT NULL AND array_length(p_course_ids, 1) > 0 THEN
    FOREACH v_course_id IN ARRAY p_course_ids LOOP
      -- Check if enrollment already exists (active or dropped)
      SELECT id, status INTO v_rec
      FROM public.course_enrollments
      WHERE student_id = p_student_id AND course_id = v_course_id;

      IF FOUND THEN
        IF v_rec.status != 'active' THEN
          UPDATE public.course_enrollments
          SET status = 'active'
          WHERE id = v_rec.id;
        END IF;
      ELSE
        -- Insert new active enrollment (trigger will automatically snapshot agreed_fee)
        INSERT INTO public.course_enrollments (
          student_id,
          course_id,
          status,
          enrolled_at
        ) VALUES (
          p_student_id,
          v_course_id,
          'active',
          NOW()
        );
      END IF;
    END LOOP;
  END IF;

  -- 2. Handle courses to remove (active enrollments not in p_course_ids)
  FOR v_rec IN
    SELECT id, course_id, status
    FROM public.course_enrollments
    WHERE student_id = p_student_id
      AND (p_course_ids IS NULL OR array_length(p_course_ids, 1) IS NULL OR course_id != ALL(p_course_ids))
      AND status = 'active'
  LOOP
    -- Check if enrollment has associated payments, fee requests, or refunds
    v_has_financials := FALSE;

    IF EXISTS (SELECT 1 FROM public.payments WHERE enrollment_id = v_rec.id) THEN
      v_has_financials := TRUE;
    ELSIF EXISTS (SELECT 1 FROM public.fee_payment_requests WHERE enrollment_id = v_rec.id) THEN
      v_has_financials := TRUE;
    ELSIF EXISTS (SELECT 1 FROM public.fee_refund_operations WHERE enrollment_id = v_rec.id) THEN
      v_has_financials := TRUE;
    ELSIF EXISTS (SELECT 1 FROM public.fee_payment_reservations WHERE enrollment_id = v_rec.id) THEN
      v_has_financials := TRUE;
    END IF;

    IF v_has_financials THEN
      -- Mark as dropped so financial ledger remains immutable
      UPDATE public.course_enrollments
      SET status = 'dropped'
      WHERE id = v_rec.id;
    ELSE
      -- Cleanly delete unreferenced enrollment record
      DELETE FROM public.course_enrollments
      WHERE id = v_rec.id;
    END IF;
  END LOOP;

  -- E. Gather summary
  SELECT COUNT(*) INTO v_assigned_cat_count
  FROM public.student_categories
  WHERE student_id = p_student_id;

  SELECT COUNT(*) INTO v_active_course_count
  FROM public.course_enrollments
  WHERE student_id = p_student_id AND status = 'active';

  RETURN jsonb_build_object(
    'success', TRUE,
    'student_id', p_student_id,
    'assigned_categories_count', v_assigned_cat_count,
    'active_courses_count', v_active_course_count,
    'message', 'Streams and courses synchronized successfully.'
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.manage_student_streams_and_courses(UUID, UUID[], UUID[]) TO authenticated;

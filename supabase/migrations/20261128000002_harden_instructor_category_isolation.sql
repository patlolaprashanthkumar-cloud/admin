-- Migration: 20261128000002_harden_instructor_category_isolation.sql
-- Description: Forward-only migration addressing Security Audit Gaps 1, 2, and 3:
-- 1. Drops exact legacy policy "Instructors edit their own assigned courses" on public.courses.
-- 2. Eliminates instructor_id ownership bypass in public.instructor_has_course_access(),
--    public.courses read/update policies, and live classes policies so category assignment
--    in public.instructor_categories is strictly required for instructor course management.
-- 3. Hardens recorded video classes immutability using LOWER(type) != 'video' on course_lessons.

-- Returns the student record ID for the current authenticated session
-- Used by RLS policies to evaluate student ownership without cyclic subqueries
CREATE OR REPLACE FUNCTION public.get_auth_student_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT id FROM public.students
  WHERE profile_id = auth.uid()
  LIMIT 1;
$$;

-- Determines whether the current instructor can view the given student record
-- Evaluated via SECURITY DEFINER to break mutual recursion between course_enrollments and students
CREATE OR REPLACE FUNCTION public.instructor_can_view_student(p_student_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT (
    public.get_auth_instructor_id() IS NOT NULL
    AND (
      EXISTS (
        SELECT 1 FROM public.course_enrollments ce
        WHERE ce.student_id = p_student_id
          AND public.instructor_has_course_access(ce.course_id)
      )
      OR EXISTS (
        SELECT 1 FROM public.student_categories sc
        WHERE sc.student_id = p_student_id
          AND public.instructor_has_category_access(sc.category_id)
      )
    )
  );
$$;

-- ============================================================================
-- 1. Eliminate Category Bypass in Helper Function
-- ============================================================================

CREATE OR REPLACE FUNCTION public.instructor_has_course_access(p_course_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.courses c
    WHERE c.id = p_course_id
      AND c.category_id IS NOT NULL
      AND public.instructor_has_category_access(c.category_id)
  );
$$;

-- ============================================================================
-- 2. Drop Legacy Course Policy & Harden Course RLS
-- ============================================================================

-- GAP 1: Drop exact legacy policy from 20261028000003
DROP POLICY IF EXISTS "Instructors edit their own assigned courses" ON public.courses;

-- GAP 2: Remove instructor_id ownership bypass from courses SELECT and UPDATE
DROP POLICY IF EXISTS "Read published courses" ON public.courses;
DROP POLICY IF EXISTS "Courses read access policy" ON public.courses;
CREATE POLICY "Courses read access policy"
  ON public.courses
  FOR SELECT
  TO authenticated, anon
  USING (
    public.is_admin_or_super()
    OR (
      public.get_auth_instructor_id() IS NOT NULL
      AND category_id IS NOT NULL
      AND public.instructor_has_category_access(category_id)
    )
    OR (
      public.get_auth_instructor_id() IS NULL
      AND status = 'published'
    )
  );

DROP POLICY IF EXISTS "Instructors update their assigned courses" ON public.courses;
CREATE POLICY "Instructors update their assigned courses"
  ON public.courses
  FOR UPDATE
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      category_id IS NOT NULL
      AND public.instructor_has_category_access(category_id)
    )
  )
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      category_id IS NOT NULL
      AND public.instructor_has_category_access(category_id)
    )
  );

-- Protect existing recordings: Instructors cannot delete modules that contain recorded video classes
DROP POLICY IF EXISTS "Manage course modules" ON public.course_modules;

DROP POLICY IF EXISTS "Instructors insert course modules" ON public.course_modules;
CREATE POLICY "Instructors insert course modules"
  ON public.course_modules
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_admin_or_super()
    OR public.instructor_has_course_access(course_id)
  );

DROP POLICY IF EXISTS "Instructors update course modules" ON public.course_modules;
CREATE POLICY "Instructors update course modules"
  ON public.course_modules
  FOR UPDATE
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR public.instructor_has_course_access(course_id)
  )
  WITH CHECK (
    public.is_admin_or_super()
    OR public.instructor_has_course_access(course_id)
  );

DROP POLICY IF EXISTS "Instructors delete course modules without video recordings" ON public.course_modules;
CREATE POLICY "Instructors delete course modules without video recordings"
  ON public.course_modules
  FOR DELETE
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      public.instructor_has_course_access(course_id)
      AND NOT EXISTS (
        SELECT 1 FROM public.course_lessons l
        WHERE l.module_id = course_modules.id
          AND LOWER(l.type::text) = 'video'
      )
    )
  );

-- ============================================================================
-- 3. GAP 3: Harden Immutability of Recorded Video Lessons
-- ============================================================================

DROP POLICY IF EXISTS "Instructors update non-video lessons" ON public.course_lessons;
CREATE POLICY "Instructors update non-video lessons"
  ON public.course_lessons
  FOR UPDATE
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      LOWER(type::text) != 'video'
      AND EXISTS (
        SELECT 1 FROM public.course_modules m
        WHERE m.id = module_id
          AND public.instructor_has_course_access(m.course_id)
      )
    )
  )
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      LOWER(type::text) != 'video'
      AND EXISTS (
        SELECT 1 FROM public.course_modules m
        WHERE m.id = module_id
          AND public.instructor_has_course_access(m.course_id)
      )
    )
  );

DROP POLICY IF EXISTS "Instructors delete non-video lessons" ON public.course_lessons;
CREATE POLICY "Instructors delete non-video lessons"
  ON public.course_lessons
  FOR DELETE
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      LOWER(type::text) != 'video'
      AND EXISTS (
        SELECT 1 FROM public.course_modules m
        WHERE m.id = module_id
          AND public.instructor_has_course_access(m.course_id)
      )
    )
  );

-- ============================================================================
-- 4. Harden Live Classes Management Policy
-- ============================================================================

DROP POLICY IF EXISTS "Instructors manage their assigned live classes" ON public.live_classes;
CREATE POLICY "Instructors manage their assigned live classes"
  ON public.live_classes
  FOR ALL
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      instructor_id = public.get_auth_instructor_id()
      AND public.instructor_has_course_access(course_id)
    )
  )
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      instructor_id = public.get_auth_instructor_id()
      AND public.instructor_has_course_access(course_id)
    )
  );

DROP POLICY IF EXISTS "Enrolled students view live classes for their courses" ON public.live_classes;
CREATE POLICY "Enrolled students view live classes for their courses"
  ON public.live_classes
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      public.get_auth_instructor_id() IS NOT NULL
      AND public.instructor_has_course_access(course_id)
    )
    OR (
      public.get_auth_student_id() IS NOT NULL
      AND (
        course_id IN (
          SELECT ce.course_id FROM public.course_enrollments ce
          WHERE ce.student_id = public.get_auth_student_id()
        )
        OR course_id IN (
          SELECT c.id FROM public.courses c
          JOIN public.student_categories sc ON sc.category_id = c.category_id
          WHERE sc.student_id = public.get_auth_student_id()
        )
      )
    )
  );

-- ============================================================================
-- 5. Student Roster Visibility & Enrollment Policies (Recursion-Safe)
-- ============================================================================

-- Decouple course_enrollments <-> students mutual recursion:
-- 1. Students view their own enrollments via SECURITY DEFINER helper function
DROP POLICY IF EXISTS "Students view their own enrollments" ON public.course_enrollments;
CREATE POLICY "Students view their own enrollments"
  ON public.course_enrollments
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR student_id = public.get_auth_student_id()
  );

-- 2. Allow instructors to view enrollments in courses they teach
DROP POLICY IF EXISTS "Instructors view enrollments in their courses" ON public.course_enrollments;
CREATE POLICY "Instructors view enrollments in their courses"
  ON public.course_enrollments
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      public.get_auth_instructor_id() IS NOT NULL
      AND public.instructor_has_course_access(course_id)
    )
  );

-- 3. Allow instructors to view students who are enrolled in courses or categories they teach
-- Evaluated via SECURITY DEFINER helper function to break cyclic RLS query plan
DROP POLICY IF EXISTS "Instructors view students in their assigned categories or courses" ON public.students;
CREATE POLICY "Instructors view students in their assigned categories or courses"
  ON public.students
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR public.instructor_can_view_student(id)
  );

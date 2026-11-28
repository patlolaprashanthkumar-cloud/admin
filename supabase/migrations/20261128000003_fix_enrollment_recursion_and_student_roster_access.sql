-- Migration: 20261128000003_fix_enrollment_recursion_and_student_roster_access.sql
-- Description: Hardens and completely resolves PostgreSQL RLS infinite recursion (code 42P17)
-- between public.course_enrollments and public.students, and isolates the student visibility helper
-- into a non-exposed internal schema to prevent PostgREST RPC Boolean probing.
--
-- Dependency Order Safeguards:
-- 1. Drops dependent legacy and truncated RLS policies on public.students BEFORE dropping
--    public.instructor_can_view_student(UUID) to prevent SQLSTATE 2BP01 (dependent object failure).
-- 2. Creates isolated schema 'internal' (excluded from PostgREST exposed schemas).
-- 3. Defines internal.instructor_can_view_student(UUID) with SET search_path = '' and grants USAGE/EXECUTE to authenticated only.
-- 4. Re-creates public.students policy with concise 43-char name ('Instructors view assigned category students').
-- 5. Decouples policies on course_enrollments, live_classes, and student_categories using public.get_auth_student_id().

-- ============================================================================
-- 1. Helper Function: public.get_auth_student_id()
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_auth_student_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT id FROM public.students
  WHERE profile_id = auth.uid()
  LIMIT 1;
$$;

COMMENT ON FUNCTION public.get_auth_student_id() IS
  'Returns the student record ID for the current authenticated user session without triggering RLS recursion. Safe in public schema (0 arguments, returns only own ID).';

REVOKE ALL ON FUNCTION public.get_auth_student_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_auth_student_id() FROM anon;
GRANT EXECUTE ON FUNCTION public.get_auth_student_id() TO authenticated;

-- ============================================================================
-- 2. Drop Dependent Policies on public.students BEFORE Dropping Legacy Public Function
-- ============================================================================

-- Must drop dependent policies first to avoid PostgreSQL dependency error (SQLSTATE 2BP01)
-- Handles both full 65-char identifier and 63-byte truncated PostgreSQL identifier:
DROP POLICY IF EXISTS "Instructors view students in their assigned categories or courses" ON public.students;
DROP POLICY IF EXISTS "Instructors view students in their assigned categories or cours" ON public.students;
DROP POLICY IF EXISTS "Instructors view assigned category students" ON public.students;

-- Now safe to drop legacy public function without dependency conflict
DROP FUNCTION IF EXISTS public.instructor_can_view_student(UUID);

-- ============================================================================
-- 3. Non-Exposed Schema & Helper: internal.instructor_can_view_student(UUID)
-- ============================================================================

-- Create isolated schema for non-exposed internal RLS helper routines
CREATE SCHEMA IF NOT EXISTS internal;

-- Allow authenticated role to resolve functions within internal schema during RLS evaluation
GRANT USAGE ON SCHEMA internal TO authenticated;

-- Revoke all schema access from unauthenticated / public roles
REVOKE ALL ON SCHEMA internal FROM PUBLIC;
REVOKE ALL ON SCHEMA internal FROM anon;

-- Define helper function inside internal schema (invisible to PostgREST RPC)
CREATE OR REPLACE FUNCTION internal.instructor_can_view_student(p_student_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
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

COMMENT ON FUNCTION internal.instructor_can_view_student(UUID) IS
  'Determines if the authenticated instructor has category or course teaching access to view a student without cyclic RLS subqueries. Located in internal schema to eliminate PostgREST RPC exposure.';

-- Restrict execution permissions strictly to authenticated users
REVOKE ALL ON FUNCTION internal.instructor_can_view_student(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION internal.instructor_can_view_student(UUID) FROM anon;
GRANT EXECUTE ON FUNCTION internal.instructor_can_view_student(UUID) TO authenticated;

-- ============================================================================
-- 4. Re-create public.students RLS Policy Calling internal Helper
-- ============================================================================

-- Defined with a concise 43-character name calling the non-exposed internal helper
CREATE POLICY "Instructors view assigned category students"
  ON public.students
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR internal.instructor_can_view_student(id)
  );

-- ============================================================================
-- 5. Decouple public.course_enrollments RLS Policies
-- ============================================================================

-- Replaces legacy policy: student_id IN (SELECT id FROM public.students WHERE profile_id = auth.uid())
-- with non-recursive SECURITY DEFINER evaluation.
DROP POLICY IF EXISTS "Students view their own enrollments" ON public.course_enrollments;
CREATE POLICY "Students view their own enrollments"
  ON public.course_enrollments
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR student_id = public.get_auth_student_id()
  );

-- Instructors view enrollments for courses in their assigned teaching categories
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

-- ============================================================================
-- 6. Decouple public.live_classes RLS Policies
-- ============================================================================

-- Avoids joining students table during live class lookup by students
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
-- 7. Decouple public.student_categories RLS Policies
-- ============================================================================

-- Replaces legacy inline subquery on students table with get_auth_student_id()
DROP POLICY IF EXISTS "Students view their own categories" ON public.student_categories;
CREATE POLICY "Students view their own categories"
  ON public.student_categories
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR student_id = public.get_auth_student_id()
  );

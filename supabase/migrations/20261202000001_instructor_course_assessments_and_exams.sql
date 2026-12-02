-- Migration: 20261202000001_instructor_course_assessments_and_exams.sql
-- Description:
--   1. Adds 'exam' to public.assessment_type enum.
--   2. Grants category/course-scoped instructors INSERT/UPDATE access on assessments,
--      questions, assessment_questions, and assessment_course_assignments, plus grading
--      UPDATE access on assessment_results for their assigned courses.
--   3. Grants enrolled students SELECT access on assessment_questions, questions,
--      and assessment_course_assignments for active/scheduled/completed course items.

-- 1. Support explicit 'exam' type alongside 'mcq', 'quiz', 'assignment', 'project'
ALTER TYPE public.assessment_type ADD VALUE IF NOT EXISTS 'exam';

-- 2. Assessments RLS (Admins, Instructors, Enrolled Students)
DROP POLICY IF EXISTS "Admins and instructors view all assessments" ON public.assessments;
DROP POLICY IF EXISTS "Admins, instructors, and enrolled students view assessments" ON public.assessments;
CREATE POLICY "Admins, instructors, and enrolled students view assessments"
  ON public.assessments
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR public.get_auth_role() = 'instructor'
    OR (
      status IN ('active', 'completed', 'scheduled')
      AND id IN (
        SELECT aca.assessment_id
        FROM public.assessment_course_assignments aca
        JOIN public.course_enrollments ce ON ce.course_id = aca.course_id
        WHERE ce.student_id = public.get_auth_student_id()
          AND COALESCE(ce.status, 'active') != 'dropped'
      )
    )
  );

DROP POLICY IF EXISTS "Instructors insert assessments" ON public.assessments;
CREATE POLICY "Instructors insert assessments"
  ON public.assessments
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND public.get_auth_instructor_id() IS NOT NULL
    )
  );

DROP POLICY IF EXISTS "Instructors update course assessments" ON public.assessments;
CREATE POLICY "Instructors update course assessments"
  ON public.assessments
  FOR UPDATE
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND public.get_auth_instructor_id() IS NOT NULL
      AND (
        EXISTS (
          SELECT 1
          FROM public.assessment_course_assignments aca
          WHERE aca.assessment_id = public.assessments.id
            AND public.instructor_has_course_access(aca.course_id)
        )
        OR created_by = auth.uid()::text
        OR created_by = public.get_auth_instructor_id()::text
      )
    )
  )
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND public.get_auth_instructor_id() IS NOT NULL
    )
  );

-- 3. Assessment <-> Course Links RLS (Staff + Enrolled Students read)
DROP POLICY IF EXISTS "Staff manage course assessment assignments" ON public.assessment_course_assignments;
DROP POLICY IF EXISTS "Enrolled students view course assessment links" ON public.assessment_course_assignments;

CREATE POLICY "Enrolled students and staff view course assessment links"
  ON public.assessment_course_assignments
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR public.get_auth_role() = 'instructor'
    OR course_id IN (
      SELECT ce.course_id
      FROM public.course_enrollments ce
      WHERE ce.student_id = public.get_auth_student_id()
        AND COALESCE(ce.status, 'active') != 'dropped'
    )
  );

DROP POLICY IF EXISTS "Admins manage course assessment links" ON public.assessment_course_assignments;
CREATE POLICY "Admins manage course assessment links"
  ON public.assessment_course_assignments
  FOR ALL
  TO authenticated
  USING (public.is_admin_or_super())
  WITH CHECK (public.is_admin_or_super());

DROP POLICY IF EXISTS "Instructors link assessments to assigned courses" ON public.assessment_course_assignments;
CREATE POLICY "Instructors link assessments to assigned courses"
  ON public.assessment_course_assignments
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND public.instructor_has_course_access(course_id)
    )
  );

-- 4. Questions & Assessment Questions RLS (Instructors write + Enrolled Students read)
DROP POLICY IF EXISTS "Instructors manage questions" ON public.questions;
CREATE POLICY "Instructors insert questions"
  ON public.questions
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND public.get_auth_instructor_id() IS NOT NULL
    )
  );

DROP POLICY IF EXISTS "Instructors update questions" ON public.questions;
CREATE POLICY "Instructors update questions"
  ON public.questions
  FOR UPDATE
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND public.get_auth_instructor_id() IS NOT NULL
    )
  )
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND public.get_auth_instructor_id() IS NOT NULL
    )
  );

DROP POLICY IF EXISTS "Enrolled students read assessment questions" ON public.questions;
CREATE POLICY "Enrolled students read assessment questions"
  ON public.questions
  FOR SELECT
  TO authenticated
  USING (
    id IN (
      SELECT aq.question_id
      FROM public.assessment_questions aq
      JOIN public.assessments a ON a.id = aq.assessment_id
      JOIN public.assessment_course_assignments aca ON aca.assessment_id = a.id
      JOIN public.course_enrollments ce ON ce.course_id = aca.course_id
      WHERE a.status IN ('active', 'scheduled', 'completed')
        AND ce.student_id = public.get_auth_student_id()
        AND COALESCE(ce.status, 'active') != 'dropped'
    )
  );

DROP POLICY IF EXISTS "Enrolled students read assessment question links" ON public.assessment_questions;
CREATE POLICY "Enrolled students read assessment question links"
  ON public.assessment_questions
  FOR SELECT
  TO authenticated
  USING (
    assessment_id IN (
      SELECT aca.assessment_id
      FROM public.assessment_course_assignments aca
      JOIN public.assessments a ON a.id = aca.assessment_id
      JOIN public.course_enrollments ce ON ce.course_id = aca.course_id
      WHERE a.status IN ('active', 'scheduled', 'completed')
        AND ce.student_id = public.get_auth_student_id()
        AND COALESCE(ce.status, 'active') != 'dropped'
    )
  );

-- 5. Assessment Results RLS (Instructors can grade submissions for their courses)
DROP POLICY IF EXISTS "Instructors grade course assessment results" ON public.assessment_results;
CREATE POLICY "Instructors grade course assessment results"
  ON public.assessment_results
  FOR UPDATE
  TO authenticated
  USING (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND EXISTS (
        SELECT 1
        FROM public.assessment_course_assignments aca
        WHERE aca.assessment_id = public.assessment_results.assessment_id
          AND public.instructor_has_course_access(aca.course_id)
      )
    )
  )
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND EXISTS (
        SELECT 1
        FROM public.assessment_course_assignments aca
        WHERE aca.assessment_id = public.assessment_results.assessment_id
          AND public.instructor_has_course_access(aca.course_id)
      )
    )
  );

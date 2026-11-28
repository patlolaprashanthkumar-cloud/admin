-- Migration: 20261128000001_create_instructor_categories_and_curriculum_rules.sql
-- Description: Creates instructor_categories junction table, implements strict category-based access
-- for instructors, enables curriculum and module management, enforces append-only immutability for
-- recorded class uploads (instructors cannot edit or delete recorded video lessons), and grants
-- visibility to enrolled students in assigned categories.

-- ============================================================================
-- 1. Instructor Categories Junction Table
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.instructor_categories (
  instructor_id UUID NOT NULL REFERENCES public.instructors(id) ON DELETE CASCADE,
  category_id UUID NOT NULL REFERENCES public.course_categories(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (instructor_id, category_id)
);

CREATE INDEX IF NOT EXISTS idx_instructor_categories_inst ON public.instructor_categories(instructor_id);
CREATE INDEX IF NOT EXISTS idx_instructor_categories_cat ON public.instructor_categories(category_id);

ALTER TABLE public.instructor_categories ENABLE ROW LEVEL SECURITY;

-- Admins manage all instructor categories
DROP POLICY IF EXISTS "Admins manage instructor categories" ON public.instructor_categories;
CREATE POLICY "Admins manage instructor categories"
  ON public.instructor_categories
  FOR ALL
  TO authenticated
  USING (public.is_admin_or_super())
  WITH CHECK (public.is_admin_or_super());

-- Instructors read their own assigned categories
DROP POLICY IF EXISTS "Instructors read own categories" ON public.instructor_categories;
CREATE POLICY "Instructors read own categories"
  ON public.instructor_categories
  FOR SELECT
  TO authenticated
  USING (
    instructor_id IN (
      SELECT id FROM public.instructors WHERE profile_id = auth.uid()
    )
    OR public.is_admin_or_super()
  );

-- Public / authenticated read for displaying faculty per category
DROP POLICY IF EXISTS "Public read instructor categories" ON public.instructor_categories;
CREATE POLICY "Public read instructor categories"
  ON public.instructor_categories
  FOR SELECT
  TO authenticated, anon
  USING (true);

-- ============================================================================
-- 2. Security Definier Helper Functions for Instructor Category & Course Access
-- ============================================================================

-- Returns the instructor record ID for the current authenticated session
CREATE OR REPLACE FUNCTION public.get_auth_instructor_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT id FROM public.instructors
  WHERE (profile_id = auth.uid() OR email = (SELECT email FROM auth.users WHERE id = auth.uid()))
    AND account_status = 'active'
  LIMIT 1;
$$;

-- Determines whether the current instructor is assigned to the given course category
CREATE OR REPLACE FUNCTION public.instructor_has_category_access(p_category_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.instructor_categories
    WHERE instructor_id = public.get_auth_instructor_id()
      AND category_id = p_category_id
  );
$$;

-- Determines whether the current instructor has access to the given course
-- STRICT RULE: Access is granted IF AND ONLY IF the course has a valid category_id
-- and that category is explicitly assigned to this instructor in public.instructor_categories.
-- instructor_id ownership alone DOES NOT bypass category assignment.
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
-- 3. Course Management Policies
-- ============================================================================

-- Strict Scoped SELECT on courses:
-- 1. Admins see all courses.
-- 2. Instructors ONLY see courses in categories assigned to them in public.instructor_categories.
-- 3. Students/public see published courses when they are not instructors.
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

-- Instructors can create/insert courses in their assigned categories
DROP POLICY IF EXISTS "Instructors insert courses in assigned categories" ON public.courses;
CREATE POLICY "Instructors insert courses in assigned categories"
  ON public.courses
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      category_id IS NOT NULL
      AND public.instructor_has_category_access(category_id)
      AND instructor_id = public.get_auth_instructor_id()
    )
  );

-- Instructors can update courses assigned to them or in their assigned categories
-- GAP 1 FIX: Explicitly drop legacy policy name from 20261028000003
DROP POLICY IF EXISTS "Instructors edit their own assigned courses" ON public.courses;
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

-- ============================================================================
-- 4. Course Modules Policies
-- ============================================================================

-- Strict Scoped SELECT on course modules:
-- Instructors can only see modules for courses they have access to.
DROP POLICY IF EXISTS "Read course modules" ON public.course_modules;
CREATE POLICY "Read course modules"
  ON public.course_modules
  FOR SELECT
  TO authenticated, anon
  USING (
    public.is_admin_or_super()
    OR (
      public.get_auth_instructor_id() IS NOT NULL
      AND public.instructor_has_course_access(course_id)
    )
    OR (
      public.get_auth_instructor_id() IS NULL
      AND EXISTS (
        SELECT 1 FROM public.courses c
        WHERE c.id = course_id AND c.status = 'published'
      )
    )
  );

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

-- Protect existing recordings: Instructors cannot delete modules that contain recorded video classes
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
-- 5. Course Lessons & Recorded Video Classes Policies
-- (Enforces Append-Only / Upload-Only for Recorded Classes: Instructors CANNOT Delete or Edit!)
-- ============================================================================

DROP POLICY IF EXISTS "Read course lessons" ON public.course_lessons;
CREATE POLICY "Read course lessons"
  ON public.course_lessons
  FOR SELECT
  TO authenticated, anon
  USING (
    EXISTS (
      SELECT 1 FROM public.course_modules m
      JOIN public.courses c ON c.id = m.course_id
      WHERE m.id = module_id
        AND (
          public.is_admin_or_super()
          OR (
            public.get_auth_instructor_id() IS NOT NULL
            AND public.instructor_has_course_access(c.id)
          )
          OR (
            public.get_auth_instructor_id() IS NULL
            AND c.status = 'published'
          )
        )
    )
  );

DROP POLICY IF EXISTS "Manage course lessons" ON public.course_lessons;

-- Allow instructors with course access to UPLOAD (INSERT) course lessons, including recorded video classes
DROP POLICY IF EXISTS "Instructors insert course lessons" ON public.course_lessons;
CREATE POLICY "Instructors insert course lessons"
  ON public.course_lessons
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_admin_or_super()
    OR EXISTS (
      SELECT 1 FROM public.course_modules m
      WHERE m.id = module_id
        AND public.instructor_has_course_access(m.course_id)
    )
  );

-- Instructors CANNOT EDIT recorded classes (type = 'video'). Only non-video lessons can be edited by instructors.
-- Admins retain full update privileges.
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

-- Instructors CANNOT DELETE recorded classes (type = 'video'). Only non-video lessons can be deleted by instructors.
-- Admins retain full delete privileges.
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
-- 6. Live Classes Management Policies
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

-- Students view live classes for courses in their enrolled categories or enrolled courses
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
-- 7. Student Roster Visibility & Enrollment Policies (Recursion-Safe)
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

-- ============================================================================
-- 8. Grants
-- ============================================================================

GRANT SELECT, INSERT, UPDATE, DELETE ON public.instructor_categories TO authenticated;
GRANT SELECT ON public.instructor_categories TO anon;

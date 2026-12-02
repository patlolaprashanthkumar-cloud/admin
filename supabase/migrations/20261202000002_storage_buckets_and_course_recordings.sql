-- Migration: 20261202000002_storage_buckets_and_course_recordings.sql
-- Description:
--   1. Creates 'curriculum' and 'recordings' public Supabase Storage buckets + RLS policies
--      so instructors & admins can upload videos, PDFs, images, and materials without 404 bucket errors.
--   2. Ensures public.live_classes.recording_url exists.
--   3. Creates public.course_recorded_videos so recorded videos uploaded by instructors
--      (after selecting a course) are displayed directly under that course for instructors,
--      admins, and enrolled students.

-- 1. Ensure recording_url column exists on public.live_classes
ALTER TABLE public.live_classes
  ADD COLUMN IF NOT EXISTS recording_url TEXT;

-- 2. Create public storage buckets idempotently (500 MB limit per object)
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('curriculum', 'curriculum', true, 524288000, NULL),
  ('recordings', 'recordings', true, 524288000, NULL)
ON CONFLICT (id) DO UPDATE
SET
  public = true,
  file_size_limit = COALESCE(EXCLUDED.file_size_limit, storage.buckets.file_size_limit);

-- 3. Storage object RLS policies for curriculum & recordings buckets
DROP POLICY IF EXISTS "Public read curriculum and recordings" ON storage.objects;
CREATE POLICY "Public read curriculum and recordings"
  ON storage.objects
  FOR SELECT
  TO public, authenticated, anon
  USING (
    bucket_id IN ('curriculum', 'recordings', 'course-materials', 'materials', 'resources', 'documents')
  );

DROP POLICY IF EXISTS "Staff upload curriculum and recordings" ON storage.objects;
CREATE POLICY "Staff upload curriculum and recordings"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id IN ('curriculum', 'recordings', 'course-materials', 'materials', 'resources', 'documents')
    AND (public.is_admin_or_super() OR public.get_auth_role() = 'instructor')
  );

DROP POLICY IF EXISTS "Staff update curriculum and recordings" ON storage.objects;
CREATE POLICY "Staff update curriculum and recordings"
  ON storage.objects
  FOR UPDATE
  TO authenticated
  USING (
    bucket_id IN ('curriculum', 'recordings', 'course-materials', 'materials', 'resources', 'documents')
    AND (public.is_admin_or_super() OR public.get_auth_role() = 'instructor')
  )
  WITH CHECK (
    bucket_id IN ('curriculum', 'recordings', 'course-materials', 'materials', 'resources', 'documents')
    AND (public.is_admin_or_super() OR public.get_auth_role() = 'instructor')
  );

DROP POLICY IF EXISTS "Admins delete curriculum and recordings" ON storage.objects;
CREATE POLICY "Admins delete curriculum and recordings"
  ON storage.objects
  FOR DELETE
  TO authenticated
  USING (
    bucket_id IN ('curriculum', 'recordings', 'course-materials', 'materials', 'resources', 'documents')
    AND public.is_admin_or_super()
  );

-- 4. Dedicated Course Recorded Videos Table
CREATE TABLE IF NOT EXISTS public.course_recorded_videos (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
  module_id UUID REFERENCES public.course_modules(id) ON DELETE SET NULL,
  live_class_id UUID REFERENCES public.live_classes(id) ON DELETE SET NULL,
  title TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  video_url TEXT NOT NULL,
  duration_minutes INTEGER NOT NULL DEFAULT 0 CHECK (duration_minutes >= 0),
  uploaded_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  uploader_name TEXT NOT NULL DEFAULT 'Faculty Member',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_course_recorded_videos_course
  ON public.course_recorded_videos(course_id, created_at DESC);

ALTER TABLE public.course_recorded_videos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Course recorded videos read policy" ON public.course_recorded_videos;
CREATE POLICY "Course recorded videos read policy"
  ON public.course_recorded_videos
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
      AND course_id IN (
        SELECT ce.course_id
        FROM public.course_enrollments ce
        WHERE ce.student_id = public.get_auth_student_id()
          AND COALESCE(ce.status, 'active') != 'dropped'
      )
    )
  );

DROP POLICY IF EXISTS "Staff insert course recorded videos" ON public.course_recorded_videos;
CREATE POLICY "Staff insert course recorded videos"
  ON public.course_recorded_videos
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_admin_or_super()
    OR (
      public.get_auth_role() = 'instructor'
      AND public.get_auth_instructor_id() IS NOT NULL
      AND public.instructor_has_course_access(course_id)
    )
  );

DROP POLICY IF EXISTS "Admins update or delete course recorded videos" ON public.course_recorded_videos;
CREATE POLICY "Admins update or delete course recorded videos"
  ON public.course_recorded_videos
  FOR ALL
  TO authenticated
  USING (public.is_admin_or_super())
  WITH CHECK (public.is_admin_or_super());

GRANT SELECT, INSERT ON TABLE public.course_recorded_videos TO authenticated;
GRANT ALL ON TABLE public.course_recorded_videos TO service_role;

-- Migration: 20261202000003_instructor_scoped_notifications_attachments_and_cleanup.sql
-- Description:
--   1. Adds attachment_url & attachment_name to public.assessments for PDF/document/media uploads.
--   2. Strictly scopes public.notifications SELECT RLS so instructors only receive personal
--      notifications, explicit instructor notices, or notices for their assigned courses, and
--      students only see personal, general student/all, or enrolled-course notifications.
--   3. Grants DELETE/UPDATE privileges + ensures cascade/cleanup triggers when admins delete
--      assessments, assignments, live classes, video lessons, or standalone course recordings.
--   4. Enables Supabase Realtime publication on curriculum, task, recording, and notification tables.

-- 1. Assessment / Assignment optional PDF, Document, or Media attachment
ALTER TABLE public.assessments
  ADD COLUMN IF NOT EXISTS attachment_url TEXT,
  ADD COLUMN IF NOT EXISTS attachment_name TEXT;

-- 2. Strictly scoped notifications SELECT policy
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
          AND type NOT IN ('payment', 'student')
          AND (
            (
              course_id IS NOT NULL
              AND public.instructor_has_course_access(course_id)
              AND COALESCE(target_role, 'all') IN ('all', 'instructor')
            )
            OR (
              course_id IS NULL
              AND target_role = 'instructor'
            )
          )
        )
        OR (
          COALESCE(public.get_auth_role(), 'student') = 'student'
          AND COALESCE(target_role, 'all') IN ('all', 'student')
          AND type != 'instructor'
          AND (
            course_id IS NULL
            OR course_id IN (
              SELECT ce.course_id
              FROM public.course_enrollments ce
              WHERE ce.student_id = public.get_auth_student_id()
                AND COALESCE(ce.status, 'active') != 'dropped'
            )
          )
        )
      )
    )
  );

-- 3. Grant full table privileges on course_recorded_videos (RLS restricts UPDATE/DELETE to admins)
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.course_recorded_videos TO authenticated;

-- 4. Cascade delete from live_classes -> course_recorded_videos
ALTER TABLE public.course_recorded_videos
  DROP CONSTRAINT IF EXISTS course_recorded_videos_live_class_id_fkey;

ALTER TABLE public.course_recorded_videos
  ADD CONSTRAINT course_recorded_videos_live_class_id_fkey
  FOREIGN KEY (live_class_id)
  REFERENCES public.live_classes(id)
  ON DELETE CASCADE;

-- Ensure Admins have explicit DELETE policy on assessments & notifications
DROP POLICY IF EXISTS "Admins delete assessments" ON public.assessments;
CREATE POLICY "Admins delete assessments"
  ON public.assessments
  FOR DELETE
  TO authenticated
  USING (public.is_admin_or_super());

DROP POLICY IF EXISTS "Admins delete notifications" ON public.notifications;
CREATE POLICY "Admins delete notifications"
  ON public.notifications
  FOR DELETE
  TO authenticated
  USING (public.is_admin_or_super());

-- 5. Cascade cleanup triggers so Admin deletions immediately remove linked videos/lessons/notices
CREATE OR REPLACE FUNCTION public.trg_cleanup_deleted_assessment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  DELETE FROM public.notifications
  WHERE action_url IN (
    '/assessments/' || OLD.id::text,
    '/assignments/' || OLD.id::text,
    '/assessments/' || OLD.id::text || '/attempt'
  );
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_after_delete_assessment_cleanup ON public.assessments;
CREATE TRIGGER trg_after_delete_assessment_cleanup
  AFTER DELETE ON public.assessments
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_cleanup_deleted_assessment();

CREATE OR REPLACE FUNCTION public.trg_cleanup_deleted_live_class()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF OLD.recording_url IS NOT NULL AND OLD.recording_url != '' THEN
    DELETE FROM public.course_recorded_videos
    WHERE live_class_id = OLD.id
       OR (course_id = OLD.course_id AND video_url = OLD.recording_url);

    DELETE FROM public.course_lessons
    WHERE content_type = 'video'
      AND video_url = OLD.recording_url
      AND module_id IN (
        SELECT id FROM public.course_modules WHERE course_id = OLD.course_id
      );
  ELSE
    DELETE FROM public.course_recorded_videos
    WHERE live_class_id = OLD.id;
  END IF;

  DELETE FROM public.notifications
  WHERE course_id = OLD.course_id
    AND type = 'class'
    AND title ILIKE '%' || COALESCE(OLD.title, '') || '%';

  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_after_delete_live_class_cleanup ON public.live_classes;
CREATE TRIGGER trg_after_delete_live_class_cleanup
  AFTER DELETE ON public.live_classes
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_cleanup_deleted_live_class();

CREATE OR REPLACE FUNCTION public.trg_cleanup_deleted_course_recorded_video()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF pg_trigger_depth() <= 1 THEN
    IF OLD.live_class_id IS NOT NULL THEN
      UPDATE public.live_classes
      SET recording_url = NULL
      WHERE id = OLD.live_class_id
        AND recording_url = OLD.video_url;
    END IF;

    IF OLD.video_url IS NOT NULL AND OLD.video_url != '' THEN
      DELETE FROM public.course_lessons
      WHERE content_type = 'video'
        AND video_url = OLD.video_url
        AND module_id IN (
          SELECT id FROM public.course_modules WHERE course_id = OLD.course_id
        );
    END IF;
  END IF;
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_after_delete_course_recorded_video_cleanup ON public.course_recorded_videos;
CREATE TRIGGER trg_after_delete_course_recorded_video_cleanup
  AFTER DELETE ON public.course_recorded_videos
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_cleanup_deleted_course_recorded_video();

CREATE OR REPLACE FUNCTION public.trg_cleanup_deleted_course_lesson()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF pg_trigger_depth() <= 1 AND OLD.content_type = 'video' AND OLD.video_url IS NOT NULL AND OLD.video_url != '' THEN
    DELETE FROM public.course_recorded_videos
    WHERE video_url = OLD.video_url
      AND (
        module_id = OLD.module_id
        OR course_id IN (SELECT course_id FROM public.course_modules WHERE id = OLD.module_id)
      );
  END IF;
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_after_delete_course_lesson_cleanup ON public.course_lessons;
CREATE TRIGGER trg_after_delete_course_lesson_cleanup
  AFTER DELETE ON public.course_lessons
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_cleanup_deleted_course_lesson();

-- 6. Enable Realtime replication so Admin deletions propagate immediately
DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'assessments',
    'assessment_course_assignments',
    'course_recorded_videos',
    'live_classes',
    'course_lessons',
    'notifications'
  ] LOOP
    BEGIN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
    EXCEPTION
      WHEN duplicate_object THEN NULL;
      WHEN undefined_object THEN NULL;
    END;
  END LOOP;
END;
$$;

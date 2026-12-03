-- Migration: 20261203000001_student_contact_and_emergency_fields.sql
-- Description:
--   1. Adds alternate_phone, permanent_address, emergency_contact_name,
--      emergency_contact_relation, and emergency_contact_phone to public.students.
--   2. Ensures authenticated students have UPDATE access to their own row via RLS.
--   3. Protects Academic Credentials & Program fields (student_id, email, education_level,
--      qualification, preferred_category, category_id, subscription_plan, subscription_status,
--      account_status) against direct client-side edits by students.

-- 1. Contact & Emergency Contact columns on public.students
ALTER TABLE public.students
  ADD COLUMN IF NOT EXISTS alternate_phone TEXT,
  ADD COLUMN IF NOT EXISTS permanent_address TEXT,
  ADD COLUMN IF NOT EXISTS emergency_contact_name TEXT,
  ADD COLUMN IF NOT EXISTS emergency_contact_relation TEXT,
  ADD COLUMN IF NOT EXISTS emergency_contact_phone TEXT;

-- 2. Ensure privileges & student self-update policy
GRANT SELECT, UPDATE ON TABLE public.students TO authenticated;
GRANT SELECT, UPDATE ON TABLE public.profiles TO authenticated;

DROP POLICY IF EXISTS "Students can update personal contact details" ON public.students;
CREATE POLICY "Students can update personal contact details"
  ON public.students
  FOR UPDATE
  TO authenticated
  USING (profile_id = auth.uid())
  WITH CHECK (profile_id = auth.uid());

-- 3. Lock Academic Credentials & Program fields when updated by a non-admin student session
CREATE OR REPLACE FUNCTION public.trg_protect_student_academic_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF pg_trigger_depth() <= 1
     AND auth.uid() IS NOT NULL
     AND NOT public.is_admin_or_super() THEN
    NEW.profile_id := OLD.profile_id;
    NEW.student_id := OLD.student_id;
    NEW.email := OLD.email;
    NEW.education_level := OLD.education_level;
    NEW.qualification := OLD.qualification;
    NEW.preferred_category := OLD.preferred_category;
    NEW.category_id := OLD.category_id;
    NEW.subscription_plan := OLD.subscription_plan;
    NEW.subscription_status := OLD.subscription_status;
    NEW.account_status := OLD.account_status;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_students_protect_academic_fields ON public.students;
CREATE TRIGGER trg_students_protect_academic_fields
  BEFORE UPDATE ON public.students
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_protect_student_academic_fields();

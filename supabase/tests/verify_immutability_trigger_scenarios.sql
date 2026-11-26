-- ============================================================================
-- Test Suite: verify_immutability_trigger_scenarios.sql
-- Description: Isolated SQL test script covering Scenarios A through G for
--              public.trg_fn_course_enrollments_immutability()
--
-- TARGET ENVIRONMENT: Local PostgreSQL 15+ / Supabase Test Environment ONLY.
-- DO NOT EXECUTE AGAINST PRODUCTION OR LINKED REMOTE SUPABASE.
--
-- This script runs inside a single transaction and issues a ROLLBACK at the end,
-- ensuring zero persistent database pollution or state modification.
-- ============================================================================

BEGIN;

DO $$
DECLARE
  v_test_admin_id UUID := gen_random_uuid();
  v_test_student_id UUID := gen_random_uuid();
  v_course_free_id UUID := gen_random_uuid();
  v_course_paid_id UUID := gen_random_uuid();
  v_enrollment_free_id UUID := gen_random_uuid();
  v_enrollment_paid_id UUID := gen_random_uuid();
  v_token_valid UUID := gen_random_uuid();
  v_token_consumed UUID := gen_random_uuid();
  v_token_mismatched UUID := gen_random_uuid();
  v_failed_as_expected BOOLEAN := FALSE;
  v_token_is_consumed BOOLEAN;
BEGIN
  RAISE NOTICE '>>> STARTING IMMUTABILITY TRIGGER TEST SUITE (SCENARIOS A - G) <<<';

  -- --------------------------------------------------------------------------
  -- 0. Setup Mock Environment Fixtures
  -- --------------------------------------------------------------------------
  -- Create Super Admin Profile
  INSERT INTO public.profiles (id, email, full_name, role)
  VALUES (v_test_admin_id, 'test_super_admin@iiecm.local', 'Test Admin Controller', 'super_admin');

  -- Create Student Record
  INSERT INTO public.students (id, student_id, full_name, email, phone)
  VALUES (v_test_student_id, 'STU-TEST-9999', 'Test Verification Student', 'stu_test@iiecm.local', '+919876543210');

  -- Create Tuition-Free Course
  INSERT INTO public.courses (id, title, description, category_name, fee, is_tuition_free, status)
  VALUES (v_course_free_id, 'Basic Life Support (Tuition Free)', 'Mock Course', 'Emergency', 0.00, TRUE, 'published');

  -- Create Standard Paid Course
  INSERT INTO public.courses (id, title, description, category_name, fee, is_tuition_free, status)
  VALUES (v_course_paid_id, 'Emergency Critical Care Fellowship', 'Mock Course', 'Fellowship', 50000.00, FALSE, 'published');

  -- --------------------------------------------------------------------------
  -- Scenario A: Valid initial tuition-free snapshot
  -- --------------------------------------------------------------------------
  -- Create enrollment with NULL agreed_fee (emulating historical un-snapshotted row)
  INSERT INTO public.course_enrollments (id, student_id, course_id, status, enrolled_at)
  VALUES (v_enrollment_free_id, v_test_student_id, v_course_free_id, 'active', NOW());

  -- Attempt legitimate initial tuition-free snapshot
  UPDATE public.course_enrollments
  SET 
    agreed_fee = 0.00,
    fee_category = 'universal_free',
    fee_snapshot_at = NOW()
  WHERE id = v_enrollment_free_id;

  -- Verify update took effect
  PERFORM 1 FROM public.course_enrollments
  WHERE id = v_enrollment_free_id AND agreed_fee = 0.00 AND fee_category = 'universal_free';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario A]: Legitimate initial tuition-free snapshot was not saved';
  END IF;
  RAISE NOTICE 'PASS: Scenario A (Valid initial tuition-free snapshot)';

  -- --------------------------------------------------------------------------
  -- Scenario B: Unauthorized paid-enrollment fee change
  -- --------------------------------------------------------------------------
  -- Create paid enrollment with snapshotted agreed_fee
  INSERT INTO public.course_enrollments (id, student_id, course_id, status, agreed_fee, fee_category, enrolled_at)
  VALUES (v_enrollment_paid_id, v_test_student_id, v_course_paid_id, 'active', 50000.00, 'standard', NOW());

  v_failed_as_expected := FALSE;
  BEGIN
    -- Unauthorized reduction from 50000 to 35000 without token
    UPDATE public.course_enrollments
    SET agreed_fee = 35000.00
    WHERE id = v_enrollment_paid_id;
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Enrollment financial metadata is strictly immutable%' THEN
        v_failed_as_expected := TRUE;
      ELSE
        RAISE EXCEPTION 'TEST FAILED [Scenario B]: Unexpected exception: %', SQLERRM;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario B]: Paid enrollment fee was modified without a correction token!';
  END IF;
  RAISE NOTICE 'PASS: Scenario B (Unauthorized paid-enrollment fee change rejected)';

  -- --------------------------------------------------------------------------
  -- Scenario C: Tuition-free fee changed to a nonzero amount
  -- --------------------------------------------------------------------------
  v_failed_as_expected := FALSE;
  BEGIN
    -- Attempt to exploit initial snapshot by setting nonzero fee (15000.00)
    UPDATE public.course_enrollments
    SET agreed_fee = 15000.00, fee_category = 'universal_free'
    WHERE id = v_enrollment_free_id;
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Enrollment financial metadata is strictly immutable%' THEN
        v_failed_as_expected := TRUE;
      ELSE
        RAISE EXCEPTION 'TEST FAILED [Scenario C]: Unexpected exception: %', SQLERRM;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario C]: Tuition-free enrollment fee changed to nonzero without token!';
  END IF;
  RAISE NOTICE 'PASS: Scenario C (Tuition-free fee changed to nonzero rejected)';

  -- --------------------------------------------------------------------------
  -- Scenario D: Tuition-free snapshot combined with unauthorized waiver or approval changes
  -- --------------------------------------------------------------------------
  v_failed_as_expected := FALSE;
  BEGIN
    -- Attempt to inject waiver_reason during tuition-free snapshot
    UPDATE public.course_enrollments
    SET 
      agreed_fee = 0.00,
      fee_category = 'universal_free',
      waiver_reason = 'Illegitimate institutional scholarship claim'
    WHERE id = v_enrollment_free_id;
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Enrollment financial metadata is strictly immutable%' THEN
        v_failed_as_expected := TRUE;
      ELSE
        RAISE EXCEPTION 'TEST FAILED [Scenario D]: Unexpected exception: %', SQLERRM;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario D]: Waiver reason was injected under tuition-free snapshot!';
  END IF;
  RAISE NOTICE 'PASS: Scenario D (Waiver metadata modification under tuition-free snapshot rejected)';

  -- --------------------------------------------------------------------------
  -- Scenario E: Tuition-free snapshot combined with changes to other protected fields
  -- --------------------------------------------------------------------------
  v_failed_as_expected := FALSE;
  BEGIN
    -- Attempt to alter waiver_approved_by under tuition-free snapshot
    UPDATE public.course_enrollments
    SET 
      agreed_fee = 0.00,
      fee_category = 'universal_free',
      waiver_approved_by = v_test_admin_id
    WHERE id = v_enrollment_free_id;
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Enrollment financial metadata is strictly immutable%' THEN
        v_failed_as_expected := TRUE;
      ELSE
        RAISE EXCEPTION 'TEST FAILED [Scenario E]: Unexpected exception: %', SQLERRM;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario E]: waiver_approved_by altered under tuition-free snapshot!';
  END IF;

  -- Attempt to alter course_id (relational identity protection)
  v_failed_as_expected := FALSE;
  BEGIN
    UPDATE public.course_enrollments
    SET course_id = v_course_paid_id
    WHERE id = v_enrollment_free_id;
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%course_id is immutable%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario E]: course_id was modified on enrollment!';
  END IF;
  RAISE NOTICE 'PASS: Scenario E (Altering waiver approver or relational identities rejected)';

  -- --------------------------------------------------------------------------
  -- Scenario F: Valid correction token permits authorized correction & consumes token
  -- --------------------------------------------------------------------------
  -- Issue authorized correction token in audit ledger
  INSERT INTO public.course_enrollment_fee_corrections (
    enrollment_id, old_agreed_fee, new_agreed_fee, old_fee_category, new_fee_category,
    justification, approved_by, correction_token, is_consumed
  )
  VALUES (
    v_enrollment_paid_id, 50000.00, 40000.00, 'standard', 'standard',
    'Super Admin approved 20% merit discount with documentation',
    v_test_admin_id, v_token_valid, FALSE
  );

  -- Execute authorized update providing valid token
  UPDATE public.course_enrollments
  SET 
    agreed_fee = 40000.00,
    fee_category = 'standard',
    last_correction_token = v_token_valid
  WHERE id = v_enrollment_paid_id;

  -- Verify update succeeded
  PERFORM 1 FROM public.course_enrollments
  WHERE id = v_enrollment_paid_id AND agreed_fee = 40000.00;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario F]: Authorized fee update failed to persist';
  END IF;

  -- Verify token was atomically consumed
  SELECT is_consumed INTO v_token_is_consumed
  FROM public.course_enrollment_fee_corrections
  WHERE correction_token = v_token_valid;

  IF v_token_is_consumed IS NOT TRUE THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario F]: Correction token was not atomically marked consumed!';
  END IF;
  RAISE NOTICE 'PASS: Scenario F (Valid correction token permitted and consumed atomically)';

  -- --------------------------------------------------------------------------
  -- Scenario G: Invalid, expired, and already-consumed correction tokens
  -- --------------------------------------------------------------------------
  -- G1: Attempt to replay the already-consumed token
  v_failed_as_expected := FALSE;
  BEGIN
    UPDATE public.course_enrollments
    SET 
      agreed_fee = 30000.00,
      last_correction_token = v_token_valid
    WHERE id = v_enrollment_paid_id;
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Invalid, unauthorized, or already-consumed correction token%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario G1]: Replay of consumed correction token succeeded!';
  END IF;
  RAISE NOTICE 'PASS: Scenario G1 (Consumed correction token replay rejected)';

  -- G2: Attempt with completely fabricated/unknown token
  v_failed_as_expected := FALSE;
  BEGIN
    UPDATE public.course_enrollments
    SET 
      agreed_fee = 25000.00,
      last_correction_token = gen_random_uuid()
    WHERE id = v_enrollment_paid_id;
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Invalid, unauthorized, or already-consumed correction token%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario G2]: Fabricated token was accepted!';
  END IF;
  RAISE NOTICE 'PASS: Scenario G2 (Fabricated correction token rejected)';

  -- G3: Token with mismatched financial payload
  INSERT INTO public.course_enrollment_fee_corrections (
    enrollment_id, old_agreed_fee, new_agreed_fee, old_fee_category, new_fee_category,
    justification, approved_by, correction_token, is_consumed
  )
  VALUES (
    v_enrollment_paid_id, 40000.00, 35000.00, 'standard', 'standard',
    'Authorized for 35000.00 only',
    v_test_admin_id, v_token_mismatched, FALSE
  );

  v_failed_as_expected := FALSE;
  BEGIN
    -- Update attempts to set 32000.00 while token authorized 35000.00
    UPDATE public.course_enrollments
    SET 
      agreed_fee = 32000.00,
      last_correction_token = v_token_mismatched
    WHERE id = v_enrollment_paid_id;
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE '%Invalid, unauthorized, or already-consumed correction token%' THEN
        v_failed_as_expected := TRUE;
      END IF;
  END;

  IF NOT v_failed_as_expected THEN
    RAISE EXCEPTION 'TEST FAILED [Scenario G3]: Token with mismatched amount was accepted!';
  END IF;
  RAISE NOTICE 'PASS: Scenario G3 (Token parameter mismatch rejected)';

  RAISE NOTICE '>>> ALL IMMUTABILITY TRIGGER TEST SCENARIOS PASSED SUCCESSFULLY <<<';
END $$;

-- ALWAYS ROLLBACK TO ENSURE ZERO DIRTY DATA OR TEST ARTIFACTS
ROLLBACK;

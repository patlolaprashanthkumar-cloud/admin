-- ============================================================================
-- Migration: 20261126000001_create_course_fee_payment_system.sql
-- Description: Phase 1A.3 — IIECM Complete Course-Fee Payment System Migration.
-- Source-level defect correction after independent SQL review.
-- ============================================================================
-- CORE ARCHITECTURAL INVARIANTS:
-- 1. Sole Authoritative Ledger: public.payments remains the single payment transaction ledger.
-- 2. Immutable Fee Snapshots: course_enrollments snapshots agreed_fee from catalog or approved waiver.
-- 3. Mutually Exclusive Categories: 'standard', 'universal_free', and 'scholarship_waiver'.
-- 4. Global Lock Hierarchy: Level 1 (course_enrollments) -> Level 2 (fee_payment_requests)
--                           -> Level 3 (fee_payment_reservations) -> Level 4 (payments)
--                           -> Level 5 (fee_refund_operations).
-- 5. Single-Use Fee Correction Tokens: Append-only course_enrollment_fee_corrections ledger
--    stores cryptographically generated tokens consumed atomically by immutability trigger.
-- 6. Unmatched Captures: student_id is nullable ONLY for completed Razorpay online captures (pay_...).
-- 7. Normalized Reconciliation: Database-enforced UTR uniqueness and append-only audit ledger.
-- 8. Distinct Refund Accounting: Excess refunds reduce liability; tuition refunds reduce retained tuition.
-- 9. Strict Financial Privileges: Direct table writes revoked from clients; operations executed via audited RPCs.
-- 10. Permanent Relational Defense: ON DELETE RESTRICT across all financial entities; blocks student deletion.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. PostgreSQL Enum Compatibility & Transaction Safety
-- ----------------------------------------------------------------------------
-- To eliminate PostgreSQL "unsafe use of new value of enum type" transaction aborts,
-- this migration strictly uses existing committed enum values ('verified' for status,
-- 'razorpay' for payment_method) in table constraints and SQL operations.
-- Status tracking on workflow tables (requests, reservations, refunds) uses native TEXT
-- columns with explicit CHECK constraints.

-- ----------------------------------------------------------------------------
-- 2. Course Catalog Enhancements (public.courses)
-- ----------------------------------------------------------------------------

ALTER TABLE public.courses
  ADD COLUMN IF NOT EXISTS is_tuition_free BOOLEAN NOT NULL DEFAULT FALSE;

COMMENT ON COLUMN public.courses.is_tuition_free IS
  'Institutional flag designating course as globally tuition-free for all admitted students.';

-- Guard against inconsistent pricing states on courses
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'chk_courses_fee_integrity'
      AND conrelid = 'public.courses'::regclass
  ) THEN
    ALTER TABLE public.courses
      ADD CONSTRAINT chk_courses_fee_integrity
      CHECK (
        fee >= 0.00
        AND fee = ROUND(fee, 2)
        AND (
          (is_tuition_free = TRUE AND fee = 0.00)
          OR (is_tuition_free = FALSE)
        )
      );
  END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 3. Course Enrollment Fee Snapshot & Append-Only Corrections
-- ----------------------------------------------------------------------------

-- Ensure generated or invalid is_tuition_free is completely removed from course_enrollments
ALTER TABLE public.course_enrollments
  DROP COLUMN IF EXISTS is_tuition_free;

ALTER TABLE public.course_enrollments
  ADD COLUMN IF NOT EXISTS agreed_fee NUMERIC(10,2) CHECK (agreed_fee IS NULL OR (agreed_fee >= 0 AND agreed_fee = ROUND(agreed_fee, 2))),
  ADD COLUMN IF NOT EXISTS fee_category TEXT NOT NULL DEFAULT 'standard'
    CHECK (fee_category IN ('standard', 'universal_free', 'scholarship_waiver')),
  ADD COLUMN IF NOT EXISTS waiver_reason TEXT,
  ADD COLUMN IF NOT EXISTS waiver_approved_by UUID REFERENCES public.profiles(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS waiver_approved_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS fee_snapshot_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  ADD COLUMN IF NOT EXISTS last_correction_token UUID;

COMMENT ON COLUMN public.course_enrollments.agreed_fee IS
  'Immutable snapshot of tuition fee liability agreed upon at student enrollment.';
COMMENT ON COLUMN public.course_enrollments.fee_category IS
  'Mutually exclusive financial classification: standard (paid), universal_free (catalog), or scholarship_waiver (institutional waiver).';

-- Ensure composite uniqueness on (id, student_id) for composite foreign key references
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'uq_course_enrollments_id_student'
      AND conrelid = 'public.course_enrollments'::regclass
  ) THEN
    ALTER TABLE public.course_enrollments
      ADD CONSTRAINT uq_course_enrollments_id_student
      UNIQUE (id, student_id);
  END IF;
END $$;

-- Enforce mutually exclusive fee category rules at the database level
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'chk_enrollment_fee_category_integrity'
      AND conrelid = 'public.course_enrollments'::regclass
  ) THEN
    ALTER TABLE public.course_enrollments
      ADD CONSTRAINT chk_enrollment_fee_category_integrity
      CHECK (
        -- Category 1: Standard Paid Enrollment
        (
          fee_category = 'standard'
          AND (agreed_fee IS NULL OR agreed_fee > 0.00) -- agreed_fee nullable during historical backfill phase
          AND waiver_reason IS NULL
          AND waiver_approved_by IS NULL
          AND waiver_approved_at IS NULL
        )
        OR
        -- Category 2: Universally Free Course (Inherited from catalog is_tuition_free = TRUE)
        (
          fee_category = 'universal_free'
          AND agreed_fee = 0.00
          AND waiver_reason IS NULL
          AND waiver_approved_by IS NULL
          AND waiver_approved_at IS NULL
        )
        OR
        -- Category 3: Individual Scholarship / Institutional Waiver
        (
          fee_category = 'scholarship_waiver'
          AND agreed_fee = 0.00
          AND waiver_reason IS NOT NULL AND LENGTH(TRIM(waiver_reason)) >= 10
          AND waiver_approved_by IS NOT NULL
          AND waiver_approved_at IS NOT NULL
        )
      );
  END IF;
END $$;

-- Safe Historical Data Backfill for Tuition-Free Courses (Executed prior to trigger attachment)
UPDATE public.course_enrollments ce
SET 
  agreed_fee = 0.00,
  fee_category = 'universal_free',
  fee_snapshot_at = ce.enrolled_at
FROM public.courses c
WHERE ce.course_id = c.id
  AND ce.agreed_fee IS NULL
  AND c.is_tuition_free = TRUE;

-- Append-only audit ledger for authorized enrollment fee corrections
CREATE TABLE IF NOT EXISTS public.course_enrollment_fee_corrections (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  enrollment_id UUID NOT NULL REFERENCES public.course_enrollments(id) ON DELETE RESTRICT,
  old_agreed_fee NUMERIC(10,2) CHECK (old_agreed_fee IS NULL OR (old_agreed_fee >= 0 AND old_agreed_fee = ROUND(old_agreed_fee, 2))),
  new_agreed_fee NUMERIC(10,2) NOT NULL CHECK (new_agreed_fee >= 0 AND new_agreed_fee = ROUND(new_agreed_fee, 2)),
  old_fee_category TEXT,
  new_fee_category TEXT NOT NULL CHECK (new_fee_category IN ('standard', 'universal_free', 'scholarship_waiver')),
  waiver_reason TEXT,
  justification TEXT NOT NULL CHECK (LENGTH(TRIM(justification)) >= 10),
  approved_by UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  correction_token UUID NOT NULL UNIQUE,
  is_consumed BOOLEAN NOT NULL DEFAULT FALSE,
  consumed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.course_enrollment_fee_corrections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.course_enrollment_fee_corrections FORCE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.course_enrollment_fee_corrections FROM anon, public, authenticated;
GRANT SELECT ON TABLE public.course_enrollment_fee_corrections TO authenticated;
GRANT ALL ON TABLE public.course_enrollment_fee_corrections TO service_role;

DROP POLICY IF EXISTS "Super Admins view fee corrections" ON public.course_enrollment_fee_corrections;
CREATE POLICY "Super Admins view fee corrections"
  ON public.course_enrollment_fee_corrections
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role = 'super_admin'
    )
  );

-- ----------------------------------------------------------------------------
-- 4. Enrollment Triggers: Fee Snapshot & Immutability Guardrails
-- ----------------------------------------------------------------------------

-- A. Snapshot trigger on enrollment creation
CREATE OR REPLACE FUNCTION public.trg_fn_course_enrollments_fee_snapshot()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_course RECORD;
  v_caller_is_admin BOOLEAN := FALSE;
BEGIN
  -- 1. Course Eligibility & Concurrency Lock: Lock course row FOR SHARE
  SELECT id, title, fee, is_tuition_free, status
  INTO v_course
  FROM public.courses
  WHERE id = NEW.course_id
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Referenced course % does not exist', NEW.course_id;
  END IF;

  -- 2. Course Eligibility: Only legitimately published courses accept new enrollments
  IF v_course.status IS DISTINCT FROM 'published' THEN
    RAISE EXCEPTION 'Cannot enroll student in course "%" because it is in "%" status. Only published courses accept enrollments.',
      v_course.title, v_course.status;
  END IF;

  -- 3. Unpriced Course Protection: Published courses cannot have fee = 0.00 without is_tuition_free = TRUE
  IF v_course.fee = 0.00 AND v_course.is_tuition_free = FALSE THEN
    RAISE EXCEPTION 'Course "%" has fee 0.00 but is not designated as tuition-free. Set course fee or designate as tuition-free before enrolling students.',
      v_course.title;
  END IF;

  -- 4. Check whether caller is an authenticated administrator
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
  ) INTO v_caller_is_admin;

  -- 5. Individual Scholarship Waiver Classification
  IF NEW.fee_category = 'scholarship_waiver' THEN
    IF NOT v_caller_is_admin THEN
      RAISE EXCEPTION 'Permission denied: Only administrators can grant individual scholarship fee waivers.';
    END IF;

    IF NEW.waiver_reason IS NULL OR LENGTH(TRIM(NEW.waiver_reason)) < 10 THEN
      RAISE EXCEPTION 'A documented waiver_reason (minimum 10 characters) is mandatory when assigning a scholarship waiver.';
    END IF;

    NEW.agreed_fee := 0.00;
    NEW.waiver_approved_by := auth.uid();
    NEW.waiver_approved_at := NOW();

  -- 6. Universal Catalog Tuition-Free Classification
  ELSIF v_course.is_tuition_free = TRUE THEN
    NEW.fee_category := 'universal_free';
    NEW.agreed_fee := 0.00;
    NEW.waiver_reason := NULL;
    NEW.waiver_approved_by := NULL;
    NEW.waiver_approved_at := NULL;

  -- 7. Standard Paid Course Enrollment
  ELSE
    NEW.fee_category := 'standard';
    NEW.agreed_fee := v_course.fee;
    NEW.waiver_reason := NULL;
    NEW.waiver_approved_by := NULL;
    NEW.waiver_approved_at := NULL;
  END IF;

  NEW.fee_snapshot_at := NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_course_enrollments_fee_snapshot ON public.course_enrollments;
CREATE TRIGGER trg_course_enrollments_fee_snapshot
  BEFORE INSERT ON public.course_enrollments
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_course_enrollments_fee_snapshot();

-- B. Immutability guardrail trigger on enrollment updates with single-use token consumption
CREATE OR REPLACE FUNCTION public.trg_fn_course_enrollments_immutability()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_correction_id UUID;
  v_course RECORD;
  v_is_legitimate_tuition_free_snapshot BOOLEAN := FALSE;
BEGIN
  -- Relational identities are strictly immutable
  IF NEW.course_id IS DISTINCT FROM OLD.course_id THEN
    RAISE EXCEPTION 'course_id is immutable on course_enrollments (id=%)', OLD.id;
  END IF;

  IF NEW.student_id IS DISTINCT FROM OLD.student_id THEN
    RAISE EXCEPTION 'student_id is immutable on course_enrollments (id=%)', OLD.id;
  END IF;

  -- Financial metadata updates are permitted ONLY when authenticated by a valid, unconsumed correction token
  IF (NEW.agreed_fee IS DISTINCT FROM OLD.agreed_fee
      OR NEW.fee_category IS DISTINCT FROM OLD.fee_category
      OR NEW.waiver_reason IS DISTINCT FROM OLD.waiver_reason
      OR NEW.waiver_approved_by IS DISTINCT FROM OLD.waiver_approved_by
      OR NEW.waiver_approved_at IS DISTINCT FROM OLD.waiver_approved_at) THEN

    -- Narrowly scoped exception: Permits ONLY the legitimate initial tuition-free snapshot
    -- Requirements:
    -- 1. OLD.agreed_fee IS NULL (never previously snapshotted)
    -- 2. NEW.agreed_fee = 0.00
    -- 3. NEW.fee_category = 'universal_free'
    -- 4. No waiver or approval metadata modification (must remain strictly NULL)
    -- 5. Associated catalog course must have is_tuition_free = TRUE
    IF OLD.agreed_fee IS NULL
       AND NEW.agreed_fee = 0.00
       AND NEW.fee_category = 'universal_free'
       AND NEW.waiver_reason IS NULL AND OLD.waiver_reason IS NULL
       AND NEW.waiver_approved_by IS NULL AND OLD.waiver_approved_by IS NULL
       AND NEW.waiver_approved_at IS NULL AND OLD.waiver_approved_at IS NULL THEN

      SELECT is_tuition_free INTO v_course
      FROM public.courses
      WHERE id = NEW.course_id;

      IF v_course.is_tuition_free = TRUE THEN
        v_is_legitimate_tuition_free_snapshot := TRUE;
      END IF;
    END IF;

    -- All other financial modifications strictly require a valid, unconsumed correction token
    IF NOT v_is_legitimate_tuition_free_snapshot THEN
      IF NEW.last_correction_token IS NULL OR NEW.last_correction_token IS NOT DISTINCT FROM OLD.last_correction_token THEN
        RAISE EXCEPTION 'Enrollment financial metadata is strictly immutable. Corrections must be executed via public.reconcile_enrollment_agreed_fee().';
      END IF;

      -- Verify that the correction token exists in the append-only audit ledger, matches this exact update, and is unconsumed
      SELECT id INTO v_correction_id
      FROM public.course_enrollment_fee_corrections
      WHERE correction_token = NEW.last_correction_token
        AND enrollment_id = NEW.id
        AND new_agreed_fee = NEW.agreed_fee
        AND new_fee_category = NEW.fee_category
        AND is_consumed = FALSE
      FOR UPDATE;

      IF v_correction_id IS NULL THEN
        RAISE EXCEPTION 'Invalid, unauthorized, or already-consumed correction token on course_enrollment (id=%)', NEW.id;
      END IF;

      -- Atomically consume the token to enforce strict single-use semantics
      UPDATE public.course_enrollment_fee_corrections
      SET is_consumed = TRUE,
          consumed_at = NOW()
      WHERE id = v_correction_id;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_course_enrollments_immutability ON public.course_enrollments;
CREATE TRIGGER trg_course_enrollments_immutability
  BEFORE UPDATE ON public.course_enrollments
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_course_enrollments_immutability();

-- ----------------------------------------------------------------------------
-- 5. Fee Payment Requests (public.fee_payment_requests)
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.fee_payment_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  enrollment_id UUID NOT NULL,
  student_id UUID NOT NULL,
  request_number TEXT NOT NULL UNIQUE,
  amount_requested NUMERIC(10,2) NOT NULL CHECK (amount_requested > 0 AND amount_requested = ROUND(amount_requested, 2)),
  amount_mode TEXT NOT NULL DEFAULT 'exact' CHECK (amount_mode IN ('exact', 'flexible')),
  min_flexible_amount NUMERIC(10,2) CHECK (min_flexible_amount IS NULL OR (min_flexible_amount > 0 AND min_flexible_amount <= amount_requested AND min_flexible_amount = ROUND(min_flexible_amount, 2))),
  total_paid_amount NUMERIC(10,2) NOT NULL DEFAULT 0.00 CHECK (total_paid_amount >= 0 AND total_paid_amount = ROUND(total_paid_amount, 2)),
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'partially_paid', 'completed', 'overdue', 'cancelled', 'closed')),
  due_date TIMESTAMPTZ NOT NULL,
  notes TEXT,
  requested_by UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  has_unresolved_refunds BOOLEAN NOT NULL DEFAULT FALSE,
  completed_at TIMESTAMPTZ,
  cancelled_at TIMESTAMPTZ,
  cancelled_by UUID REFERENCES public.profiles(id) ON DELETE RESTRICT,
  cancellation_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT fk_fee_requests_student
    FOREIGN KEY (student_id)
    REFERENCES public.students(id)
    ON DELETE RESTRICT,

  CONSTRAINT fk_fee_requests_enrollment_composite
    FOREIGN KEY (enrollment_id, student_id)
    REFERENCES public.course_enrollments(id, student_id)
    ON DELETE RESTRICT,

  CONSTRAINT uq_fee_requests_identity
    UNIQUE (id, enrollment_id, student_id)
);

CREATE INDEX IF NOT EXISTS idx_fee_requests_student ON public.fee_payment_requests(student_id);
CREATE INDEX IF NOT EXISTS idx_fee_requests_enrollment ON public.fee_payment_requests(enrollment_id);
CREATE INDEX IF NOT EXISTS idx_fee_requests_status ON public.fee_payment_requests(status);
CREATE INDEX IF NOT EXISTS idx_fee_requests_due_date ON public.fee_payment_requests(due_date);

DROP TRIGGER IF EXISTS trg_fee_payment_requests_updated_at ON public.fee_payment_requests;
CREATE TRIGGER trg_fee_payment_requests_updated_at
  BEFORE UPDATE ON public.fee_payment_requests
  FOR EACH ROW
  EXECUTE FUNCTION public.update_updated_at_column();

-- ----------------------------------------------------------------------------
-- 6. Checkout Reservations (public.fee_payment_reservations)
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.fee_payment_reservations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_request_id UUID NOT NULL,
  enrollment_id UUID NOT NULL,
  student_id UUID NOT NULL,
  reserved_amount NUMERIC(10,2) NOT NULL CHECK (reserved_amount > 0 AND reserved_amount = ROUND(reserved_amount, 2)),
  reserved_amount_paise BIGINT NOT NULL CHECK (reserved_amount_paise > 0 AND reserved_amount_paise = (reserved_amount * 100)::BIGINT),
  razorpay_order_id TEXT NOT NULL UNIQUE,
  receipt_reference TEXT NOT NULL UNIQUE, -- rcpt_ + 32 hex = 37 chars (within Razorpay 40 char limit)
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'fulfilled', 'expired', 'cancelled')),
  expires_at TIMESTAMPTZ NOT NULL, -- 15-minute TTL
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT fk_fee_reservations_student
    FOREIGN KEY (student_id)
    REFERENCES public.students(id)
    ON DELETE RESTRICT,

  CONSTRAINT fk_fee_reservations_request_composite
    FOREIGN KEY (payment_request_id, enrollment_id, student_id)
    REFERENCES public.fee_payment_requests(id, enrollment_id, student_id)
    ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS idx_fee_reservations_request ON public.fee_payment_reservations(payment_request_id);
CREATE INDEX IF NOT EXISTS idx_fee_reservations_enrollment ON public.fee_payment_reservations(enrollment_id);
CREATE INDEX IF NOT EXISTS idx_fee_reservations_student ON public.fee_payment_reservations(student_id);
CREATE INDEX IF NOT EXISTS idx_fee_reservations_status_expires ON public.fee_payment_reservations(status, expires_at);

DROP TRIGGER IF EXISTS trg_fee_payment_reservations_updated_at ON public.fee_payment_reservations;
CREATE TRIGGER trg_fee_payment_reservations_updated_at
  BEFORE UPDATE ON public.fee_payment_reservations
  FOR EACH ROW
  EXECUTE FUNCTION public.update_updated_at_column();

-- ----------------------------------------------------------------------------
-- 7. Authoritative Payments Ledger Integration & FK Hardening (public.payments)
-- ----------------------------------------------------------------------------

ALTER TABLE public.payments
  ADD COLUMN IF NOT EXISTS enrollment_id UUID REFERENCES public.course_enrollments(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS payment_request_id UUID REFERENCES public.fee_payment_requests(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS retained_tuition_amount NUMERIC(10,2) NOT NULL DEFAULT 0.00 CHECK (retained_tuition_amount >= 0 AND retained_tuition_amount = ROUND(retained_tuition_amount, 2)),
  ADD COLUMN IF NOT EXISTS excess_unrefunded_amount NUMERIC(10,2) NOT NULL DEFAULT 0.00 CHECK (excess_unrefunded_amount >= 0 AND excess_unrefunded_amount = ROUND(excess_unrefunded_amount, 2)),
  ADD COLUMN IF NOT EXISTS retained_tuition_paise BIGINT NOT NULL DEFAULT 0 CHECK (retained_tuition_paise >= 0 AND retained_tuition_paise = (retained_tuition_amount * 100)::BIGINT),
  ADD COLUMN IF NOT EXISTS excess_unrefunded_paise BIGINT NOT NULL DEFAULT 0 CHECK (excess_unrefunded_paise >= 0 AND excess_unrefunded_paise = (excess_unrefunded_amount * 100)::BIGINT);

CREATE INDEX IF NOT EXISTS idx_payments_enrollment_id ON public.payments(enrollment_id);
CREATE INDEX IF NOT EXISTS idx_payments_payment_request_id ON public.payments(payment_request_id);

-- Harden payments -> students foreign key from historical ON DELETE CASCADE to ON DELETE RESTRICT
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'payments_student_id_fkey'
      AND conrelid = 'public.payments'::regclass
  ) THEN
    ALTER TABLE public.payments DROP CONSTRAINT payments_student_id_fkey;
  END IF;

  ALTER TABLE public.payments
    ADD CONSTRAINT payments_student_id_fkey
    FOREIGN KEY (student_id)
    REFERENCES public.students(id)
    ON DELETE RESTRICT;
END $$;

ALTER TABLE public.payments ALTER COLUMN student_id DROP NOT NULL;
ALTER TABLE public.payments ALTER COLUMN student_name DROP NOT NULL;

-- Backfill pre-existing historical payments to satisfy monetary allocation constraint
-- (Ensures amount = retained_tuition_amount + excess_unrefunded_amount for historical records)
UPDATE public.payments
SET 
  retained_tuition_amount = amount,
  retained_tuition_paise = (amount * 100)::BIGINT,
  excess_unrefunded_amount = 0.00,
  excess_unrefunded_paise = 0
WHERE student_id IS NOT NULL
  AND retained_tuition_amount = 0.00
  AND excess_unrefunded_amount = 0.00
  AND amount > 0.00;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'chk_payments_strict_allocation_rules'
      AND conrelid = 'public.payments'::regclass
  ) THEN
    ALTER TABLE public.payments
      ADD CONSTRAINT chk_payments_strict_allocation_rules
      CHECK (
        -- Case 1: Standard Student-Allocated Payment (Online or Offline, Course or Subscription)
        (
          student_id IS NOT NULL 
          AND student_name IS NOT NULL 
          AND LENGTH(TRIM(student_name)) > 0
          AND amount = ROUND(amount, 2)
          AND (retained_tuition_amount + excess_unrefunded_amount) = amount
        )
        OR
        -- Case 2: Genuine Unmatched Razorpay Gateway Capture
        (
          student_id IS NULL
          AND student_name IS NULL
          AND enrollment_id IS NULL
          AND payment_request_id IS NULL
          AND payment_method = 'razorpay'
          AND status = 'verified'
          AND currency = 'INR'
          AND amount > 0.00
          AND amount = ROUND(amount, 2)
          AND (retained_tuition_amount + excess_unrefunded_amount) = amount
          AND transaction_ref LIKE 'pay\_%' ESCAPE '\'
          AND transaction_ref ~ '^pay_[a-zA-Z0-9]{14,24}$'
          AND raw_provider_payload IS NOT NULL
          AND (raw_provider_payload->>'id') IS NOT NULL
          AND (raw_provider_payload->>'id') = transaction_ref
        )
      );
  END IF;
END $$;

-- Payment enrollment consistency validation trigger
CREATE OR REPLACE FUNCTION public.trg_fn_validate_payment_enrollment_consistency()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_enrollment RECORD;
  v_request RECORD;
BEGIN
  IF NEW.enrollment_id IS NOT NULL THEN
    SELECT student_id, course_id INTO v_enrollment
    FROM public.course_enrollments
    WHERE id = NEW.enrollment_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Referenced course_enrollment % does not exist', NEW.enrollment_id;
    END IF;

    IF NEW.student_id IS DISTINCT FROM v_enrollment.student_id THEN
      RAISE EXCEPTION 'Payment student_id (%) does not match enrollment student_id (%)',
        NEW.student_id, v_enrollment.student_id;
    END IF;

    IF NEW.course_id IS NULL THEN
      NEW.course_id := v_enrollment.course_id;
    ELSIF NEW.course_id IS DISTINCT FROM v_enrollment.course_id THEN
      RAISE EXCEPTION 'Payment course_id (%) does not match enrollment course_id (%)',
        NEW.course_id, v_enrollment.course_id;
    END IF;
  END IF;

  IF NEW.payment_request_id IS NOT NULL THEN
    SELECT enrollment_id, student_id INTO v_request
    FROM public.fee_payment_requests
    WHERE id = NEW.payment_request_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Referenced fee_payment_request % does not exist', NEW.payment_request_id;
    END IF;

    IF NEW.enrollment_id IS DISTINCT FROM v_request.enrollment_id THEN
      RAISE EXCEPTION 'Payment enrollment_id (%) does not match request enrollment_id (%)',
        NEW.enrollment_id, v_request.enrollment_id;
    END IF;

    IF NEW.student_id IS DISTINCT FROM v_request.student_id THEN
      RAISE EXCEPTION 'Payment student_id (%) does not match request student_id (%)',
        NEW.student_id, v_request.student_id;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_payment_enrollment_consistency ON public.payments;
CREATE TRIGGER trg_validate_payment_enrollment_consistency
  BEFORE INSERT OR UPDATE ON public.payments
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_validate_payment_enrollment_consistency();

-- ----------------------------------------------------------------------------
-- 8. Refund Operations (public.fee_refund_operations)
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.fee_refund_operations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
  enrollment_id UUID REFERENCES public.course_enrollments(id) ON DELETE RESTRICT,
  student_id UUID REFERENCES public.students(id) ON DELETE RESTRICT,
  payment_request_id UUID REFERENCES public.fee_payment_requests(id) ON DELETE RESTRICT,
  refund_type TEXT NOT NULL CHECK (refund_type IN ('excess_refund', 'tuition_refund')),
  refund_amount NUMERIC(10,2) NOT NULL CHECK (refund_amount > 0 AND refund_amount = ROUND(refund_amount, 2)),
  refund_amount_paise BIGINT NOT NULL CHECK (refund_amount_paise > 0 AND refund_amount_paise = (refund_amount * 100)::BIGINT),
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'initiated', 'gateway_processing', 'completed', 'manual_action_required', 'failed_action_required')),
  idempotency_key TEXT NOT NULL UNIQUE, -- ref_ + 32 hex chars
  gateway_refund_id TEXT UNIQUE, -- e.g. rfnd_...
  gateway_arn TEXT,
  gateway_error_code TEXT,
  gateway_error_description TEXT,
  requires_institutional_resolution BOOLEAN NOT NULL DEFAULT FALSE,
  initiated_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  resolved_by UUID REFERENCES public.profiles(id) ON DELETE RESTRICT,
  resolution_notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_fee_refunds_payment ON public.fee_refund_operations(payment_id);
CREATE INDEX IF NOT EXISTS idx_fee_refunds_enrollment ON public.fee_refund_operations(enrollment_id);
CREATE INDEX IF NOT EXISTS idx_fee_refunds_student ON public.fee_refund_operations(student_id);
CREATE INDEX IF NOT EXISTS idx_fee_refunds_status ON public.fee_refund_operations(status);

DROP TRIGGER IF EXISTS trg_fee_refund_operations_updated_at ON public.fee_refund_operations;
CREATE TRIGGER trg_fee_refund_operations_updated_at
  BEFORE UPDATE ON public.fee_refund_operations
  FOR EACH ROW
  EXECUTE FUNCTION public.update_updated_at_column();

-- ----------------------------------------------------------------------------
-- 9. Immutable Reconciliation Audit Ledger (public.payment_reconciliations)
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.payment_reconciliations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
  student_id UUID NOT NULL REFERENCES public.students(id) ON DELETE RESTRICT,
  enrollment_id UUID REFERENCES public.course_enrollments(id) ON DELETE RESTRICT,
  reconciled_by UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  evidence_tier TEXT NOT NULL CHECK (evidence_tier IN ('gateway_payload_match', 'external_bank_proof')),
  evidence_reference TEXT NOT NULL,
  evidence_document_url TEXT,
  justification TEXT NOT NULL CHECK (LENGTH(TRIM(justification)) >= 10),
  reconciled_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT uq_reconciliation_payment
    UNIQUE (payment_id),

  CONSTRAINT chk_reconciliation_evidence_integrity
    CHECK (
      (
        evidence_tier = 'gateway_payload_match'
        AND evidence_reference ~ '^pay_[a-zA-Z0-9]{14,24}$'
      )
      OR
      (
        evidence_tier = 'external_bank_proof'
        AND evidence_reference ~ '^[a-zA-Z0-9]{12,30}$'
        AND evidence_document_url IS NOT NULL 
        AND LENGTH(TRIM(evidence_document_url)) >= 15
      )
    )
);

CREATE INDEX IF NOT EXISTS idx_reconciliations_student ON public.payment_reconciliations(student_id);
CREATE INDEX IF NOT EXISTS idx_reconciliations_enrollment ON public.payment_reconciliations(enrollment_id);
CREATE INDEX IF NOT EXISTS idx_reconciliations_admin ON public.payment_reconciliations(reconciled_by);

-- Normalized evidence uniqueness: Bank UTR numbers cannot be claimed more than once
CREATE UNIQUE INDEX IF NOT EXISTS idx_reconciliation_bank_utr_unique 
  ON public.payment_reconciliations(UPPER(TRIM(evidence_reference))) 
  WHERE (evidence_tier = 'external_bank_proof');

-- ----------------------------------------------------------------------------
-- 10. Multi-Target Request Accounting Synchronization Trigger
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.recalculate_single_request_summary(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_request RECORD;
  v_enrollment RECORD;
  v_total_paid NUMERIC(10,2) := 0.00;
  v_confirmed_tuition_refunds NUMERIC(10,2) := 0.00;
  v_unresolved_refunds_count INT := 0;
  v_net_retained NUMERIC(10,2) := 0.00;
  v_new_status TEXT;
  v_completed_at TIMESTAMPTZ;
  v_total_enrollment_retained NUMERIC(10,2) := 0.00;
  v_total_enrollment_tuition_refunds NUMERIC(10,2) := 0.00;
  v_enrollment_outstanding NUMERIC(10,2) := 0.00;
BEGIN
  -- Strict lock hierarchy: Lock Level 2 (fee_payment_requests)
  SELECT * INTO v_request
  FROM public.fee_payment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- 1. Sum verified tuition payments linked directly to this request
  SELECT COALESCE(SUM(retained_tuition_amount), 0.00)
  INTO v_total_paid
  FROM public.payments
  WHERE payment_request_id = p_request_id
    AND status = 'verified';

  -- 2. Sum confirmed tuition refunds applied against this request
  SELECT COALESCE(SUM(refund_amount), 0.00)
  INTO v_confirmed_tuition_refunds
  FROM public.fee_refund_operations
  WHERE payment_request_id = p_request_id
    AND refund_type = 'tuition_refund'
    AND status = 'completed';

  -- 3. Count any unresolved refund operations (tuition or excess)
  SELECT COUNT(*)
  INTO v_unresolved_refunds_count
  FROM public.fee_refund_operations
  WHERE payment_request_id = p_request_id
    AND status IN ('pending', 'initiated', 'gateway_processing', 'manual_action_required', 'failed_action_required');

  v_net_retained := GREATEST(0.00, v_total_paid - v_confirmed_tuition_refunds);

  -- 4. Calculate total enrollment-level outstanding tuition balance
  SELECT agreed_fee INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = v_request.enrollment_id;

  IF FOUND THEN
    SELECT COALESCE(SUM(retained_tuition_amount), 0.00)
    INTO v_total_enrollment_retained
    FROM public.payments
    WHERE enrollment_id = v_request.enrollment_id
      AND status = 'verified';

    SELECT COALESCE(SUM(refund_amount), 0.00)
    INTO v_total_enrollment_tuition_refunds
    FROM public.fee_refund_operations
    WHERE enrollment_id = v_request.enrollment_id
      AND refund_type = 'tuition_refund'
      AND status = 'completed';

    v_enrollment_outstanding := GREATEST(0.00, COALESCE(v_enrollment.agreed_fee, 0.00) - (v_total_enrollment_retained - v_total_enrollment_tuition_refunds));
  END IF;

  -- 5. Determine request lifecycle status
  IF v_request.status = 'cancelled' THEN
    v_new_status := 'cancelled';
    v_completed_at := v_request.completed_at;
  ELSIF v_enrollment_outstanding = 0.00 AND v_unresolved_refunds_count = 0 THEN
    IF v_net_retained >= v_request.amount_requested THEN
      v_new_status := 'completed';
      v_completed_at := COALESCE(v_request.completed_at, NOW());
    ELSE
      -- Fully settled at the enrollment level without requiring full payment on this specific request
      v_new_status := 'closed';
      v_completed_at := COALESCE(v_request.completed_at, NOW());
    END IF;
  ELSIF v_net_retained >= v_request.amount_requested AND v_unresolved_refunds_count = 0 THEN
    v_new_status := 'completed';
    v_completed_at := COALESCE(v_request.completed_at, NOW());
  ELSIF v_net_retained > 0.00 THEN
    v_new_status := 'partially_paid';
    v_completed_at := NULL;
  ELSIF NOW() > v_request.due_date AND v_request.status != 'completed' THEN
    v_new_status := 'overdue';
    v_completed_at := NULL;
  ELSE
    v_new_status := 'pending';
    v_completed_at := NULL;
  END IF;

  UPDATE public.fee_payment_requests
  SET 
    total_paid_amount = v_net_retained,
    status = v_new_status,
    completed_at = v_completed_at,
    has_unresolved_refunds = (v_unresolved_refunds_count > 0),
    updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_fn_sync_payment_request_accounting()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_req_ids UUID[] := ARRAY[]::UUID[];
  v_enrollment_req_ids UUID[];
  v_req_id UUID;
BEGIN
  IF TG_TABLE_NAME = 'payments' THEN
    IF TG_OP IN ('UPDATE', 'DELETE') AND OLD.payment_request_id IS NOT NULL THEN
      v_req_ids := array_append(v_req_ids, OLD.payment_request_id);
    END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') AND NEW.payment_request_id IS NOT NULL THEN
      v_req_ids := array_append(v_req_ids, NEW.payment_request_id);
    END IF;
  ELSIF TG_TABLE_NAME = 'fee_refund_operations' THEN
    IF TG_OP IN ('UPDATE', 'DELETE') AND OLD.payment_request_id IS NOT NULL THEN
      v_req_ids := array_append(v_req_ids, OLD.payment_request_id);
    END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') AND NEW.payment_request_id IS NOT NULL THEN
      v_req_ids := array_append(v_req_ids, NEW.payment_request_id);
    END IF;
    -- If refund has enrollment_id, also sync all active requests for that enrollment
    IF TG_OP IN ('INSERT', 'UPDATE') AND NEW.enrollment_id IS NOT NULL THEN
      SELECT array_agg(id) INTO v_enrollment_req_ids
      FROM public.fee_payment_requests
      WHERE enrollment_id = NEW.enrollment_id AND status NOT IN ('cancelled', 'closed');
      IF v_enrollment_req_ids IS NOT NULL THEN
        v_req_ids := v_req_ids || v_enrollment_req_ids;
      END IF;
    END IF;
  END IF;

  SELECT ARRAY(SELECT DISTINCT unnest(v_req_ids)) INTO v_req_ids;

  FOREACH v_req_id IN ARRAY v_req_ids
  LOOP
    IF v_req_id IS NOT NULL THEN
      PERFORM public.recalculate_single_request_summary(v_req_id);
    END IF;
  END LOOP;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_payments_sync_request_accounting ON public.payments;
CREATE TRIGGER trg_payments_sync_request_accounting
  AFTER INSERT OR UPDATE OR DELETE ON public.payments
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_sync_payment_request_accounting();

DROP TRIGGER IF EXISTS trg_refunds_sync_request_accounting ON public.fee_refund_operations;
CREATE TRIGGER trg_refunds_sync_request_accounting
  AFTER INSERT OR UPDATE OR DELETE ON public.fee_refund_operations
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_sync_payment_request_accounting();

-- ----------------------------------------------------------------------------
-- 11. Secure Fee-Request Creation & Cancellation RPCs
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_fee_payment_request(
  p_enrollment_id UUID,
  p_amount_requested NUMERIC,
  p_due_date TIMESTAMPTZ,
  p_amount_mode TEXT DEFAULT 'exact',
  p_min_flexible_amount NUMERIC DEFAULT NULL,
  p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id UUID := auth.uid();
  v_enrollment RECORD;
  v_course RECORD;
  v_student RECORD;
  v_total_retained NUMERIC(10,2) := 0.00;
  v_total_tuition_refunds NUMERIC(10,2) := 0.00;
  v_outstanding_balance NUMERIC(10,2) := 0.00;
  v_request_id UUID := gen_random_uuid();
  v_request_number TEXT;
BEGIN
  -- 1. Authorization: Only verified Admins or Super Admins
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_admin_id AND role IN ('super_admin', 'admin')
  ) THEN
    RAISE EXCEPTION 'Access denied: Only administrators can issue fee payment requests';
  END IF;

  -- 2. Validate input parameters
  IF p_amount_requested IS NULL OR p_amount_requested <= 0.00 OR p_amount_requested != ROUND(p_amount_requested, 2) THEN
    RAISE EXCEPTION 'amount_requested must be strictly positive with at most two decimal places';
  END IF;

  IF p_due_date IS NULL OR p_due_date <= NOW() THEN
    RAISE EXCEPTION 'due_date must be in the future';
  END IF;

  IF p_amount_mode NOT IN ('exact', 'flexible') THEN
    RAISE EXCEPTION 'amount_mode must be "exact" or "flexible"';
  END IF;

  IF p_amount_mode = 'flexible' THEN
    IF p_min_flexible_amount IS NULL OR p_min_flexible_amount <= 0.00 OR p_min_flexible_amount != ROUND(p_min_flexible_amount, 2) THEN
      RAISE EXCEPTION 'min_flexible_amount must be positive with at most two decimal places';
    END IF;
    IF p_min_flexible_amount > p_amount_requested THEN
      RAISE EXCEPTION 'min_flexible_amount cannot exceed amount_requested';
    END IF;
  ELSE
    p_min_flexible_amount := NULL;
  END IF;

  -- 3. Strict Global Lock Hierarchy: Lock Level 1 (course_enrollments)
  SELECT * INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = p_enrollment_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Enrollment % not found', p_enrollment_id;
  END IF;

  SELECT title INTO v_course FROM public.courses WHERE id = v_enrollment.course_id;
  SELECT id, student_id AS code, full_name, profile_id INTO v_student FROM public.students WHERE id = v_enrollment.student_id;

  -- 4. Calculate current outstanding tuition balance
  SELECT COALESCE(SUM(retained_tuition_amount), 0.00)
  INTO v_total_retained
  FROM public.payments
  WHERE enrollment_id = v_enrollment.id
    AND status = 'verified';

  SELECT COALESCE(SUM(refund_amount), 0.00)
  INTO v_total_tuition_refunds
  FROM public.fee_refund_operations
  WHERE enrollment_id = v_enrollment.id
    AND refund_type = 'tuition_refund'
    AND status = 'completed';

  v_outstanding_balance := GREATEST(0.00, COALESCE(v_enrollment.agreed_fee, 0.00) - (v_total_retained - v_total_tuition_refunds));

  IF v_outstanding_balance <= 0.00 THEN
    RAISE EXCEPTION 'Cannot issue fee request: Student has zero outstanding tuition liability for this course';
  END IF;

  IF p_amount_requested > v_outstanding_balance THEN
    RAISE EXCEPTION 'amount_requested (₹%) exceeds total outstanding course tuition balance (₹%)',
      p_amount_requested, v_outstanding_balance;
  END IF;

  -- 5. Generate unique request number and insert request (Level 2)
  v_request_number := 'REQ-' || TO_CHAR(NOW(), 'YYYYMMDD') || '-' || SUBSTRING(v_request_id::text, 1, 8);

  INSERT INTO public.fee_payment_requests (
    id,
    enrollment_id,
    student_id,
    request_number,
    amount_requested,
    amount_mode,
    min_flexible_amount,
    total_paid_amount,
    status,
    due_date,
    notes,
    requested_by,
    created_at,
    updated_at
  )
  VALUES (
    v_request_id,
    v_enrollment.id,
    v_student.id,
    v_request_number,
    p_amount_requested,
    p_amount_mode,
    p_min_flexible_amount,
    0.00,
    'pending',
    p_due_date,
    p_notes,
    v_admin_id,
    NOW(),
    NOW()
  );

  -- 6. Atomically emit student notification using valid enum value 'payment'
  IF v_student.profile_id IS NOT NULL THEN
    INSERT INTO public.notifications (
      user_id,
      title,
      message,
      type,
      read,
      created_at
    )
    VALUES (
      v_student.profile_id,
      'Fee Payment Request: ' || COALESCE(v_course.title, 'Course Tuition'),
      'A payment request of ₹' || TO_CHAR(p_amount_requested, 'FM999,999,990.00') || ' has been issued for ' || COALESCE(v_course.title, 'your course') || '. Due date: ' || TO_CHAR(p_due_date, 'DD Mon YYYY') || '.',
      'payment'::public.notification_type,
      FALSE,
      NOW()
    );
  END IF;

  RETURN jsonb_build_object(
    'success', TRUE,
    'request_id', v_request_id,
    'request_number', v_request_number,
    'enrollment_id', v_enrollment.id,
    'student_id', v_student.id,
    'amount_requested', p_amount_requested,
    'due_date', p_due_date
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.cancel_fee_payment_request(
  p_request_id UUID,
  p_cancellation_reason TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id UUID := auth.uid();
  v_enrollment_id UUID;
  v_request RECORD;
  v_enrollment RECORD;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_admin_id AND role IN ('super_admin', 'admin')
  ) THEN
    RAISE EXCEPTION 'Access denied: Only administrators can cancel fee requests';
  END IF;

  IF p_cancellation_reason IS NULL OR LENGTH(TRIM(p_cancellation_reason)) < 6 THEN
    RAISE EXCEPTION 'cancellation_reason is mandatory (minimum 6 characters)';
  END IF;

  -- 1. Read enrollment_id without locking to determine Level 1 target
  SELECT enrollment_id INTO v_enrollment_id
  FROM public.fee_payment_requests
  WHERE id = p_request_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Request % not found', p_request_id;
  END IF;

  -- 2. Lock Level 1 (course_enrollments) FOR UPDATE
  SELECT * INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = v_enrollment_id
  FOR UPDATE;

  -- 3. Lock Level 2 (fee_payment_requests) FOR UPDATE
  SELECT * INTO v_request
  FROM public.fee_payment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_request.status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'Cannot cancel request % because it is already %', p_request_id, v_request.status;
  END IF;

  -- 4. Cancel any active unexpired reservations on this request (Level 3)
  UPDATE public.fee_payment_reservations
  SET status = 'cancelled', updated_at = NOW()
  WHERE payment_request_id = p_request_id
    AND status = 'active';

  -- 5. Update request status
  UPDATE public.fee_payment_requests
  SET 
    status = 'cancelled',
    cancelled_at = NOW(),
    cancelled_by = v_admin_id,
    cancellation_reason = TRIM(p_cancellation_reason),
    updated_at = NOW()
  WHERE id = p_request_id;

  RETURN jsonb_build_object(
    'success', TRUE,
    'request_id', p_request_id,
    'status', 'cancelled',
    'cancellation_reason', p_cancellation_reason
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 11B. Authorized Offline Course Fee Payment RPC
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.record_offline_course_fee_payment(
  p_enrollment_id UUID,
  p_amount NUMERIC,
  p_payment_method TEXT,
  p_transaction_ref TEXT,
  p_payment_request_id UUID DEFAULT NULL,
  p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id UUID := auth.uid();
  v_admin_profile RECORD;
  v_enrollment RECORD;
  v_course RECORD;
  v_student RECORD;
  v_total_retained NUMERIC(10,2) := 0.00;
  v_total_tuition_refunds NUMERIC(10,2) := 0.00;
  v_outstanding_balance NUMERIC(10,2) := 0.00;
  v_payment_id UUID := gen_random_uuid();
  v_amount_paise BIGINT;
BEGIN
  -- 1. Authorization: Only verified Admins or Super Admins
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_admin_id AND role IN ('super_admin', 'admin')
  ) THEN
    RAISE EXCEPTION 'Access denied: Only administrators can record offline course fee payments';
  END IF;

  SELECT full_name, email INTO v_admin_profile FROM public.profiles WHERE id = v_admin_id;

  -- 2. Input validation
  IF p_amount IS NULL OR p_amount <= 0.00 OR p_amount != ROUND(p_amount, 2) THEN
    RAISE EXCEPTION 'amount must be strictly positive with at most two decimal places';
  END IF;

  IF p_payment_method NOT IN ('bank_transfer', 'upi', 'cash', 'cheque', 'card') THEN
    RAISE EXCEPTION 'Invalid offline payment_method: %. Must be bank_transfer, upi, cash, cheque, or card', p_payment_method;
  END IF;

  IF p_transaction_ref IS NULL OR LENGTH(TRIM(p_transaction_ref)) < 4 THEN
    RAISE EXCEPTION 'transaction_ref is mandatory (minimum 4 characters)';
  END IF;

  -- 3. Strict Lock Order: Lock Level 1 (course_enrollments) FOR UPDATE
  SELECT * INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = p_enrollment_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Enrollment % not found', p_enrollment_id;
  END IF;

  -- 4. Lock Level 2 (fee_payment_requests) FOR UPDATE if request specified
  IF p_payment_request_id IS NOT NULL THEN
    PERFORM 1 FROM public.fee_payment_requests
    WHERE id = p_payment_request_id AND enrollment_id = p_enrollment_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Fee payment request % not found for enrollment %', p_payment_request_id, p_enrollment_id;
    END IF;
  END IF;

  SELECT title INTO v_course FROM public.courses WHERE id = v_enrollment.course_id;
  SELECT id, student_id AS code, full_name, profile_id INTO v_student FROM public.students WHERE id = v_enrollment.student_id;

  -- 5. Calculate real-time outstanding tuition balance
  SELECT COALESCE(SUM(retained_tuition_amount), 0.00)
  INTO v_total_retained
  FROM public.payments
  WHERE enrollment_id = v_enrollment.id
    AND status = 'verified';

  SELECT COALESCE(SUM(refund_amount), 0.00)
  INTO v_total_tuition_refunds
  FROM public.fee_refund_operations
  WHERE enrollment_id = v_enrollment.id
    AND refund_type = 'tuition_refund'
    AND status = 'completed';

  v_outstanding_balance := GREATEST(0.00, COALESCE(v_enrollment.agreed_fee, 0.00) - (v_total_retained - v_total_tuition_refunds));

  IF v_outstanding_balance <= 0.00 THEN
    RAISE EXCEPTION 'Cannot record offline payment: Course fee obligation is already fully settled (0.00 balance)';
  END IF;

  IF p_amount > v_outstanding_balance THEN
    RAISE EXCEPTION 'Offline payment amount (₹%) exceeds current outstanding tuition liability (₹%)',
      p_amount, v_outstanding_balance;
  END IF;

  v_amount_paise := (p_amount * 100)::BIGINT;

  -- 6. Insert into authoritative Level 4 payments ledger
  INSERT INTO public.payments (
    id,
    transaction_ref,
    student_id,
    student_name,
    course_id,
    course_name,
    enrollment_id,
    payment_request_id,
    amount,
    currency,
    payment_method,
    status,
    payment_date,
    verified_by,
    notes,
    retained_tuition_amount,
    excess_unrefunded_amount,
    retained_tuition_paise,
    excess_unrefunded_paise,
    raw_provider_payload,
    created_at,
    updated_at
  )
  VALUES (
    v_payment_id,
    TRIM(p_transaction_ref),
    v_student.id,
    v_student.full_name,
    v_enrollment.course_id,
    v_course.title,
    v_enrollment.id,
    p_payment_request_id,
    p_amount,
    'INR',
    p_payment_method::public.payment_method,
    'verified'::public.payment_status,
    NOW(),
    'Admin (' || COALESCE(v_admin_profile.full_name, 'Staff') || ')',
    p_notes,
    p_amount,
    0.00,
    v_amount_paise,
    0,
    jsonb_build_object(
      'recorded_by', v_admin_id,
      'recorded_at', NOW(),
      'offline_method', p_payment_method,
      'receipt_number', 'REC-' || REPLACE(TRIM(p_transaction_ref), ' ', '-')
    ),
    NOW(),
    NOW()
  );

  -- 7. Emit student notification atomically
  IF v_student.profile_id IS NOT NULL THEN
    INSERT INTO public.notifications (
      user_id,
      title,
      message,
      type,
      read,
      created_at
    )
    VALUES (
      v_student.profile_id,
      'Offline Payment Recorded: ' || COALESCE(v_course.title, 'Course Tuition'),
      'An offline payment of ₹' || TO_CHAR(p_amount, 'FM999,999,990.00') || ' (' || UPPER(p_payment_method) || ') has been verified and applied to your tuition ledger.',
      'payment'::public.notification_type,
      FALSE,
      NOW()
    );
  END IF;

  RETURN jsonb_build_object(
    'success', TRUE,
    'payment_id', v_payment_id,
    'enrollment_id', v_enrollment.id,
    'student_id', v_student.id,
    'amount', p_amount,
    'payment_method', p_payment_method,
    'transaction_ref', TRIM(p_transaction_ref),
    'receipt_number', 'REC-' || REPLACE(TRIM(p_transaction_ref), ' ', '-')
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 12. Atomic Checkout Reservation RPC (public.create_course_fee_checkout_reservation)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_course_fee_checkout_reservation(
  p_request_id UUID,
  p_amount NUMERIC
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id UUID := auth.uid();
  v_enrollment_id UUID;
  v_request RECORD;
  v_enrollment RECORD;
  v_student RECORD;
  v_total_retained NUMERIC(10,2) := 0.00;
  v_total_tuition_refunds NUMERIC(10,2) := 0.00;
  v_outstanding_balance NUMERIC(10,2) := 0.00;
  v_active_reserved NUMERIC(10,2) := 0.00;
  v_available_balance NUMERIC(10,2) := 0.00;
  v_reservation_id UUID := gen_random_uuid();
  v_receipt_reference TEXT;
  v_amount_paise BIGINT;
  v_expires_at TIMESTAMPTZ := NOW() + INTERVAL '15 minutes';
  v_active_unresolved_refunds_count INT := 0;
BEGIN
  IF p_amount IS NULL OR p_amount <= 0.00 OR p_amount != ROUND(p_amount, 2) THEN
    RAISE EXCEPTION 'Checkout reservation amount must be strictly greater than 0 with at most two decimal places';
  END IF;

  -- 1. Read enrollment_id without locking to determine Level 1 target
  SELECT enrollment_id INTO v_enrollment_id
  FROM public.fee_payment_requests
  WHERE id = p_request_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fee payment request % not found', p_request_id;
  END IF;

  -- 2. Lock Level 1: course_enrollments FOR UPDATE
  SELECT * INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = v_enrollment_id
  FOR UPDATE;

  -- 3. Lock Level 2: fee_payment_requests FOR UPDATE
  SELECT * INTO v_request
  FROM public.fee_payment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_request.status IN ('completed', 'cancelled', 'closed') THEN
    RAISE EXCEPTION 'Fee payment request is % and cannot accept checkouts', v_request.status;
  END IF;

  SELECT s.id, s.student_id AS code, s.full_name, s.email, s.phone
  INTO v_student
  FROM public.students s
  WHERE s.id = v_request.student_id;

  -- Authorization check: Caller must be Super Admin, Admin, or the owning Student
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_caller_id AND role IN ('super_admin', 'admin')
  ) THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.students
      WHERE id = v_request.student_id AND profile_id = v_caller_id
    ) THEN
      RAISE EXCEPTION 'Access denied: You do not own this fee payment request';
    END IF;
  END IF;

  -- Expire stale reservations
  UPDATE public.fee_payment_reservations
  SET status = 'expired', updated_at = NOW()
  WHERE status = 'active'
    AND expires_at < NOW();

  -- Block checkout if active unresolved refunds exist on this enrollment
  SELECT COUNT(*) INTO v_active_unresolved_refunds_count
  FROM public.fee_refund_operations
  WHERE enrollment_id = v_enrollment.id
    AND status IN ('pending', 'initiated', 'gateway_processing', 'manual_action_required', 'failed_action_required');

  IF v_active_unresolved_refunds_count > 0 THEN
    RAISE EXCEPTION 'Checkout blocked: Active unresolved refund is currently pending on this enrollment.';
  END IF;

  -- Calculate real-time outstanding tuition balance
  SELECT COALESCE(SUM(retained_tuition_amount), 0.00)
  INTO v_total_retained
  FROM public.payments
  WHERE enrollment_id = v_enrollment.id
    AND status = 'verified';

  SELECT COALESCE(SUM(refund_amount), 0.00)
  INTO v_total_tuition_refunds
  FROM public.fee_refund_operations
  WHERE enrollment_id = v_enrollment.id
    AND refund_type = 'tuition_refund'
    AND status = 'completed';

  v_outstanding_balance := GREATEST(0.00, COALESCE(v_enrollment.agreed_fee, 0.00) - (v_total_retained - v_total_tuition_refunds));

  IF v_outstanding_balance <= 0.00 THEN
    RAISE EXCEPTION 'Course fee obligation is already fully settled (outstanding balance: 0.00)';
  END IF;

  -- Calculate active reservations across ALL requests belonging to this enrollment
  SELECT COALESCE(SUM(reserved_amount), 0.00)
  INTO v_active_reserved
  FROM public.fee_payment_reservations
  WHERE enrollment_id = v_enrollment.id
    AND status = 'active'
    AND expires_at >= NOW();

  v_available_balance := GREATEST(0.00, v_outstanding_balance - v_active_reserved);

  IF p_amount > v_available_balance THEN
    RAISE EXCEPTION 'Requested checkout amount (₹%) exceeds available unreserved balance (₹%). Active checkout reservation holds these funds.',
      p_amount, v_available_balance;
  END IF;

  IF v_request.amount_mode = 'exact' AND p_amount != v_request.amount_requested THEN
    RAISE EXCEPTION 'Exact payment mode requires checkout amount to match requested sum of ₹%', v_request.amount_requested;
  ELSIF v_request.amount_mode = 'flexible' THEN
    IF p_amount > v_request.amount_requested THEN
      RAISE EXCEPTION 'Flexible payment amount cannot exceed request ceiling of ₹%', v_request.amount_requested;
    END IF;
    IF v_request.min_flexible_amount IS NOT NULL AND p_amount < v_request.min_flexible_amount THEN
      RAISE EXCEPTION 'Flexible payment amount cannot be less than minimum allowed instalment of ₹%', v_request.min_flexible_amount;
    END IF;
  END IF;

  v_receipt_reference := 'rcpt_' || REPLACE(v_reservation_id::text, '-', '');
  v_amount_paise := (p_amount * 100)::BIGINT;

  -- Insert Level 3 reservation
  INSERT INTO public.fee_payment_reservations (
    id,
    payment_request_id,
    enrollment_id,
    student_id,
    reserved_amount,
    reserved_amount_paise,
    razorpay_order_id,
    receipt_reference,
    status,
    expires_at,
    created_at,
    updated_at
  )
  VALUES (
    v_reservation_id,
    v_request.id,
    v_enrollment.id,
    v_student.id,
    p_amount,
    v_amount_paise,
    'order_pending_' || v_receipt_reference,
    v_receipt_reference,
    'active',
    v_expires_at,
    NOW(),
    NOW()
  );

  RETURN jsonb_build_object(
    'success', TRUE,
    'reservation_id', v_reservation_id,
    'payment_request_id', v_request.id,
    'enrollment_id', v_enrollment.id,
    'student_id', v_student.id,
    'student_code', v_student.code,
    'student_name', v_student.full_name,
    'amount', p_amount,
    'amount_paise', v_amount_paise,
    'receipt_reference', v_receipt_reference,
    'expires_at', v_expires_at
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 13. Atomic Payment Reconciliation RPC (public.reconcile_unmatched_gateway_payment)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.reconcile_unmatched_gateway_payment(
  p_payment_id UUID,
  p_student_id UUID,
  p_enrollment_id UUID,
  p_evidence_tier TEXT,
  p_evidence_reference TEXT,
  p_evidence_document_url TEXT,
  p_justification TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id UUID := auth.uid();
  v_payment RECORD;
  v_student RECORD;
  v_enrollment RECORD;
  v_existing_reconciliation RECORD;
  v_total_retained NUMERIC(10,2) := 0.00;
  v_total_tuition_refunds NUMERIC(10,2) := 0.00;
  v_outstanding_balance NUMERIC(10,2) := 0.00;
  v_retained_tuition NUMERIC(10,2) := 0.00;
  v_excess_refund NUMERIC(10,2) := 0.00;
  v_retained_paise BIGINT := 0;
  v_excess_paise BIGINT := 0;
  v_refund_op_id UUID;
  v_order_id TEXT;
  v_matched_reservation RECORD;
BEGIN
  -- 1. Authorization: Strictly Super Admins
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_admin_id AND role = 'super_admin'
  ) THEN
    RAISE EXCEPTION 'Access denied: Super Admin authority is strictly required to reconcile payments';
  END IF;

  -- 2. Validate evidence
  IF p_evidence_tier NOT IN ('gateway_payload_match', 'external_bank_proof') THEN
    RAISE EXCEPTION 'Invalid evidence_tier: %. Must be "gateway_payload_match" or "external_bank_proof"', p_evidence_tier;
  END IF;

  IF p_evidence_reference IS NULL OR LENGTH(TRIM(p_evidence_reference)) < 6 THEN
    RAISE EXCEPTION 'Evidence reference is mandatory (minimum 6 characters)';
  END IF;

  IF p_justification IS NULL OR LENGTH(TRIM(p_justification)) < 10 THEN
    RAISE EXCEPTION 'Reconciliation justification is mandatory (minimum 10 characters)';
  END IF;

  -- Validate student exists
  SELECT id, full_name, student_id AS code, email, phone
  INTO v_student
  FROM public.students
  WHERE id = p_student_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Student % not found', p_student_id;
  END IF;

  -- 3. Lock Level 1 (course_enrollments) if enrollment provided
  IF p_enrollment_id IS NOT NULL THEN
    SELECT * INTO v_enrollment
    FROM public.course_enrollments
    WHERE id = p_enrollment_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Enrollment % not found', p_enrollment_id;
    END IF;

    IF v_enrollment.student_id != p_student_id THEN
      RAISE EXCEPTION 'Enrollment % does not belong to student %', p_enrollment_id, p_student_id;
    END IF;
  END IF;

  -- 4. Lock Level 4 (payments)
  SELECT * INTO v_payment
  FROM public.payments
  WHERE id = p_payment_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Payment record % not found', p_payment_id;
  END IF;

  -- If payment had a payment_request_id, lock Level 2 before modifying
  IF v_payment.payment_request_id IS NOT NULL THEN
    PERFORM 1 FROM public.fee_payment_requests WHERE id = v_payment.payment_request_id FOR UPDATE;
  END IF;

  -- 5. Idempotency Check
  IF v_payment.student_id IS NOT NULL THEN
    SELECT * INTO v_existing_reconciliation
    FROM public.payment_reconciliations
    WHERE payment_id = p_payment_id;

    IF v_payment.student_id = p_student_id AND (p_enrollment_id IS NULL OR v_payment.enrollment_id = p_enrollment_id) THEN
      RETURN jsonb_build_object(
        'success', TRUE,
        'idempotent', TRUE,
        'message', 'Payment is already reconciled to this student/enrollment',
        'payment_id', v_payment.id,
        'student_id', v_payment.student_id,
        'enrollment_id', v_payment.enrollment_id,
        'reconciliation_id', v_existing_reconciliation.id
      );
    ELSE
      RAISE EXCEPTION 'Payment % is already reconciled to another student/enrollment and cannot be reassigned', p_payment_id;
    END IF;
  END IF;

  -- 6. Evidence Validation Rules
  IF p_evidence_tier = 'gateway_payload_match' THEN
    v_order_id := v_payment.raw_provider_payload->>'order_id';
    IF v_order_id IS NOT NULL THEN
      SELECT * INTO v_matched_reservation
      FROM public.fee_payment_reservations
      WHERE razorpay_order_id = v_order_id;

      IF FOUND AND v_matched_reservation.student_id != p_student_id THEN
        RAISE EXCEPTION 'Gateway order % was generated for student %, not candidate %',
          v_order_id, v_matched_reservation.student_id, p_student_id;
      END IF;
    END IF;
  ELSIF p_evidence_tier = 'external_bank_proof' THEN
    IF p_evidence_document_url IS NULL OR LENGTH(TRIM(p_evidence_document_url)) < 15 THEN
      RAISE EXCEPTION 'External bank proof requires a verified document URL (minimum 15 characters)';
    END IF;
    IF LENGTH(TRIM(p_evidence_reference)) < 12 OR TRIM(p_evidence_reference) !~ '^[a-zA-Z0-9]{12,30}$' THEN
      RAISE EXCEPTION 'Bank UTR reference must be 12-30 alphanumeric characters';
    END IF;
  END IF;

  -- 7. Calculate Retained Tuition & Excess
  IF p_enrollment_id IS NOT NULL THEN
    SELECT COALESCE(SUM(retained_tuition_amount), 0.00)
    INTO v_total_retained
    FROM public.payments
    WHERE enrollment_id = p_enrollment_id
      AND status = 'verified'
      AND id != v_payment.id;

    SELECT COALESCE(SUM(refund_amount), 0.00)
    INTO v_total_tuition_refunds
    FROM public.fee_refund_operations
    WHERE enrollment_id = p_enrollment_id
      AND refund_type = 'tuition_refund'
      AND status = 'completed';

    v_outstanding_balance := GREATEST(0.00, COALESCE(v_enrollment.agreed_fee, 0.00) - (v_total_retained - v_total_tuition_refunds));

    -- Retain tuition up to the exact outstanding liability; excess queued for refund
    v_retained_tuition := LEAST(v_payment.amount, v_outstanding_balance);
    v_excess_refund := v_payment.amount - v_retained_tuition;
  ELSE
    -- Reconciled to student account but not linked to course enrollment; whole amount treated as excess/unallocated
    v_retained_tuition := 0.00;
    v_excess_refund := v_payment.amount;
  END IF;

  v_retained_paise := (v_retained_tuition * 100)::BIGINT;
  v_excess_paise := (v_excess_refund * 100)::BIGINT;

  -- 8. If excess exists, queue excess refund operation (Level 5)
  IF v_excess_refund > 0.00 THEN
    v_refund_op_id := gen_random_uuid();
    INSERT INTO public.fee_refund_operations (
      id,
      payment_id,
      enrollment_id,
      student_id,
      payment_request_id,
      refund_type,
      refund_amount,
      refund_amount_paise,
      status,
      idempotency_key,
      requires_institutional_resolution,
      created_at,
      updated_at
    )
    VALUES (
      v_refund_op_id,
      v_payment.id,
      p_enrollment_id,
      p_student_id,
      NULL,
      'excess_refund',
      v_excess_refund,
      v_excess_paise,
      'pending',
      'ref_' || REPLACE(v_refund_op_id::text, '-', ''),
      TRUE,
      NOW(),
      NOW()
    );
  END IF;

  -- 9. Update payment record (Level 4)
  UPDATE public.payments
  SET 
    student_id = v_student.id,
    student_name = v_student.full_name,
    enrollment_id = p_enrollment_id,
    retained_tuition_amount = v_retained_tuition,
    excess_unrefunded_amount = v_excess_refund,
    retained_tuition_paise = v_retained_paise,
    excess_unrefunded_paise = v_excess_paise,
    metadata = jsonb_set(
      COALESCE(metadata, '{}'::jsonb),
      '{reconciliation}',
      jsonb_build_object(
        'reconciled_by', v_admin_id,
        'reconciled_at', NOW(),
        'evidence_tier', p_evidence_tier,
        'evidence_reference', TRIM(p_evidence_reference),
        'justification', TRIM(p_justification)
      )
    ),
    updated_at = NOW()
  WHERE id = v_payment.id;

  -- 10. Insert permanent immutable audit record
  INSERT INTO public.payment_reconciliations (
    payment_id,
    student_id,
    enrollment_id,
    reconciled_by,
    evidence_tier,
    evidence_reference,
    evidence_document_url,
    justification,
    reconciled_at
  )
  VALUES (
    v_payment.id,
    v_student.id,
    p_enrollment_id,
    v_admin_id,
    p_evidence_tier,
    TRIM(p_evidence_reference),
    p_evidence_document_url,
    TRIM(p_justification),
    NOW()
  );

  RETURN jsonb_build_object(
    'success', TRUE,
    'payment_id', v_payment.id,
    'student_id', v_student.id,
    'student_name', v_student.full_name,
    'enrollment_id', p_enrollment_id,
    'retained_tuition', v_retained_tuition,
    'excess_refund_queued', v_excess_refund,
    'refund_operation_id', v_refund_op_id
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 14. Audited Enrollment Agreed Fee Correction RPC (public.reconcile_enrollment_agreed_fee)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.reconcile_enrollment_agreed_fee(
  p_enrollment_id UUID,
  p_new_fee NUMERIC,
  p_new_category TEXT,
  p_waiver_reason TEXT,
  p_justification TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id UUID := auth.uid();
  v_enrollment RECORD;
  v_course RECORD;
  v_total_retained NUMERIC(10,2) := 0.00;
  v_total_tuition_refunds NUMERIC(10,2) := 0.00;
  v_net_retained NUMERIC(10,2) := 0.00;
  v_token UUID := gen_random_uuid();
  v_trimmed_reason TEXT := NULL;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_admin_id AND role = 'super_admin'
  ) THEN
    RAISE EXCEPTION 'Access denied: Super Admin authority is strictly required to modify agreed fees';
  END IF;

  IF p_justification IS NULL OR LENGTH(TRIM(p_justification)) < 10 THEN
    RAISE EXCEPTION 'Correction justification is mandatory (minimum 10 characters)';
  END IF;

  IF p_new_category NOT IN ('standard', 'universal_free', 'scholarship_waiver') THEN
    RAISE EXCEPTION 'Invalid fee_category: %', p_new_category;
  END IF;

  IF p_new_fee IS NULL OR p_new_fee < 0.00 OR p_new_fee != ROUND(p_new_fee, 2) THEN
    RAISE EXCEPTION 'new_fee must be non-negative with at most two decimal places';
  END IF;

  -- Lock Level 1: course_enrollments FOR UPDATE
  SELECT * INTO v_enrollment
  FROM public.course_enrollments
  WHERE id = p_enrollment_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Enrollment % not found', p_enrollment_id;
  END IF;

  SELECT COALESCE(SUM(retained_tuition_amount), 0.00)
  INTO v_total_retained
  FROM public.payments
  WHERE enrollment_id = v_enrollment.id
    AND status = 'verified';

  SELECT COALESCE(SUM(refund_amount), 0.00)
  INTO v_total_tuition_refunds
  FROM public.fee_refund_operations
  WHERE enrollment_id = v_enrollment.id
    AND refund_type = 'tuition_refund'
    AND status = 'completed';

  v_net_retained := GREATEST(0.00, v_total_retained - v_total_tuition_refunds);

  IF p_new_fee < v_net_retained THEN
    RAISE EXCEPTION 'Cannot reduce agreed fee (₹%) below already retained tuition credit (₹%). Issue tuition refunds first.',
      p_new_fee, v_net_retained;
  END IF;

  IF p_new_category = 'scholarship_waiver' THEN
    IF p_new_fee != 0.00 THEN
      RAISE EXCEPTION 'Scholarship waiver requires agreed fee to be 0.00';
    END IF;
    IF p_waiver_reason IS NULL OR LENGTH(TRIM(p_waiver_reason)) < 10 THEN
      RAISE EXCEPTION 'Scholarship waiver requires a documented waiver_reason (minimum 10 characters)';
    END IF;
    v_trimmed_reason := TRIM(p_waiver_reason);
  ELSIF p_new_category = 'universal_free' THEN
    SELECT * INTO v_course FROM public.courses WHERE id = v_enrollment.course_id;
    IF v_course.is_tuition_free IS NOT TRUE THEN
      RAISE EXCEPTION 'Cannot assign universal_free category because course "%" is not designated tuition-free in catalog', v_course.title;
    END IF;
    IF p_new_fee != 0.00 THEN
      RAISE EXCEPTION 'Universal free category requires agreed fee to be 0.00';
    END IF;
  ELSIF p_new_category = 'standard' THEN
    IF p_new_fee <= 0.00 THEN
      RAISE EXCEPTION 'Standard paid category requires agreed fee to be strictly greater than 0.00';
    END IF;
  END IF;

  -- 1. Insert append-only fee correction record with cryptographic token (is_consumed = FALSE)
  INSERT INTO public.course_enrollment_fee_corrections (
    enrollment_id,
    old_agreed_fee,
    new_agreed_fee,
    old_fee_category,
    new_fee_category,
    waiver_reason,
    justification,
    approved_by,
    correction_token,
    is_consumed,
    created_at
  )
  VALUES (
    p_enrollment_id,
    v_enrollment.agreed_fee,
    p_new_fee,
    v_enrollment.fee_category,
    p_new_category,
    v_trimmed_reason,
    TRIM(p_justification),
    v_admin_id,
    v_token,
    FALSE,
    NOW()
  );

  -- 2. Execute enrollment update passing the authenticated correction token (validated and consumed by trigger)
  UPDATE public.course_enrollments
  SET 
    agreed_fee = p_new_fee,
    fee_category = p_new_category,
    waiver_reason = v_trimmed_reason,
    waiver_approved_by = CASE WHEN p_new_category = 'scholarship_waiver' THEN v_admin_id ELSE NULL END,
    waiver_approved_at = CASE WHEN p_new_category = 'scholarship_waiver' THEN NOW() ELSE NULL END,
    last_correction_token = v_token
  WHERE id = p_enrollment_id;

  RETURN jsonb_build_object(
    'success', TRUE,
    'enrollment_id', p_enrollment_id,
    'old_fee', v_enrollment.agreed_fee,
    'new_fee', p_new_fee,
    'new_category', p_new_category,
    'correction_token', v_token
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 15. Student Deletion Guardrails Hardening (Safe Deletion RPC Updates)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.check_student_deletion_eligibility(p_student_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_student RECORD;
  v_payments_count INT := 0;
  v_invoices_count INT := 0;
  v_enrollments_count INT := 0;
  v_fee_requests_count INT := 0;
  v_fee_reservations_count INT := 0;
  v_fee_refunds_count INT := 0;
  v_reconciliations_count INT := 0;
  v_corrections_count INT := 0;
  v_subscriptions_count INT := 0;
  v_assessments_count INT := 0;
  v_career_appointments_count INT := 0;
  v_career_action_plans_count INT := 0;
  v_lesson_progress_count INT := 0;
  v_live_class_attendees_count INT := 0;
  v_assignment_submissions_count INT := 0;
  v_is_eligible BOOLEAN := TRUE;
  v_reasons TEXT[] := ARRAY[]::TEXT[];
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND role = 'super_admin'
  ) THEN
    RAISE EXCEPTION 'Access denied. Only Super Admins can check student deletion eligibility.';
  END IF;

  SELECT id, student_id AS code, full_name, email, profile_id
  INTO v_student
  FROM public.students
  WHERE id = p_student_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Student % not found', p_student_id;
  END IF;

  -- 1. Financial Transactions Ledger
  IF to_regclass('public.payments') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.payments WHERE student_id = $1'
      INTO v_payments_count USING p_student_id;
  END IF;

  -- 2. Legacy Billing Invoices
  IF to_regclass('public.invoices') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.invoices WHERE student_id = $1'
      INTO v_invoices_count USING p_student_id;
  END IF;

  -- 3. Academic Course Enrollments
  IF to_regclass('public.course_enrollments') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.course_enrollments WHERE student_id = $1'
      INTO v_enrollments_count USING p_student_id;
  END IF;

  -- 4. Course Fee Payment Requests
  IF to_regclass('public.fee_payment_requests') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.fee_payment_requests WHERE student_id = $1'
      INTO v_fee_requests_count USING p_student_id;
  END IF;

  -- 5. Active or Historical Fee Payment Reservations
  IF to_regclass('public.fee_payment_reservations') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.fee_payment_reservations WHERE student_id = $1'
      INTO v_fee_reservations_count USING p_student_id;
  END IF;

  -- 6. Fee Refund Operations
  IF to_regclass('public.fee_refund_operations') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.fee_refund_operations WHERE student_id = $1'
      INTO v_fee_refunds_count USING p_student_id;
  END IF;

  -- 7. Payment Reconciliations
  IF to_regclass('public.payment_reconciliations') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.payment_reconciliations WHERE student_id = $1'
      INTO v_reconciliations_count USING p_student_id;
  END IF;

  -- 8. Enrollment Fee Corrections
  IF to_regclass('public.course_enrollment_fee_corrections') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.course_enrollment_fee_corrections ce JOIN public.course_enrollments e ON e.id = ce.enrollment_id WHERE e.student_id = $1'
      INTO v_corrections_count USING p_student_id;
  END IF;

  -- 9. Student Subscriptions
  IF to_regclass('public.student_subscriptions') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.student_subscriptions WHERE student_id = $1'
      INTO v_subscriptions_count USING p_student_id;
  END IF;

  -- 10. Academic Assessment Results
  IF to_regclass('public.assessment_results') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.assessment_results WHERE student_id = $1'
      INTO v_assessments_count USING p_student_id;
  END IF;

  -- 11. Career Appointments
  IF to_regclass('public.career_appointments') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.career_appointments WHERE student_id = $1'
      INTO v_career_appointments_count USING p_student_id;
  END IF;

  -- 12. Career Action Plans
  IF to_regclass('public.career_action_plans') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.career_action_plans WHERE student_id = $1'
      INTO v_career_action_plans_count USING p_student_id;
  END IF;

  -- 13. Lesson Progress
  IF to_regclass('public.lesson_progress') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.lesson_progress WHERE student_id = $1'
      INTO v_lesson_progress_count USING p_student_id;
  END IF;

  -- 14. Live Class Attendees
  IF to_regclass('public.live_class_attendees') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.live_class_attendees WHERE student_id = $1'
      INTO v_live_class_attendees_count USING p_student_id;
  END IF;

  -- 15. Assignment Submissions
  IF to_regclass('public.assignment_submissions') IS NOT NULL THEN
    EXECUTE 'SELECT COUNT(*) FROM public.assignment_submissions WHERE student_id = $1'
      INTO v_assignment_submissions_count USING p_student_id;
  END IF;

  -- Every single dependency counter participates in setting v_is_eligible := FALSE
  IF v_payments_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s financial payment transaction(s).', v_payments_count));
  END IF;

  IF v_invoices_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s billing invoice(s).', v_invoices_count));
  END IF;

  IF v_enrollments_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s academic course enrollment(s).', v_enrollments_count));
  END IF;

  IF v_fee_requests_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s course-fee payment request(s).', v_fee_requests_count));
  END IF;

  IF v_fee_reservations_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s checkout reservation record(s).', v_fee_reservations_count));
  END IF;

  IF v_fee_refunds_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s fee refund operation(s).', v_fee_refunds_count));
  END IF;

  IF v_reconciliations_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s payment reconciliation record(s).', v_reconciliations_count));
  END IF;

  IF v_corrections_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s fee correction history record(s).', v_corrections_count));
  END IF;

  IF v_subscriptions_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s subscription record(s).', v_subscriptions_count));
  END IF;

  IF v_assessments_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s assessment result(s).', v_assessments_count));
  END IF;

  IF v_career_appointments_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s career appointment(s).', v_career_appointments_count));
  END IF;

  IF v_career_action_plans_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s career action plan(s).', v_career_action_plans_count));
  END IF;

  IF v_lesson_progress_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s lesson progress record(s).', v_lesson_progress_count));
  END IF;

  IF v_live_class_attendees_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s live class attendance record(s).', v_live_class_attendees_count));
  END IF;

  IF v_assignment_submissions_count > 0 THEN
    v_is_eligible := FALSE;
    v_reasons := array_append(v_reasons, format('Student has %s assignment submission(s).', v_assignment_submissions_count));
  END IF;

  RETURN jsonb_build_object(
    'is_eligible', v_is_eligible,
    'reasons', v_reasons,
    'counts', jsonb_build_object(
      'payments', v_payments_count,
      'invoices', v_invoices_count,
      'enrollments', v_enrollments_count,
      'fee_requests', v_fee_requests_count,
      'fee_reservations', v_fee_reservations_count,
      'fee_refunds', v_fee_refunds_count,
      'reconciliations', v_reconciliations_count,
      'corrections', v_corrections_count,
      'subscriptions', v_subscriptions_count,
      'assessments', v_assessments_count,
      'career_appointments', v_career_appointments_count,
      'career_action_plans', v_career_action_plans_count,
      'lesson_progress', v_lesson_progress_count,
      'live_class_attendees', v_live_class_attendees_count,
      'assignment_submissions', v_assignment_submissions_count
    )
  );
END;
$$;

-- Atomic Safe Student Deletion RPC updated to protect all new course-fee entities
CREATE OR REPLACE FUNCTION public.safe_delete_student(p_student_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id UUID := auth.uid();
  v_student RECORD;
  v_eligibility JSONB;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_admin_id AND role = 'super_admin'
  ) THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'PERMISSION_DENIED',
      'message', 'Only Super Administrators can perform student deletion.'
    );
  END IF;

  -- Acquire transaction-level advisory lock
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
      'message', 'Super Administrators cannot delete their own account.'
    );
  END IF;

  -- Check complete eligibility across all academic and financial dependencies
  v_eligibility := public.check_student_deletion_eligibility(p_student_id);

  IF (v_eligibility->>'is_eligible')::BOOLEAN IS NOT TRUE THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'PROTECTED_DEPENDENCIES_EXIST',
      'message', format('Student "%s" (%s) cannot be deleted because protected records exist.', v_student.full_name, v_student.student_id),
      'counts', v_eligibility->'counts',
      'reasons', v_eligibility->'reasons'
    );
  END IF;

  -- Safely delete non-ledger junction records
  IF to_regclass('public.student_categories') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.student_categories WHERE student_id = $1' USING p_student_id;
  END IF;

  IF v_student.profile_id IS NOT NULL AND to_regclass('public.notifications') IS NOT NULL THEN
    EXECUTE 'DELETE FROM public.notifications WHERE user_id = $1' USING v_student.profile_id;
  END IF;

  DELETE FROM public.students WHERE id = p_student_id;

  RETURN jsonb_build_object(
    'success', TRUE,
    'message', format('Student "%s" (%s) successfully removed.', v_student.full_name, v_student.student_id),
    'deleted_student_id', p_student_id
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 16. Row Level Security & Explicit Permission Grants
-- ----------------------------------------------------------------------------

ALTER TABLE public.course_enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fee_payment_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fee_payment_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fee_refund_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_reconciliations ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.course_enrollments FORCE ROW LEVEL SECURITY;
ALTER TABLE public.fee_payment_requests FORCE ROW LEVEL SECURITY;
ALTER TABLE public.fee_payment_reservations FORCE ROW LEVEL SECURITY;
ALTER TABLE public.fee_refund_operations FORCE ROW LEVEL SECURITY;
ALTER TABLE public.payment_reconciliations FORCE ROW LEVEL SECURITY;

-- Remove broad Admin FOR ALL policies on course_enrollments that could bypass workflow triggers
DROP POLICY IF EXISTS "Admins manage enrollments" ON public.course_enrollments;
DROP POLICY IF EXISTS "Admins view all enrollments" ON public.course_enrollments;
CREATE POLICY "Admins view all enrollments"
  ON public.course_enrollments
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  );

DROP POLICY IF EXISTS "Admins insert enrollments" ON public.course_enrollments;
CREATE POLICY "Admins insert enrollments"
  ON public.course_enrollments
  FOR INSERT
  TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  );

DROP POLICY IF EXISTS "Admins update non-financial enrollment fields" ON public.course_enrollments;
CREATE POLICY "Admins update non-financial enrollment fields"
  ON public.course_enrollments
  FOR UPDATE
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  );

-- A. fee_payment_requests: Direct client INSERT/UPDATE/DELETE revoked; SELECT only
DROP POLICY IF EXISTS "Admins view all fee requests" ON public.fee_payment_requests;
CREATE POLICY "Admins view all fee requests"
  ON public.fee_payment_requests
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  );

DROP POLICY IF EXISTS "Students view their own fee requests" ON public.fee_payment_requests;
CREATE POLICY "Students view their own fee requests"
  ON public.fee_payment_requests
  FOR SELECT
  TO authenticated
  USING (
    student_id IN (
      SELECT id FROM public.students
      WHERE profile_id = auth.uid()
    )
  );

-- B. fee_payment_reservations: Direct client INSERT/UPDATE/DELETE revoked; SELECT only
DROP POLICY IF EXISTS "Admins view all checkout reservations" ON public.fee_payment_reservations;
CREATE POLICY "Admins view all checkout reservations"
  ON public.fee_payment_reservations
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  );

DROP POLICY IF EXISTS "Students view their own checkout reservations" ON public.fee_payment_reservations;
CREATE POLICY "Students view their own checkout reservations"
  ON public.fee_payment_reservations
  FOR SELECT
  TO authenticated
  USING (
    student_id IN (
      SELECT id FROM public.students
      WHERE profile_id = auth.uid()
    )
  );

-- C. fee_refund_operations: Direct client INSERT/UPDATE/DELETE revoked; SELECT only
DROP POLICY IF EXISTS "Admins view all refund operations" ON public.fee_refund_operations;
CREATE POLICY "Admins view all refund operations"
  ON public.fee_refund_operations
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  );

DROP POLICY IF EXISTS "Students view their own refund operations" ON public.fee_refund_operations;
CREATE POLICY "Students view their own refund operations"
  ON public.fee_refund_operations
  FOR SELECT
  TO authenticated
  USING (
    student_id IN (
      SELECT id FROM public.students
      WHERE profile_id = auth.uid()
    )
  );

-- D. payment_reconciliations: Super Admins SELECT only
DROP POLICY IF EXISTS "Super Admins view reconciliation history" ON public.payment_reconciliations;
CREATE POLICY "Super Admins view reconciliation history"
  ON public.payment_reconciliations
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role = 'super_admin'
    )
  );

-- E. Revocation of direct write table privileges
REVOKE ALL ON TABLE public.fee_payment_requests FROM anon, public, authenticated;
REVOKE ALL ON TABLE public.fee_payment_reservations FROM anon, public, authenticated;
REVOKE ALL ON TABLE public.fee_refund_operations FROM anon, public, authenticated;
REVOKE ALL ON TABLE public.payment_reconciliations FROM anon, public, authenticated;

-- Grant SELECT only to authenticated users (controlled by RLS policies above)
GRANT SELECT ON TABLE public.fee_payment_requests TO authenticated;
GRANT SELECT ON TABLE public.fee_payment_reservations TO authenticated;
GRANT SELECT ON TABLE public.fee_refund_operations TO authenticated;
GRANT SELECT ON TABLE public.payment_reconciliations TO authenticated;

-- Service role retains full access for backend processing (Edge Functions)
GRANT ALL ON TABLE public.fee_payment_requests TO service_role;
GRANT ALL ON TABLE public.fee_payment_reservations TO service_role;
GRANT ALL ON TABLE public.fee_refund_operations TO service_role;
GRANT ALL ON TABLE public.payment_reconciliations TO service_role;

-- Function Execution Privileges with exact signatures
REVOKE ALL ON FUNCTION public.create_fee_payment_request(UUID, NUMERIC, TIMESTAMPTZ, TEXT, NUMERIC, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_fee_payment_request(UUID, NUMERIC, TIMESTAMPTZ, TEXT, NUMERIC, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.cancel_fee_payment_request(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_fee_payment_request(UUID, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.record_offline_course_fee_payment(UUID, NUMERIC, TEXT, TEXT, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_offline_course_fee_payment(UUID, NUMERIC, TEXT, TEXT, UUID, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.create_course_fee_checkout_reservation(UUID, NUMERIC) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_course_fee_checkout_reservation(UUID, NUMERIC) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.reconcile_unmatched_gateway_payment(UUID, UUID, UUID, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_unmatched_gateway_payment(UUID, UUID, UUID, TEXT, TEXT, TEXT, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.reconcile_enrollment_agreed_fee(UUID, NUMERIC, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_enrollment_agreed_fee(UUID, NUMERIC, TEXT, TEXT, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.check_student_deletion_eligibility(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_student_deletion_eligibility(UUID) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.safe_delete_student(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.safe_delete_student(UUID) TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 17. Diagnostic Views (Admin-Secured)
-- ----------------------------------------------------------------------------

-- A. Unreconciled Historical Enrollments
CREATE OR REPLACE VIEW public.vw_unreconciled_enrollments
WITH (security_invoker = true) AS
SELECT 
  ce.id AS enrollment_id,
  s.student_id AS student_code,
  s.full_name AS student_name,
  c.title AS course_title,
  c.fee AS current_catalog_fee_not_historical_agreed_fee,
  c.is_tuition_free AS course_is_tuition_free,
  ce.enrolled_at,
  COALESCE(SUM(p.amount) FILTER (WHERE p.status = 'verified'), 0.00) AS total_paid_to_date,
  CASE 
    WHEN c.fee = 0.00 AND c.is_tuition_free = FALSE THEN 'CAT_3_ZERO_FEE_UNCONFIRMED'
    WHEN ce.enrolled_at < c.updated_at THEN 'CAT_2_FEE_MODIFIED_AFTER_ENROLLMENT'
    ELSE 'CAT_4_UNVERIFIED_FEE'
  END AS reconciliation_category
FROM public.course_enrollments ce
JOIN public.students s ON s.id = ce.student_id
JOIN public.courses c ON c.id = ce.course_id
LEFT JOIN public.payments p ON p.enrollment_id = ce.id
WHERE ce.agreed_fee IS NULL
  AND (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  )
GROUP BY ce.id, s.student_id, s.full_name, c.title, c.fee, c.is_tuition_free, ce.enrolled_at, c.updated_at;

-- B. Unmatched Online Gateway Captures
CREATE OR REPLACE VIEW public.vw_unmatched_gateway_captures
WITH (security_invoker = true) AS
SELECT 
  p.id AS payment_id,
  p.transaction_ref AS razorpay_payment_id,
  p.amount,
  p.currency,
  p.created_at AS captured_at,
  p.raw_provider_payload->>'order_id' AS razorpay_order_id,
  p.raw_provider_payload->'notes' AS gateway_notes,
  p.raw_provider_payload->>'email' AS captured_email,
  p.raw_provider_payload->>'contact' AS captured_phone
FROM public.payments p
WHERE p.student_id IS NULL
  AND p.status = 'verified'
  AND (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  );

-- C. Pending Refund Exceptions
CREATE OR REPLACE VIEW public.vw_pending_refund_exceptions
WITH (security_invoker = true) AS
SELECT 
  ro.id AS refund_operation_id,
  ro.payment_id,
  p.transaction_ref AS razorpay_payment_id,
  ro.enrollment_id,
  s.student_id AS student_code,
  s.full_name AS student_name,
  ro.refund_type,
  ro.refund_amount,
  ro.status,
  ro.gateway_error_code,
  ro.gateway_error_description,
  ro.created_at
FROM public.fee_refund_operations ro
JOIN public.payments p ON p.id = ro.payment_id
LEFT JOIN public.students s ON s.id = ro.student_id
WHERE ro.status IN ('manual_action_required', 'failed_action_required', 'pending')
  AND (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role IN ('super_admin', 'admin')
    )
  );

REVOKE ALL ON public.vw_unreconciled_enrollments FROM anon, public;
REVOKE ALL ON public.vw_unmatched_gateway_captures FROM anon, public;
REVOKE ALL ON public.vw_pending_refund_exceptions FROM anon, public;

GRANT SELECT ON public.vw_unreconciled_enrollments TO authenticated;
GRANT SELECT ON public.vw_unmatched_gateway_captures TO authenticated;
GRANT SELECT ON public.vw_pending_refund_exceptions TO authenticated;

-- ----------------------------------------------------------------------------
-- 18. Safe Historical Data Backfill (Evidence-Backed Category 1 Only)
-- ----------------------------------------------------------------------------

UPDATE public.course_enrollments ce
SET 
  agreed_fee = 0.00,
  fee_category = 'universal_free',
  fee_snapshot_at = ce.enrolled_at
FROM public.courses c
WHERE ce.course_id = c.id
  AND ce.agreed_fee IS NULL
  AND c.is_tuition_free = TRUE;

-- Migration: 20261125000001_create_invoicing_system.sql
-- Description: Phase 1A.2 — Secure Invoice Database Foundation with Hardened Immutability,
--              Allocation Bounds, Refund Accounting, and Atomic Concurrency Controls.
--
-- Security & Financial Integrity Enhancements:
-- 1. Custom Types & Enums: invoice_status and invoice_item_type.
-- 2. Sequential Reference Generator: Format INV-YYYYMM-XXXXX with sequence caching.
-- 3. Core Invoices Table: Strict mathematical equality and cancellation audit constraints.
-- 4. Line Items Table: Strict line total validation and price snapshot immutability.
-- 5. Payment Allocation Junction: Many-to-many partial settlement ledger.
-- 6. Payment Concurrency Reservations: Strict isolation, zero direct student mutation.
-- 7. High-Performance Indexing: Supporting optimal foreign key joins and audit queries.
-- 8. Refund-Aware Payment Calculation: get_payment_net_eligible_amount() integrating webhook payloads.
-- 9. Issued Invoice Immutability Triggers: Complete database-level write protection.
-- 10. Line Items Immutability & Draft Subtotal Sync Triggers: Automated draft calculations.
-- 11. Allocation Integrity Trigger: Prevents over-allocation, phantom money, and invalid states.
-- 12. Atomic RPCs: create_invoice_payment_reservation(), release_invoice_payment_reservation(),
--     get_invoice_available_balance(), and recalculate_invoice_status().
-- 13. Synchronized State Triggers: Automatic status re-evaluation on payment/allocation updates.
-- 14. Multi-Tenant Row Level Security: Strict tenant isolation and restricted role grants.

-- ============================================================================
-- 1. Custom Types & Enums
-- ============================================================================

DO $$ BEGIN
  CREATE TYPE invoice_status AS ENUM (
    'draft',
    'issued',
    'partially_paid',
    'paid',
    'overdue',
    'cancelled'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE invoice_item_type AS ENUM (
    'tuition',
    'registration',
    'exam',
    'material',
    'custom'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

-- ============================================================================
-- 2. Invoice Number Sequence & Generation Function
-- ============================================================================

CREATE SEQUENCE IF NOT EXISTS public.invoice_number_seq
  START WITH 1001
  INCREMENT BY 1
  MINVALUE 1
  NO MAXVALUE
  CACHE 1;

CREATE OR REPLACE FUNCTION public.generate_invoice_number()
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_year_month TEXT;
  v_seq_val BIGINT;
  v_invoice_num TEXT;
BEGIN
  v_year_month := TO_CHAR(NOW(), 'YYYYMM');
  v_seq_val := nextval('public.invoice_number_seq');
  v_invoice_num := 'INV-' || v_year_month || '-' || LPAD(v_seq_val::TEXT, 5, '0');
  RETURN v_invoice_num;
END;
$$;

COMMENT ON FUNCTION public.generate_invoice_number() IS
  'Generates standardized sequential invoice reference numbers formatted as INV-YYYYMM-XXXXX.';

REVOKE ALL ON FUNCTION public.generate_invoice_number() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.generate_invoice_number() TO authenticated, service_role;
GRANT USAGE, SELECT ON SEQUENCE public.invoice_number_seq TO authenticated, service_role;

-- ============================================================================
-- 3. Core Invoices Table
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.invoices (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_number TEXT NOT NULL UNIQUE DEFAULT public.generate_invoice_number(),
  student_id UUID NOT NULL REFERENCES public.students(id) ON DELETE RESTRICT,
  issue_date DATE NOT NULL DEFAULT CURRENT_DATE,
  due_date DATE NOT NULL DEFAULT (CURRENT_DATE + INTERVAL '15 days'),
  subtotal NUMERIC(10,2) NOT NULL DEFAULT 0.00 CHECK (subtotal >= 0),
  discount_amount NUMERIC(10,2) NOT NULL DEFAULT 0.00 CHECK (discount_amount >= 0),
  tax_amount NUMERIC(10,2) NOT NULL DEFAULT 0.00 CHECK (tax_amount >= 0),
  total_amount NUMERIC(10,2) NOT NULL DEFAULT 0.00 CHECK (total_amount >= 0),
  currency TEXT NOT NULL DEFAULT 'INR',
  status invoice_status NOT NULL DEFAULT 'draft',
  notes TEXT,
  terms_and_conditions TEXT,
  created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  issued_at TIMESTAMPTZ,
  cancelled_at TIMESTAMPTZ,
  cancellation_reason TEXT,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  -- Mathematical Integrity and Cancellation Audit Constraints
  CONSTRAINT chk_invoices_due_date CHECK (due_date >= issue_date),
  CONSTRAINT chk_invoices_discount CHECK (discount_amount <= subtotal),
  CONSTRAINT chk_invoices_total_math CHECK (total_amount = round(subtotal - discount_amount + tax_amount, 2)),
  CONSTRAINT chk_invoices_cancellation CHECK (
    status != 'cancelled' OR (cancelled_at IS NOT NULL AND cancellation_reason IS NOT NULL AND length(trim(cancellation_reason)) > 0)
  )
);

COMMENT ON TABLE public.invoices IS
  'Stores student billing invoices with strict mathematical equality, immutability, and cancellation audit constraints.';

DROP TRIGGER IF EXISTS trg_invoices_updated_at ON public.invoices;
CREATE TRIGGER trg_invoices_updated_at
  BEFORE UPDATE ON public.invoices
  FOR EACH ROW
  EXECUTE FUNCTION update_updated_at_column();

-- ============================================================================
-- 4. Line Items Table (Price Snapshot Immutability)
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.invoice_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id UUID NOT NULL REFERENCES public.invoices(id) ON DELETE CASCADE,
  course_id UUID REFERENCES public.courses(id) ON DELETE SET NULL,
  item_type invoice_item_type NOT NULL DEFAULT 'tuition',
  description TEXT NOT NULL,
  quantity INTEGER NOT NULL DEFAULT 1 CHECK (quantity > 0),
  unit_price NUMERIC(10,2) NOT NULL DEFAULT 0.00 CHECK (unit_price >= 0),
  line_total NUMERIC(10,2) NOT NULL DEFAULT 0.00 CHECK (line_total >= 0),
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT chk_invoice_items_line_total CHECK (line_total = round(quantity * unit_price, 2))
);

COMMENT ON TABLE public.invoice_items IS
  'Stores itemized line items and course charges, preserving an immutable price and description snapshot.';

-- ============================================================================
-- 5. Payment Allocation Junction (Many-to-Many Partial Settlements)
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.invoice_payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id UUID NOT NULL REFERENCES public.invoices(id) ON DELETE RESTRICT,
  payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
  allocated_amount NUMERIC(10,2) NOT NULL CHECK (allocated_amount > 0),
  allocated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  allocated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT unq_invoice_payments_invoice_payment UNIQUE (invoice_id, payment_id)
);

COMMENT ON TABLE public.invoice_payments IS
  'Allocates verified payment transactions to specific invoices supporting partial and multiple payments.';

-- ============================================================================
-- 6. Payment Concurrency Reservations (Overpayment Guard)
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.invoice_payment_reservations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id UUID NOT NULL REFERENCES public.invoices(id) ON DELETE CASCADE,
  student_id UUID NOT NULL REFERENCES public.students(id) ON DELETE RESTRICT,
  razorpay_order_id TEXT UNIQUE,
  reserved_amount NUMERIC(10,2) NOT NULL CHECK (reserved_amount > 0),
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'consumed', 'expired', 'cancelled')),
  expires_at TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '15 minutes'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE public.invoice_payment_reservations IS
  'Tracks pending checkout orders and reserves uncommitted balances to prevent race conditions and overpayment.';

DROP TRIGGER IF EXISTS trg_invoice_payment_reservations_updated_at ON public.invoice_payment_reservations;
CREATE TRIGGER trg_invoice_payment_reservations_updated_at
  BEFORE UPDATE ON public.invoice_payment_reservations
  FOR EACH ROW
  EXECUTE FUNCTION update_updated_at_column();

-- ============================================================================
-- 7. High-Performance Indexing
-- ============================================================================

CREATE INDEX IF NOT EXISTS idx_invoices_student_id ON public.invoices(student_id);
CREATE INDEX IF NOT EXISTS idx_invoices_status ON public.invoices(status);
CREATE INDEX IF NOT EXISTS idx_invoices_due_date ON public.invoices(due_date);
CREATE INDEX IF NOT EXISTS idx_invoices_issue_date ON public.invoices(issue_date);
CREATE INDEX IF NOT EXISTS idx_invoices_number ON public.invoices(invoice_number);
CREATE INDEX IF NOT EXISTS idx_invoices_created_by ON public.invoices(created_by);

CREATE INDEX IF NOT EXISTS idx_invoice_items_invoice_id ON public.invoice_items(invoice_id);
CREATE INDEX IF NOT EXISTS idx_invoice_items_course_id ON public.invoice_items(course_id);

CREATE INDEX IF NOT EXISTS idx_invoice_payments_invoice_id ON public.invoice_payments(invoice_id);
CREATE INDEX IF NOT EXISTS idx_invoice_payments_payment_id ON public.invoice_payments(payment_id);
CREATE INDEX IF NOT EXISTS idx_invoice_payments_allocated_at ON public.invoice_payments(allocated_at);

CREATE INDEX IF NOT EXISTS idx_invoice_reservations_invoice_active
  ON public.invoice_payment_reservations(invoice_id, status, expires_at);
CREATE INDEX IF NOT EXISTS idx_invoice_reservations_student_id ON public.invoice_payment_reservations(student_id);
CREATE INDEX IF NOT EXISTS idx_invoice_reservations_order_id ON public.invoice_payment_reservations(razorpay_order_id);

-- ============================================================================
-- 8. Refund-Aware Payment Calculation Function
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_payment_net_eligible_amount(p_payment_id UUID)
RETURNS NUMERIC(10,2)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment RECORD;
  v_refunded NUMERIC(10,2) := 0.00;
  v_refund_text TEXT;
BEGIN
  SELECT * INTO v_payment
  FROM public.payments
  WHERE id = p_payment_id;

  IF NOT FOUND OR v_payment.status != 'verified' OR v_payment.status = 'refunded' THEN
    RETURN 0.00;
  END IF;

  -- Inspect refund status and provider webhook payload
  IF v_payment.refund_status = 'completed' THEN
    v_refund_text := v_payment.raw_provider_payload->>'total_refunded_amount';
    IF v_refund_text IS NOT NULL AND v_refund_text ~ '^[0-9]+(\.[0-9]+)?$' THEN
      v_refunded := v_refund_text::NUMERIC(10,2);
    ELSE
      -- Fallback if refund is completed but exact amount not extracted
      v_refunded := v_payment.amount;
    END IF;
  END IF;

  RETURN GREATEST(0.00, round(v_payment.amount - v_refunded, 2));
END;
$$;

COMMENT ON FUNCTION public.get_payment_net_eligible_amount(UUID) IS
  'Computes the net remaining eligible settlement value of a payment after full or partial refunds.';

-- ============================================================================
-- 9. Issued Invoice Immutability Triggers (Database-Level Protection)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.trg_fn_enforce_invoice_immutability()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  -- A. Prevent hard deletion of non-draft invoices
  IF TG_OP = 'DELETE' THEN
    IF OLD.status != 'draft' THEN
      RAISE EXCEPTION 'Cannot delete invoice "%" with status "%". Invoices that have been issued, paid, or cancelled are immutable financial records.',
        OLD.invoice_number, OLD.status;
    END IF;
    RETURN OLD;
  END IF;

  -- B. Prevent mutation of immutable fields on UPDATE
  IF TG_OP = 'UPDATE' THEN
    -- Invoice reference number is strictly immutable once assigned
    IF NEW.invoice_number IS DISTINCT FROM OLD.invoice_number THEN
      RAISE EXCEPTION 'Invoice reference number (%) is immutable and cannot be altered.', OLD.invoice_number;
    END IF;

    -- Student assignment cannot be changed
    IF NEW.student_id IS DISTINCT FROM OLD.student_id THEN
      RAISE EXCEPTION 'Student assignment on invoice "%" cannot be modified.', OLD.invoice_number;
    END IF;

    -- Prevent modification of financial figures once issued
    IF OLD.status IN ('issued', 'partially_paid', 'paid', 'overdue', 'cancelled') THEN
      IF NEW.subtotal IS DISTINCT FROM OLD.subtotal
         OR NEW.discount_amount IS DISTINCT FROM OLD.discount_amount
         OR NEW.tax_amount IS DISTINCT FROM OLD.tax_amount
         OR NEW.total_amount IS DISTINCT FROM OLD.total_amount
         OR NEW.currency IS DISTINCT FROM OLD.currency
         OR NEW.issue_date IS DISTINCT FROM OLD.issue_date THEN
        RAISE EXCEPTION 'Cannot modify financial amounts, currency, or issue date on invoice "%" in status "%". Issued invoices are immutable.',
          OLD.invoice_number, OLD.status;
      END IF;
    END IF;

    -- Status Transition Rules:
    -- Cannot reopen or modify a cancelled invoice
    IF OLD.status = 'cancelled' AND NEW.status != 'cancelled' THEN
      RAISE EXCEPTION 'Invoice "%" has been cancelled and cannot be reopened.', OLD.invoice_number;
    END IF;

    -- Cannot cancel a fully paid invoice directly (must refund or credit)
    IF NEW.status = 'cancelled' AND OLD.status != 'cancelled' THEN
      IF OLD.status = 'paid' THEN
        RAISE EXCEPTION 'Invoice "%" is fully paid and cannot be cancelled. Issue a refund or credit adjustment instead.', OLD.invoice_number;
      END IF;

      -- Block cancellation if active verified payment allocations exist
      IF EXISTS (
        SELECT 1 FROM public.invoice_payments ip
        JOIN public.payments p ON p.id = ip.payment_id
        WHERE ip.invoice_id = OLD.id
          AND p.status = 'verified'
      ) THEN
        RAISE EXCEPTION 'Cannot cancel invoice "%" while verified payment allocations exist. Reverse allocations or refund payments prior to cancellation.',
          OLD.invoice_number;
      END IF;

      -- Enforce audit logging
      IF NEW.cancellation_reason IS NULL OR length(trim(NEW.cancellation_reason)) = 0 THEN
        RAISE EXCEPTION 'Cancellation reason is mandatory when cancelling invoice "%".', OLD.invoice_number;
      END IF;

      IF NEW.cancelled_at IS NULL THEN
        NEW.cancelled_at := NOW();
      END IF;
    END IF;

    -- Auto-record issued_at when transition from draft occurs
    IF NEW.status IN ('issued', 'partially_paid', 'paid', 'overdue') AND OLD.status = 'draft' THEN
      IF NEW.issued_at IS NULL THEN
        NEW.issued_at := NOW();
      END IF;
    END IF;

    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_invoice_immutability ON public.invoices;
CREATE TRIGGER trg_enforce_invoice_immutability
  BEFORE UPDATE OR DELETE ON public.invoices
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_enforce_invoice_immutability();

-- ============================================================================
-- 10. Line Items Immutability & Draft Subtotal Synchronization Triggers
-- ============================================================================

-- A. Prevent modifying line items on non-draft invoices
CREATE OR REPLACE FUNCTION public.trg_fn_enforce_invoice_items_immutability()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice_status invoice_status;
  v_invoice_number TEXT;
BEGIN
  SELECT status, invoice_number INTO v_invoice_status, v_invoice_number
  FROM public.invoices
  WHERE id = COALESCE(NEW.invoice_id, OLD.invoice_id);

  IF v_invoice_status IS NOT NULL AND v_invoice_status != 'draft' THEN
    RAISE EXCEPTION 'Cannot modify line items on invoice "%". Line items are immutable because the invoice is in "%" status.',
      v_invoice_number, v_invoice_status;
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_invoice_items_immutability ON public.invoice_items;
CREATE TRIGGER trg_enforce_invoice_items_immutability
  BEFORE INSERT OR UPDATE OR DELETE ON public.invoice_items
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_enforce_invoice_items_immutability();

-- B. Automatically synchronize draft invoice subtotal from line items
CREATE OR REPLACE FUNCTION public.trg_fn_sync_draft_invoice_subtotal()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice_id UUID;
  v_invoice_status invoice_status;
  v_new_subtotal NUMERIC(10,2) := 0.00;
  v_discount NUMERIC(10,2) := 0.00;
  v_tax NUMERIC(10,2) := 0.00;
  v_new_total NUMERIC(10,2) := 0.00;
BEGIN
  v_invoice_id := COALESCE(NEW.invoice_id, OLD.invoice_id);

  SELECT status, discount_amount, tax_amount
  INTO v_invoice_status, v_discount, v_tax
  FROM public.invoices
  WHERE id = v_invoice_id;

  IF v_invoice_status = 'draft' THEN
    SELECT COALESCE(SUM(line_total), 0.00) INTO v_new_subtotal
    FROM public.invoice_items
    WHERE invoice_id = v_invoice_id;

    v_discount := LEAST(v_discount, v_new_subtotal);
    v_new_total := GREATEST(0.00, round(v_new_subtotal - v_discount + v_tax, 2));

    UPDATE public.invoices
    SET
      subtotal = v_new_subtotal,
      discount_amount = v_discount,
      total_amount = v_new_total,
      updated_at = NOW()
    WHERE id = v_invoice_id;
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_draft_invoice_subtotal ON public.invoice_items;
CREATE TRIGGER trg_sync_draft_invoice_subtotal
  AFTER INSERT OR UPDATE OR DELETE ON public.invoice_items
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_sync_draft_invoice_subtotal();

-- ============================================================================
-- 11. Payment Allocation Integrity Validation Trigger
-- ============================================================================

CREATE OR REPLACE FUNCTION public.trg_fn_validate_payment_allocation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice RECORD;
  v_payment RECORD;
  v_net_payment NUMERIC(10,2);
  v_other_payment_allocations NUMERIC(10,2) := 0.00;
  v_other_invoice_allocations NUMERIC(10,2) := 0.00;
BEGIN
  -- 1. Validate Target Invoice Status
  SELECT * INTO v_invoice
  FROM public.invoices
  WHERE id = NEW.invoice_id
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Target invoice does not exist.';
  END IF;

  IF v_invoice.status = 'draft' THEN
    RAISE EXCEPTION 'Cannot allocate payments to invoice "%" because it is in draft status. Invoices must be issued before receiving payments.',
      v_invoice.invoice_number;
  END IF;

  IF v_invoice.status = 'cancelled' THEN
    RAISE EXCEPTION 'Cannot allocate payments to invoice "%" because it has been cancelled.',
      v_invoice.invoice_number;
  END IF;

  -- 2. Validate Source Payment
  SELECT * INTO v_payment
  FROM public.payments
  WHERE id = NEW.payment_id
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Source payment record does not exist.';
  END IF;

  IF v_payment.status != 'verified' THEN
    RAISE EXCEPTION 'Payment "%" has status "%". Only verified payments can be allocated to invoices.',
      v_payment.transaction_ref, v_payment.status;
  END IF;

  IF v_payment.student_id != v_invoice.student_id THEN
    RAISE EXCEPTION 'Payment student mismatch: Payment belongs to student "%", but invoice "%" belongs to student "%".',
      v_payment.student_id, v_invoice.invoice_number, v_invoice.student_id;
  END IF;

  -- 3. Prevent Over-Allocation Across All Invoices from This Payment
  v_net_payment := public.get_payment_net_eligible_amount(NEW.payment_id);

  SELECT COALESCE(SUM(allocated_amount), 0.00) INTO v_other_payment_allocations
  FROM public.invoice_payments
  WHERE payment_id = NEW.payment_id
    AND id != COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000'::uuid);

  IF (v_other_payment_allocations + NEW.allocated_amount) > v_net_payment THEN
    RAISE EXCEPTION 'Allocation of % exceeds available eligible balance of % for payment "%" (Net: %, Allocated: %).',
      NEW.allocated_amount, (v_net_payment - v_other_payment_allocations), v_payment.transaction_ref, v_net_payment, v_other_payment_allocations;
  END IF;

  -- 4. Prevent Over-Allocation Beyond Invoice Total Amount
  SELECT COALESCE(SUM(ip.allocated_amount), 0.00) INTO v_other_invoice_allocations
  FROM public.invoice_payments ip
  JOIN public.payments p ON p.id = ip.payment_id
  WHERE ip.invoice_id = NEW.invoice_id
    AND ip.id != COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000'::uuid)
    AND p.status = 'verified';

  IF (v_other_invoice_allocations + NEW.allocated_amount) > v_invoice.total_amount THEN
    RAISE EXCEPTION 'Allocation of % exceeds remaining unpaid balance of % for invoice "%" (Total: %, Already Allocated: %).',
      NEW.allocated_amount, (v_invoice.total_amount - v_other_invoice_allocations), v_invoice.invoice_number, v_invoice.total_amount, v_other_invoice_allocations;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_payment_allocation ON public.invoice_payments;
CREATE TRIGGER trg_validate_payment_allocation
  BEFORE INSERT OR UPDATE ON public.invoice_payments
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_validate_payment_allocation();

-- ============================================================================
-- 12. Business Logic RPCs & Recalculation Procedures
-- ============================================================================

-- A. Clean up expired checkout reservations
CREATE OR REPLACE FUNCTION public.clean_expired_invoice_reservations()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_expired_count INTEGER := 0;
BEGIN
  UPDATE public.invoice_payment_reservations
  SET status = 'expired', updated_at = NOW()
  WHERE status = 'active'
    AND expires_at < NOW();

  GET DIAGNOSTICS v_expired_count = ROW_COUNT;
  RETURN v_expired_count;
END;
$$;

COMMENT ON FUNCTION public.clean_expired_invoice_reservations() IS
  'Marks past-due active payment reservations as expired to release reserved balances.';

-- B. Compute real-time available payable balance with refund accounting & authorization
CREATE OR REPLACE FUNCTION public.get_invoice_available_balance(p_invoice_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice RECORD;
  v_verified_paid NUMERIC(10,2) := 0.00;
  v_active_reserved NUMERIC(10,2) := 0.00;
  v_remaining_unpaid NUMERIC(10,2) := 0.00;
  v_available_payable NUMERIC(10,2) := 0.00;
  v_is_authorized BOOLEAN := FALSE;
BEGIN
  SELECT * INTO v_invoice
  FROM public.invoices
  WHERE id = p_invoice_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'exists', FALSE,
      'error_code', 'INVOICE_NOT_FOUND',
      'message', 'Invoice not found.'
    );
  END IF;

  -- Authorization Enforcement:
  -- Allowed callers: service_role, administrators, or the student who owns the non-draft invoice
  IF auth.uid() IS NULL THEN
    v_is_authorized := TRUE;
  ELSIF public.is_admin_or_super() THEN
    v_is_authorized := TRUE;
  ELSIF EXISTS (
    SELECT 1 FROM public.students s
    WHERE s.id = v_invoice.student_id
      AND s.profile_id = auth.uid()
  ) AND v_invoice.status != 'draft' THEN
    v_is_authorized := TRUE;
  END IF;

  IF NOT v_is_authorized THEN
    RAISE EXCEPTION 'Access denied. You do not have permission to view this invoice balance.';
  END IF;

  -- 1. Calculate verified allocated payments taking refunds into account
  SELECT COALESCE(SUM(
    LEAST(ip.allocated_amount, public.get_payment_net_eligible_amount(p.id))
  ), 0.00) INTO v_verified_paid
  FROM public.invoice_payments ip
  JOIN public.payments p ON p.id = ip.payment_id
  WHERE ip.invoice_id = p_invoice_id
    AND p.status = 'verified';

  -- 2. Calculate active unexpired reservations
  SELECT COALESCE(SUM(r.reserved_amount), 0.00) INTO v_active_reserved
  FROM public.invoice_payment_reservations r
  WHERE r.invoice_id = p_invoice_id
    AND r.status = 'active'
    AND r.expires_at > NOW();

  -- 3. Compute balances
  v_remaining_unpaid := GREATEST(0.00, round(v_invoice.total_amount - v_verified_paid, 2));
  v_available_payable := GREATEST(0.00, round(v_remaining_unpaid - v_active_reserved, 2));

  RETURN jsonb_build_object(
    'exists', TRUE,
    'invoice_id', v_invoice.id,
    'invoice_number', v_invoice.invoice_number,
    'status', v_invoice.status,
    'currency', v_invoice.currency,
    'total_amount', v_invoice.total_amount,
    'verified_paid', v_verified_paid,
    'remaining_unpaid', v_remaining_unpaid,
    'active_reserved', v_active_reserved,
    'available_payable_amount', v_available_payable,
    'is_fully_paid', (v_verified_paid >= v_invoice.total_amount AND v_invoice.total_amount > 0),
    'is_payable', (v_invoice.status NOT IN ('draft', 'cancelled', 'paid') AND v_available_payable > 0)
  );
END;
$$;

COMMENT ON FUNCTION public.get_invoice_available_balance(UUID) IS
  'Computes real-time paid, reserved, and available payable balance for an invoice with strict caller authorization and refund accounting.';

-- C. Atomic Payment Reservation RPC (Concurrency Guard for Order Generation)
CREATE OR REPLACE FUNCTION public.create_invoice_payment_reservation(
  p_invoice_id UUID,
  p_amount NUMERIC(10,2),
  p_razorpay_order_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice RECORD;
  v_is_authorized BOOLEAN := FALSE;
  v_verified_paid NUMERIC(10,2) := 0.00;
  v_active_reserved NUMERIC(10,2) := 0.00;
  v_remaining_unpaid NUMERIC(10,2) := 0.00;
  v_available_payable NUMERIC(10,2) := 0.00;
  v_reservation_id UUID;
BEGIN
  -- 1. Lock invoice row FOR UPDATE to prevent race conditions during balance reservation
  SELECT * INTO v_invoice
  FROM public.invoices
  WHERE id = p_invoice_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice not found.';
  END IF;

  -- 2. Authorization check
  IF auth.uid() IS NULL THEN
    v_is_authorized := TRUE;
  ELSIF public.is_admin_or_super() THEN
    v_is_authorized := TRUE;
  ELSIF EXISTS (
    SELECT 1 FROM public.students s
    WHERE s.id = v_invoice.student_id
      AND s.profile_id = auth.uid()
  ) THEN
    v_is_authorized := TRUE;
  END IF;

  IF NOT v_is_authorized THEN
    RAISE EXCEPTION 'Access denied. You do not have permission to reserve balance on this invoice.';
  END IF;

  -- 3. Invoice status validation
  IF v_invoice.status = 'draft' THEN
    RAISE EXCEPTION 'Cannot reserve payment for invoice "%" because it is still in draft status.', v_invoice.invoice_number;
  END IF;

  IF v_invoice.status = 'cancelled' THEN
    RAISE EXCEPTION 'Cannot reserve payment for invoice "%" because it has been cancelled.', v_invoice.invoice_number;
  END IF;

  IF v_invoice.status = 'paid' THEN
    RAISE EXCEPTION 'Cannot reserve payment for invoice "%" because it has already been fully paid.', v_invoice.invoice_number;
  END IF;

  -- 4. Amount validation
  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Reservation amount must be strictly greater than zero.';
  END IF;

  -- 5. Release any expired active reservations for this invoice
  UPDATE public.invoice_payment_reservations
  SET status = 'expired', updated_at = NOW()
  WHERE invoice_id = p_invoice_id
    AND status = 'active'
    AND expires_at < NOW();

  -- 6. Calculate authoritative verified paid with refund deductions
  SELECT COALESCE(SUM(
    LEAST(ip.allocated_amount, public.get_payment_net_eligible_amount(p.id))
  ), 0.00) INTO v_verified_paid
  FROM public.invoice_payments ip
  JOIN public.payments p ON p.id = ip.payment_id
  WHERE ip.invoice_id = p_invoice_id
    AND p.status = 'verified';

  v_remaining_unpaid := GREATEST(0.00, round(v_invoice.total_amount - v_verified_paid, 2));

  -- 7. Calculate active unexpired reservations
  SELECT COALESCE(SUM(reserved_amount), 0.00) INTO v_active_reserved
  FROM public.invoice_payment_reservations
  WHERE invoice_id = p_invoice_id
    AND status = 'active'
    AND expires_at > NOW();

  v_available_payable := GREATEST(0.00, round(v_remaining_unpaid - v_active_reserved, 2));

  IF p_amount > v_available_payable THEN
    RAISE EXCEPTION 'Requested reservation amount (%) exceeds available payable balance (%) for invoice "%".',
      p_amount, v_available_payable, v_invoice.invoice_number;
  END IF;

  -- 8. Insert new active reservation with strictly controlled 15-minute TTL
  INSERT INTO public.invoice_payment_reservations (
    invoice_id,
    student_id,
    razorpay_order_id,
    reserved_amount,
    status,
    expires_at,
    created_at,
    updated_at
  )
  VALUES (
    p_invoice_id,
    v_invoice.student_id,
    p_razorpay_order_id,
    p_amount,
    'active',
    NOW() + INTERVAL '15 minutes',
    NOW(),
    NOW()
  )
  RETURNING id INTO v_reservation_id;

  RETURN jsonb_build_object(
    'success', TRUE,
    'reservation_id', v_reservation_id,
    'invoice_id', p_invoice_id,
    'invoice_number', v_invoice.invoice_number,
    'student_id', v_invoice.student_id,
    'reserved_amount', p_amount,
    'expires_at', NOW() + INTERVAL '15 minutes',
    'available_payable_amount', round(v_available_payable - p_amount, 2)
  );
END;
$$;

COMMENT ON FUNCTION public.create_invoice_payment_reservation(UUID, NUMERIC, TEXT) IS
  'Atomically verifies available payable balance under row lock and registers an active checkout reservation.';

-- D. Release reservation RPC (Checkout Cancellation / Abandonment)
CREATE OR REPLACE FUNCTION public.release_invoice_payment_reservation(p_reservation_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_res RECORD;
  v_is_authorized BOOLEAN := FALSE;
BEGIN
  SELECT * INTO v_res
  FROM public.invoice_payment_reservations
  WHERE id = p_reservation_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', FALSE, 'message', 'Reservation not found.');
  END IF;

  IF auth.uid() IS NULL THEN
    v_is_authorized := TRUE;
  ELSIF public.is_admin_or_super() THEN
    v_is_authorized := TRUE;
  ELSIF EXISTS (
    SELECT 1 FROM public.students s
    WHERE s.id = v_res.student_id
      AND s.profile_id = auth.uid()
  ) THEN
    v_is_authorized := TRUE;
  END IF;

  IF NOT v_is_authorized THEN
    RAISE EXCEPTION 'Access denied. You do not have permission to release this reservation.';
  END IF;

  UPDATE public.invoice_payment_reservations
  SET status = 'cancelled', updated_at = NOW()
  WHERE id = p_reservation_id
    AND status = 'active';

  RETURN jsonb_build_object(
    'success', TRUE,
    'reservation_id', p_reservation_id,
    'status', 'cancelled'
  );
END;
$$;

COMMENT ON FUNCTION public.release_invoice_payment_reservation(UUID) IS
  'Releases an active payment reservation upon abandoned or failed checkout.';

-- E. Recalculate Invoice Status RPC (With Refund Accounting & Role Restriction)
CREATE OR REPLACE FUNCTION public.recalculate_invoice_status(p_invoice_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice RECORD;
  v_verified_paid NUMERIC(10,2) := 0.00;
  v_remaining NUMERIC(10,2) := 0.00;
  v_new_status invoice_status;
BEGIN
  -- Restrict direct execution to administrators and internal triggers
  IF auth.uid() IS NOT NULL AND NOT public.is_admin_or_super() THEN
    RAISE EXCEPTION 'Access denied. Only administrators and internal triggers may recalculate invoice status.';
  END IF;

  -- 1. Lock invoice row FOR UPDATE
  SELECT * INTO v_invoice
  FROM public.invoices
  WHERE id = p_invoice_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error_code', 'INVOICE_NOT_FOUND',
      'message', 'Invoice record does not exist.'
    );
  END IF;

  -- 2. Preserve cancelled status
  IF v_invoice.status = 'cancelled' THEN
    RETURN jsonb_build_object(
      'success', TRUE,
      'invoice_id', p_invoice_id,
      'status', 'cancelled',
      'message', 'Invoice is cancelled; status was not modified.'
    );
  END IF;

  -- 3. Calculate verified allocated amount deducting refunds
  SELECT COALESCE(SUM(
    LEAST(ip.allocated_amount, public.get_payment_net_eligible_amount(p.id))
  ), 0.00) INTO v_verified_paid
  FROM public.invoice_payments ip
  JOIN public.payments p ON p.id = ip.payment_id
  WHERE ip.invoice_id = p_invoice_id
    AND p.status = 'verified';

  v_remaining := GREATEST(0.00, round(v_invoice.total_amount - v_verified_paid, 2));

  -- 4. Determine state transitions
  IF v_verified_paid >= v_invoice.total_amount AND v_invoice.total_amount > 0 THEN
    v_new_status := 'paid';
  ELSIF v_verified_paid > 0 THEN
    v_new_status := 'partially_paid';
  ELSE
    IF v_invoice.status = 'draft' THEN
      v_new_status := 'draft';
    ELSIF v_invoice.due_date < CURRENT_DATE THEN
      v_new_status := 'overdue';
    ELSE
      v_new_status := 'issued';
    END IF;
  END IF;

  -- 5. Update invoice status if changed
  IF v_new_status IS DISTINCT FROM v_invoice.status THEN
    UPDATE public.invoices
    SET
      status = v_new_status,
      updated_at = NOW()
    WHERE id = p_invoice_id;
  END IF;

  RETURN jsonb_build_object(
    'success', TRUE,
    'invoice_id', p_invoice_id,
    'previous_status', v_invoice.status,
    'new_status', v_new_status,
    'total_amount', v_invoice.total_amount,
    'verified_paid', v_verified_paid,
    'remaining_balance', v_remaining
  );
END;
$$;

COMMENT ON FUNCTION public.recalculate_invoice_status(UUID) IS
  'Atomically aggregates net eligible payment allocations, evaluates due date, and synchronizes invoice status.';

-- ============================================================================
-- 13. Automated State Synchronization Triggers
-- ============================================================================

-- A. Trigger on invoice_payments modification
CREATE OR REPLACE FUNCTION public.trg_fn_recalc_invoice_on_payment_allocation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM public.recalculate_invoice_status(OLD.invoice_id);
    RETURN OLD;
  ELSE
    PERFORM public.recalculate_invoice_status(NEW.invoice_id);
    RETURN NEW;
  END IF;
END;
$$;

DROP TRIGGER IF EXISTS trg_invoice_payments_recalc_status ON public.invoice_payments;
CREATE TRIGGER trg_invoice_payments_recalc_status
  AFTER INSERT OR UPDATE OR DELETE ON public.invoice_payments
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_recalc_invoice_on_payment_allocation();

-- B. Trigger on payments status, amount, or refund_status change
CREATE OR REPLACE FUNCTION public.trg_fn_recalc_invoice_on_payment_status_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rec RECORD;
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status
     OR NEW.amount IS DISTINCT FROM OLD.amount
     OR NEW.refund_status IS DISTINCT FROM OLD.refund_status
     OR NEW.raw_provider_payload IS DISTINCT FROM OLD.raw_provider_payload THEN
    FOR v_rec IN
      SELECT DISTINCT invoice_id
      FROM public.invoice_payments
      WHERE payment_id = NEW.id
    LOOP
      PERFORM public.recalculate_invoice_status(v_rec.invoice_id);
    END LOOP;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_payments_sync_invoice_status ON public.payments;
CREATE TRIGGER trg_payments_sync_invoice_status
  AFTER UPDATE OF status, amount, refund_status, raw_provider_payload ON public.payments
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_recalc_invoice_on_payment_status_change();

-- ============================================================================
-- 14. Row Level Security (RLS) & Hardened Privilege Model
-- ============================================================================

ALTER TABLE public.invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_payment_reservations ENABLE ROW LEVEL SECURITY;

-- A. Invoices Policies
DROP POLICY IF EXISTS "Admins manage all invoices" ON public.invoices;
CREATE POLICY "Admins manage all invoices"
  ON public.invoices
  FOR ALL
  TO authenticated
  USING (public.is_admin_or_super())
  WITH CHECK (public.is_admin_or_super());

DROP POLICY IF EXISTS "Students view own non-draft invoices" ON public.invoices;
CREATE POLICY "Students view own non-draft invoices"
  ON public.invoices
  FOR SELECT
  TO authenticated
  USING (
    student_id IN (
      SELECT s.id FROM public.students s WHERE s.profile_id = auth.uid()
    )
    AND status != 'draft'
  );

-- B. Invoice Items Policies
DROP POLICY IF EXISTS "Admins manage all invoice items" ON public.invoice_items;
CREATE POLICY "Admins manage all invoice items"
  ON public.invoice_items
  FOR ALL
  TO authenticated
  USING (public.is_admin_or_super())
  WITH CHECK (public.is_admin_or_super());

DROP POLICY IF EXISTS "Students view items of own non-draft invoices" ON public.invoice_items;
CREATE POLICY "Students view items of own non-draft invoices"
  ON public.invoice_items
  FOR SELECT
  TO authenticated
  USING (
    invoice_id IN (
      SELECT inv.id FROM public.invoices inv
      JOIN public.students s ON s.id = inv.student_id
      WHERE s.profile_id = auth.uid()
        AND inv.status != 'draft'
    )
  );

-- C. Invoice Payments Policies
DROP POLICY IF EXISTS "Admins manage all invoice payments" ON public.invoice_payments;
CREATE POLICY "Admins manage all invoice payments"
  ON public.invoice_payments
  FOR ALL
  TO authenticated
  USING (public.is_admin_or_super())
  WITH CHECK (public.is_admin_or_super());

DROP POLICY IF EXISTS "Students view invoice payments for their invoices" ON public.invoice_payments;
CREATE POLICY "Students view invoice payments for their invoices"
  ON public.invoice_payments
  FOR SELECT
  TO authenticated
  USING (
    invoice_id IN (
      SELECT inv.id FROM public.invoices inv
      JOIN public.students s ON s.id = inv.student_id
      WHERE s.profile_id = auth.uid()
        AND inv.status != 'draft'
    )
  );

-- D. Invoice Payment Reservations Policies (Zero Direct Client Mutations)
DROP POLICY IF EXISTS "Admins manage all invoice reservations" ON public.invoice_payment_reservations;
CREATE POLICY "Admins manage all invoice reservations"
  ON public.invoice_payment_reservations
  FOR ALL
  TO authenticated
  USING (public.is_admin_or_super())
  WITH CHECK (public.is_admin_or_super());

DROP POLICY IF EXISTS "Students view their own reservations" ON public.invoice_payment_reservations;
CREATE POLICY "Students view their own reservations"
  ON public.invoice_payment_reservations
  FOR SELECT
  TO authenticated
  USING (
    student_id IN (
      SELECT s.id FROM public.students s WHERE s.profile_id = auth.uid()
    )
  );

-- Note: No direct client INSERT, UPDATE, or DELETE policies exist for students.
-- All reservations must be created and released via the atomic RPCs or backend Edge Functions.

-- ============================================================================
-- 15. Table Privileges & Execution Grants
-- ============================================================================

REVOKE ALL ON TABLE public.invoices FROM anon, public;
REVOKE ALL ON TABLE public.invoice_items FROM anon, public;
REVOKE ALL ON TABLE public.invoice_payments FROM anon, public;
REVOKE ALL ON TABLE public.invoice_payment_reservations FROM anon, public;

-- Service role has full administrative access
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.invoices TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.invoice_items TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.invoice_payments TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.invoice_payment_reservations TO service_role;

-- Authenticated clients (Admins and Students, governed strictly by RLS and Immutability Triggers)
GRANT SELECT, INSERT, UPDATE ON TABLE public.invoices TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.invoice_items TO authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.invoice_payments TO authenticated;
GRANT SELECT ON TABLE public.invoice_payment_reservations TO authenticated;

-- Function execution grants
GRANT EXECUTE ON FUNCTION public.get_payment_net_eligible_amount(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.clean_expired_invoice_reservations() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_invoice_available_balance(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_invoice_payment_reservation(UUID, NUMERIC, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.release_invoice_payment_reservation(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.recalculate_invoice_status(UUID) TO authenticated, service_role;

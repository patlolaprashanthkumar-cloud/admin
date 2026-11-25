# IIECM — Supabase Edge Functions & Course-Fee Payment Architecture

This directory contains the production server-side Deno Edge Functions powering secure administrative workflows and the course-fee payment infrastructure for IIECM Admin and IIECM Student.

---

## 1. Edge Functions Summary

| Function | Endpoint | Description | Auth Requirement |
|---|---|---|---|
| `create-razorpay-order` | `/functions/v1/create-razorpay-order` | Acquires atomic checkout reservation (15-min TTL) via PostgreSQL RPC, creates Razorpay Order, and binds order to reservation | Authenticated (Student or Admin) |
| `verify-razorpay-payment` | `/functions/v1/verify-razorpay-payment` | Verifies HMAC-SHA256 signature, validates gateway capture, partitions payment (retained tuition vs excess), fulfills reservation, queues excess refund liability, records in authoritative ledger, and notifies student | Authenticated |
| `razorpay-webhook` | `/functions/v1/razorpay-webhook` | Server-to-server webhook endpoint verifying `x-razorpay-signature`. Handles `payment.captured` (including unmatched captures), `payment.failed`, `refund.processed`, and `refund.failed` | Razorpay Webhook Signature |
| `verify-payment` | `/functions/v1/verify-payment` | Legacy subscription payment verification function (validates HMAC and updates 1-year subscription) | Authenticated |
| `admin-create-user` | `/functions/v1/admin-create-user` | Securely provisions Auth users and associated student/instructor profiles | `super_admin` or `admin` |
| `admin-update-user-role` | `/functions/v1/admin-update-user-role` | Updates user privilege levels (`admin`, `instructor`, etc.) | `super_admin` only |
| `admin-delete-student` | `/functions/v1/admin-delete-student` | Executes financial guardrails before allowing student profile removal | `super_admin` only |

---

## 2. Course-Fee Payment Functions Detail

### A. `create-razorpay-order`

Acquires a concurrency-safe checkout reservation on `public.fee_payment_reservations` via the `create_course_fee_checkout_reservation` RPC, then calls Razorpay API `POST /v1/orders` with the generated unique receipt reference (`rcpt_<reservation_id>`).

#### Request Payload
```json
{
  "paymentRequestId": "b73523bf-b51c-4b68-80f4-52d3a3915bc6",
  "amount": 2500.00,
  "notes": "First installment payment"
}
```

#### Legacy Direct Request Payload
```json
{
  "studentId": "09819ee1-d238-4aa9-a9a3-5a02cfc6a858",
  "courseId": "50e417a8-1293-41bb-b850-89196b0ee1d6",
  "amount": 10000.00
}
```

#### Success Response
```json
{
  "success": true,
  "orderId": "order_EKf3Ow6eVSqAUt",
  "amount": 2500.00,
  "amountPaise": 250000,
  "currency": "INR",
  "receiptReference": "rcpt_6f9a0c2e99f048e78a6320a16b3f9dc4",
  "reservationId": "6f9a0c2e-99f0-48e7-8a63-20a16b3f9dc4",
  "paymentRequestId": "b73523bf-b51c-4b68-80f4-52d3a3915bc6",
  "keyId": "rzp_test_YourKeyId",
  "studentName": "John Doe",
  "studentCode": "STU001",
  "expiresAt": "2026-11-26T16:15:00.000Z"
}
```

---

### B. `verify-razorpay-payment`

Used by both `iiecm_student` and `iiecm_admin` when Razorpay checkout completes.

#### Workflow & Guarantees
1. **Cryptographic Verification**: Computes HMAC-SHA256 over `order_id|payment_id` against `RAZORPAY_KEY_SECRET` using constant-time string comparison.
2. **Gateway Verification & Auto-Capture**: Queries Razorpay API `GET /v1/payments/{paymentId}` to verify amount and status. Auto-captures if status is `authorized`.
3. **Global Idempotency**: Inspects `public.payments` for existing `transaction_ref = paymentId`. If found, returns existing verified payment record with HTTP 200.
4. **Authoritative Monetary Allocation**:
   - Computes real-time outstanding tuition balance: $B_{\text{outstanding}} = \max(0, \text{agreed\_fee} - (\text{retained} - \text{refunds}))$.
   - Retains tuition: $\text{retained} = \min(\text{captured}, B_{\text{outstanding}})$.
   - Excess liability: $\text{excess} = \text{captured} - \text{retained}$.
5. **Ledger Insert**: Inserts transaction into `public.payments` with exact paise matching PostgreSQL check constraints (`(retained_tuition_amount * 100)::BIGINT = retained_tuition_paise`).
6. **Reservation Fulfillment**: Updates `fee_payment_reservations.status = 'fulfilled'`.
7. **Excess Refund Queue**: If late capture overpayment occurs ($\text{excess} > 0$), atomically queues `fee_refund_operations` with `refund_type = 'excess_refund'`, `idempotency_key = 'ref_' + UUID`, and `requires_institutional_resolution = true`.
8. **Student Notification**: Emits in-app notification to `public.notifications`.

#### Request Payload
```json
{
  "razorpayOrderId": "order_EKf3Ow6eVSqAUt",
  "razorpayPaymentId": "pay_290770",
  "razorpaySignature": "9ef4dffbfd84f1318f6739a3ce19f9d85851857ae648f114332d840193e13ff1",
  "paymentRequestId": "b73523bf-b51c-4b68-80f4-52d3a3915bc6"
}
```

#### Success Response
```json
{
  "success": true,
  "payment": { ... },
  "paymentId": "79b3c411-a3f2-494b-97e0-2f3b7ac63925",
  "transactionRef": "pay_290770",
  "receiptNumber": "rcpt_6f9a0c2e99f048e78a6320a16b3f9dc4",
  "amount": 2500.00,
  "retainedTuition": 2500.00,
  "excessRefundQueued": 0.00,
  "refundOperationId": null,
  "status": "verified"
}
```

---

### C. `razorpay-webhook`

Receives and processes asynchronous Razorpay server webhooks.

#### Supported Events
- `payment.captured`:
  - Matches active reservation for order: allocates retained vs excess, fulfills reservation, queues excess refund if overpayment, emits student notification.
  - If no reservation exists (unmatched gateway capture): strictly satisfies `chk_payments_strict_allocation_rules` Case 2 (`student_id = null`, `student_name = null`, `retained = 0`, `excess = amount`, `raw_provider_payload->>'id' = transaction_ref`).
- `refund.processed`:
  - Marks `fee_refund_operations.status = 'completed'`.
  - If excess refund, decrements `excess_unrefunded_amount` on the payment record.
  - Emits completion notification to student.
- `refund.failed`:
  - Transitions `fee_refund_operations` to `status = 'failed_action_required'`, stores error code and description, and flags `requires_institutional_resolution = true`.
- `payment.failed`:
  - Logs gateway decline information.

---

## 3. Required Environment Secrets

Set these secrets in your Supabase project before deploying functions:

```bash
# Supabase CLI commands:
supabase secrets set RAZORPAY_KEY_ID="rzp_live_xxxxxxxxxxxx"
supabase secrets set RAZORPAY_KEY_SECRET="your_razorpay_key_secret"
supabase secrets set RAZORPAY_WEBHOOK_SECRET="your_razorpay_webhook_secret"
```

---

## 4. Razorpay Dashboard Webhook Configuration

In the [Razorpay Dashboard](https://dashboard.razorpay.com/) under **Settings -> Webhooks**:

1. **Webhook URL**: `https://<YOUR-PROJECT-REF>.supabase.co/functions/v1/razorpay-webhook`
2. **Secret**: Enter the exact string configured in `RAZORPAY_WEBHOOK_SECRET`.
3. **Alert Email**: Enter institutional admin alerts email.
4. **Active Events**:
   - `payment.captured`
   - `payment.failed`
   - `order.paid`
   - `refund.created`
   - `refund.processed`
   - `refund.failed`

---

## 5. Deployment Commands for Manual Execution

Deploy functions using the Supabase CLI:

```bash
# Deploy course fee payment functions
supabase functions deploy create-razorpay-order
supabase functions deploy verify-razorpay-payment
supabase functions deploy razorpay-webhook

# Deploy existing administrative & subscription functions
supabase functions deploy verify-payment
supabase functions deploy admin-create-user
supabase functions deploy admin-update-user-role
supabase functions deploy admin-delete-student
```

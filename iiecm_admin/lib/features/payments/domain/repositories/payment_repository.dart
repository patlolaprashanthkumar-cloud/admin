import '../models/fee_payment_request.dart';
import '../models/payment.dart';
import '../models/payment_filter.dart';
import '../models/payment_summary.dart';
import '../models/pending_refund_exception.dart';
import '../models/razorpay_models.dart';
import '../models/student_fee_profile.dart';
import '../models/unmatched_gateway_capture.dart';

abstract class PaymentRepository {
  /// Fetches payments filtered, searched, and sorted
  Future<List<Payment>> fetchPayments({PaymentFilter? filter});

  /// Fetches aggregated financial summary and telemetry
  Future<PaymentSummary> fetchPaymentSummary({PaymentFilter? filter});

  /// Fetches full fee ledger and enrolled course billing for a specific student
  Future<StudentFeeProfile?> fetchStudentFeeProfile(String studentId);

  /// Fetches fee profiles for all students to calculate institutional outstanding balances
  Future<List<StudentFeeProfile>> fetchAllStudentFeeProfiles();

  /// Checks if a transaction reference already exists in the system
  Future<bool> checkTransactionRefExists(String transactionRef);

  /// Records a new payment transaction with atomic integrity
  Future<Payment> recordPayment({
    required String studentId,
    required String studentName,
    String? studentCode,
    String? courseId,
    String? courseName,
    String? subscriptionPlan,
    required double amount,
    required String paymentMethod,
    required String status,
    required DateTime paymentDate,
    required String transactionRef,
    String? notes,
    String? verifiedBy,
    Map<String, dynamic>? rawProviderPayload,
  });

  /// Marks a pending payment as verified by an authorized administrator
  Future<Payment> verifyPayment(String paymentId, {required String verifiedBy});

  /// Rejects a pending payment with an institutional reason
  Future<Payment> rejectPayment(String paymentId, {required String reason});

  /// Processes a refund for an existing payment
  Future<Payment> processRefund(
    String paymentId, {
    required double amount,
    required String reason,
  });

  /// Fetches all active students and their enrolled courses for payment recording
  Future<List<Map<String, dynamic>>> fetchStudentsWithEnrollments();

  /// Creates an authoritative server-side Razorpay order via Supabase Edge Function
  Future<RazorpayOrderResponse> createRazorpayOrder(
    RazorpayOrderRequest request,
  );

  /// Cryptographically verifies Razorpay payment on server via Supabase Edge Function
  Future<RazorpayVerificationResult> verifyRazorpayPayment(
    RazorpayVerificationRequest request,
  );

  /// Fetches fee payment requests
  Future<List<FeePaymentRequest>> fetchFeePaymentRequests({
    String? studentId,
    String? enrollmentId,
  });

  /// Creates a fee payment request via backend RPC
  Future<Map<String, dynamic>> createFeePaymentRequest({
    required String enrollmentId,
    required double amountRequested,
    required DateTime dueDate,
    String amountMode = 'exact',
    double? minFlexibleAmount,
    String? notes,
  });

  /// Cancels an eligible fee payment request via backend RPC
  Future<Map<String, dynamic>> cancelFeePaymentRequest({
    required String requestId,
    required String cancellationReason,
  });

  /// Records an authorized offline course fee payment via backend RPC
  Future<Map<String, dynamic>> recordOfflineCourseFeePayment({
    required String enrollmentId,
    required double amount,
    required String paymentMethod,
    required String transactionRef,
    String? paymentRequestId,
    String? notes,
  });

  /// Fetches unmatched gateway captures from diagnostic view
  Future<List<UnmatchedGatewayCapture>> fetchUnmatchedGatewayCaptures();

  /// Fetches pending refund exceptions from diagnostic view
  Future<List<PendingRefundException>> fetchPendingRefundExceptions();

  /// Reconciles an unmatched gateway payment via backend RPC
  Future<Map<String, dynamic>> reconcileUnmatchedGatewayPayment({
    required String paymentId,
    required String studentId,
    String? enrollmentId,
    required String evidenceTier,
    required String evidenceReference,
    String? evidenceDocumentUrl,
    required String justification,
  });

  /// Corrects an enrollment agreed fee via Super Admin backend RPC
  Future<Map<String, dynamic>> reconcileEnrollmentAgreedFee({
    required String enrollmentId,
    required double newFee,
    required String newCategory,
    String? waiverReason,
    required String justification,
  });
}

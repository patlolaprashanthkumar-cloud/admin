import '../models/fee_payment_request.dart';
import '../models/student_payment.dart';

/// Contract defining payment access for the authenticated student
abstract class PaymentsRepository {
  /// Fetches all payment transactions belonging to the student record, sorted newest first
  Future<List<StudentPayment>> getStudentPayments(String studentRecordId);

  /// Fetches detailed transaction information for a specific payment ID
  Future<StudentPayment?> getPaymentDetails({
    required String paymentId,
    required String studentRecordId,
  });

  /// Fetches all fee payment requests issued to the student
  Future<List<FeePaymentRequest>> getStudentFeePaymentRequests(
    String studentRecordId,
  );

  /// Fetches a specific fee payment demand request by ID
  Future<FeePaymentRequest?> getFeePaymentRequest(String requestId);

  /// Creates a Razorpay checkout order for a fee payment request via backend Edge Function
  Future<Map<String, dynamic>> createCheckoutOrder({
    required String paymentRequestId,
    required double amount,
  });

  /// Verifies checkout payment with HMAC signature via backend Edge Function
  Future<Map<String, dynamic>> verifyCheckoutPayment({
    required String orderId,
    required String paymentId,
    required String signature,
    required String paymentRequestId,
  });

  /// Safely releases an uncompleted checkout reservation when Razorpay is dismissed or cancelled
  Future<Map<String, dynamic>> cancelCheckoutReservation({
    required String reservationId,
    String? orderId,
  });
}

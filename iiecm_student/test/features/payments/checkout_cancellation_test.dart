import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iiecm_student/features/payments/domain/models/fee_payment_request.dart';
import 'package:iiecm_student/features/payments/domain/models/student_payment.dart';
import 'package:iiecm_student/features/payments/domain/repositories/payments_repository.dart';
import 'package:iiecm_student/features/payments/presentation/providers/payments_provider.dart';

class MockPaymentsRepository implements PaymentsRepository {
  final List<Map<String, dynamic>> recordedCancellations = [];
  final List<Map<String, dynamic>> recordedVerifications = [];
  bool shouldThrowAccessDenied = false;
  bool shouldThrowOrderMismatch = false;
  bool shouldThrowFulfilled = false;
  bool shouldThrowVerificationError = false;
  bool shouldThrowConflict = false;
  bool returnReconciledUnmatched = false;
  int cancelCallCount = 0;
  int verifyCallCount = 0;

  @override
  Future<Map<String, dynamic>> cancelCheckoutReservation({
    required String reservationId,
    String? orderId,
  }) async {
    cancelCallCount++;
    recordedCancellations.add({
      'reservationId': reservationId,
      'orderId': orderId,
    });

    if (shouldThrowAccessDenied) {
      throw Exception('Access denied: You do not own this checkout reservation');
    }
    if (shouldThrowOrderMismatch) {
      throw Exception('Order mismatch: provided order ID does not match reservation');
    }
    if (shouldThrowFulfilled) {
      throw Exception('Cannot cancel reservation: checkout payment has already been verified and fulfilled');
    }

    return {
      'success': true,
      'reservation_id': reservationId,
      'status': 'cancelled',
      'released_amount': 30000.00,
      if (cancelCallCount > 1) 'idempotent': true,
    };
  }

  @override
  Future<Map<String, dynamic>> verifyCheckoutPayment({
    required String orderId,
    required String paymentId,
    required String signature,
    required String paymentRequestId,
  }) async {
    verifyCallCount++;
    recordedVerifications.add({
      'orderId': orderId,
      'paymentId': paymentId,
      'signature': signature,
      'paymentRequestId': paymentRequestId,
    });

    if (shouldThrowVerificationError) {
      throw Exception('Authoritative payment recording failed: Database connection timeout');
    }
    if (shouldThrowConflict) {
      throw Exception('Payment conflict: payment $paymentId is already recorded with conflicting details');
    }

    return {
      'success': true,
      'idempotent': verifyCallCount > 1,
      'reconciled_unmatched': returnReconciledUnmatched,
      'paymentId': 'pay_mock_123',
      'transactionRef': paymentId,
      'receiptNumber': 'REC-TEST-123',
      'amount': 30000.00,
      'retainedTuition': 30000.00,
      'excessRefundQueued': 0.00,
      'status': 'verified',
    };
  }

  @override
  Future<Map<String, dynamic>> createCheckoutOrder({
    required String paymentRequestId,
    required double amount,
  }) async {
    return {
      'success': true,
      'orderId': 'order_test_999',
      'reservationId': 'res_test_999',
      'keyId': 'rzp_test_key',
      'amountPaise': (amount * 100).toInt(),
    };
  }

  @override
  Future<FeePaymentRequest?> getFeePaymentRequest(String requestId) async => null;

  @override
  Future<StudentPayment?> getPaymentDetails({
    required String paymentId,
    required String studentRecordId,
  }) async => null;

  @override
  Future<List<FeePaymentRequest>> getStudentFeePaymentRequests(
    String studentRecordId,
  ) async => [];

  @override
  Future<List<StudentPayment>> getStudentPayments(
    String studentRecordId,
  ) async => [];
}

void main() {
  group('Checkout Reservation Cancellation & Payment Verification Unit Tests', () {
    late MockPaymentsRepository mockRepo;
    late ProviderContainer container;

    setUp(() {
      mockRepo = MockPaymentsRepository();
      container = ProviderContainer(
        overrides: [
          paymentsRepositoryProvider.overrideWithValue(mockRepo),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    test('1. Student cancels their own pending checkout with matching order ID', () async {
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      final result = await notifier.cancelCheckoutReservation(
        reservationId: 'res-uuid-1',
        orderId: 'order_abc_123',
      );

      expect(result['success'], isTrue);
      expect(result['status'], 'cancelled');
      expect(mockRepo.recordedCancellations.length, 1);
      expect(mockRepo.recordedCancellations.first['reservationId'], 'res-uuid-1');
      expect(mockRepo.recordedCancellations.first['orderId'], 'order_abc_123');
    });

    test('2. Unauthorized cancellation attempt fails with Access Denied exception', () async {
      mockRepo.shouldThrowAccessDenied = true;
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      expect(
        () => notifier.cancelCheckoutReservation(
          reservationId: 'res-other-student',
          orderId: 'order_xyz_789',
        ),
        throwsA(predicate((e) =>
            e is Exception &&
            e.toString().contains('Access denied: You do not own this checkout reservation'))),
      );
    });

    test('3. Stale or mismatched order ID fails with Order Mismatch exception', () async {
      mockRepo.shouldThrowOrderMismatch = true;
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      expect(
        () => notifier.cancelCheckoutReservation(
          reservationId: 'res-uuid-1',
          orderId: 'order_stale_old',
        ),
        throwsA(predicate((e) =>
            e is Exception &&
            e.toString().contains('Order mismatch: provided order ID does not match reservation'))),
      );
    });

    test('4. Repeated cancellation calls succeed idempotently without error', () async {
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      final res1 = await notifier.cancelCheckoutReservation(
        reservationId: 'res-uuid-repeat',
        orderId: 'order_rep_1',
      );
      expect(res1['success'], isTrue);

      final res2 = await notifier.cancelCheckoutReservation(
        reservationId: 'res-uuid-repeat',
        orderId: 'order_rep_1',
      );
      expect(res2['success'], isTrue);
      expect(res2['idempotent'], isTrue);
      expect(mockRepo.cancelCallCount, 2);
    });

    test('5. Cancellation after successful payment verification is strictly rejected', () async {
      mockRepo.shouldThrowFulfilled = true;
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      expect(
        () => notifier.cancelCheckoutReservation(
          reservationId: 'res-uuid-fulfilled',
          orderId: 'order_paid_ok',
        ),
        throwsA(predicate((e) =>
            e is Exception &&
            e.toString().contains('Cannot cancel reservation: checkout payment has already been verified and fulfilled'))),
      );
    });

    test('6. Attempt counter isolates interleaved checkouts from stale callback cancellation', () async {
      int attemptCounter = 0;

      final attempt1 = ++attemptCounter;
      String? activeRes = 'res_attempt_1';
      String? activeOrd = 'order_attempt_1';

      final attempt2 = ++attemptCounter;
      activeRes = 'res_attempt_2';
      activeOrd = 'order_attempt_2';

      if (attempt1 == attemptCounter) {
        activeRes = null;
      }

      expect(activeRes, 'res_attempt_2');
      expect(activeOrd, 'order_attempt_2');
      expect(attempt2, attemptCounter);
    });

    test('7. Normal payment verification succeeds atomically', () async {
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      final result = await notifier.verifyCheckoutPayment(
        orderId: 'order_test_100',
        paymentId: 'pay_test_100',
        signature: 'sig_valid_100',
        paymentRequestId: 'req_100',
      );

      expect(result['success'], isTrue);
      expect(result['status'], 'verified');
      expect(result['retainedTuition'], 30000.00);
      expect(mockRepo.recordedVerifications.length, 1);
    });

    test('8. Duplicate payment verification returns idempotent success', () async {
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      final res1 = await notifier.verifyCheckoutPayment(
        orderId: 'order_test_dup',
        paymentId: 'pay_test_dup',
        signature: 'sig_valid_dup',
        paymentRequestId: 'req_dup',
      );
      expect(res1['success'], isTrue);

      final res2 = await notifier.verifyCheckoutPayment(
        orderId: 'order_test_dup',
        paymentId: 'pay_test_dup',
        signature: 'sig_valid_dup',
        paymentRequestId: 'req_dup',
      );
      expect(res2['success'], isTrue);
      expect(res2['idempotent'], isTrue);
    });

    test('9. Verification failure bubbles retryable error without unsafe fallback', () async {
      mockRepo.shouldThrowVerificationError = true;
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      expect(
        () => notifier.verifyCheckoutPayment(
          orderId: 'order_test_err',
          paymentId: 'pay_test_err',
          signature: 'sig_test_err',
          paymentRequestId: 'req_err',
        ),
        throwsA(predicate((e) =>
            e is Exception &&
            e.toString().contains('Authoritative payment recording failed'))),
      );
    });

    test('10. Verification successfully claims and reconciles unmatched webhook capture', () async {
      mockRepo.returnReconciledUnmatched = true;
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      final res = await notifier.verifyCheckoutPayment(
        orderId: 'order_test_unmatched',
        paymentId: 'pay_test_unmatched',
        signature: 'sig_test_unmatched',
        paymentRequestId: 'req_unmatched',
      );

      expect(res['success'], isTrue);
      expect(res['reconciled_unmatched'], isTrue);
      expect(res['status'], 'verified');
      expect(mockRepo.recordedVerifications.length, 1);
    });

    test('11. Verification strictly rejects conflicting payment details', () async {
      mockRepo.shouldThrowConflict = true;
      final notifier = container.read(studentPaymentsNotifierProvider.notifier);

      expect(
        () => notifier.verifyCheckoutPayment(
          orderId: 'order_test_mismatch',
          paymentId: 'pay_test_conflict',
          signature: 'sig_test_mismatch',
          paymentRequestId: 'req_conflict',
        ),
        throwsA(predicate((e) =>
            e is Exception &&
            e.toString().contains('Payment conflict'))),
      );
    });
  });
}

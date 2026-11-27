import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../../auth/domain/models/student_profile.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../data/repositories/supabase_payments_repository.dart';
import '../../domain/models/fee_payment_request.dart';
import '../../domain/models/student_payment.dart';
import '../../domain/repositories/payments_repository.dart';
import 'payments_state.dart';

/// Provider exposing the PaymentsRepository abstraction
final paymentsRepositoryProvider = Provider<PaymentsRepository>((ref) {
  return SupabasePaymentsRepository();
});

/// StateNotifierProvider managing student payment history and demand notes
final studentPaymentsNotifierProvider =
    StateNotifierProvider<StudentPaymentsNotifier, PaymentsState>((ref) {
      final repo = ref.watch(paymentsRepositoryProvider);
      final authState = ref.watch(authNotifierProvider);
      return StudentPaymentsNotifier(repo, authState.student);
    });

class StudentPaymentsNotifier extends StateNotifier<PaymentsState> {
  final PaymentsRepository _repository;
  final StudentProfile? _student;
  RealtimeChannel? _realtimeChannel;

  StudentPaymentsNotifier(this._repository, this._student)
    : super(const PaymentsState()) {
    if (_student != null) {
      loadPayments();
      _initRealtime();
    }
  }

  void _initRealtime() {
    if (!AppSupabase.isInitialized || _student == null) return;
    try {
      _realtimeChannel = AppSupabase.client
          .channel('student_fee_sync_${_student.studentRecordId}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'payments',
            callback: (_) => loadPayments(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'fee_payment_requests',
            callback: (_) => loadPayments(),
          )
          .subscribe();
    } catch (_) {}
  }

  @override
  void dispose() {
    _realtimeChannel?.unsubscribe();
    super.dispose();
  }

  /// Loads payment transactions and fee requests scoped strictly to the authenticated student's record
  Future<void> loadPayments() async {
    if (_student == null) {
      state = state.copyWith(
        status: PaymentsStatus.error,
        errorMessage: 'No active authenticated student session found.',
      );
      return;
    }

    state = state.copyWith(status: PaymentsStatus.loading);

    try {
      final results = await Future.wait([
        _repository.getStudentPayments(_student.studentRecordId),
        _repository.getStudentFeePaymentRequests(_student.studentRecordId),
      ]);

      final payments = results[0] as List<StudentPayment>;
      final feeRequests = results[1] as List<FeePaymentRequest>;

      state = state.copyWith(
        status: PaymentsStatus.loaded,
        payments: payments,
        feeRequests: feeRequests,
        errorMessage: null,
      );
    } catch (e, stack) {
      developer.log(
        'Failed to load student payments: $e',
        name: 'StudentPaymentsNotifier',
        error: e,
        stackTrace: stack,
      );
      state = state.copyWith(
        status: PaymentsStatus.error,
        errorMessage:
            'Unable to retrieve payment records. Please verify your internet connection.',
      );
    }
  }

  Future<void> refresh() => loadPayments();

  void setFilter(PaymentFilterType filter) {
    state = state.copyWith(filter: filter);
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  Future<Map<String, dynamic>> createCheckoutOrder({
    required String paymentRequestId,
    required double amount,
  }) async {
    return _repository.createCheckoutOrder(
      paymentRequestId: paymentRequestId,
      amount: amount,
    );
  }

  Future<Map<String, dynamic>> verifyCheckoutPayment({
    required String orderId,
    required String paymentId,
    required String signature,
    required String paymentRequestId,
  }) async {
    final result = await _repository.verifyCheckoutPayment(
      orderId: orderId,
      paymentId: paymentId,
      signature: signature,
      paymentRequestId: paymentRequestId,
    );
    // Refresh ledger upon successful verification
    await loadPayments();
    return result;
  }

  Future<Map<String, dynamic>> cancelCheckoutReservation({
    required String reservationId,
    String? orderId,
  }) async {
    return _repository.cancelCheckoutReservation(
      reservationId: reservationId,
      orderId: orderId,
    );
  }
}

/// Provider for retrieving specific payment details by paymentId
final studentPaymentDetailProvider =
    FutureProvider.family<StudentPayment?, String>((ref, paymentId) async {
      final repo = ref.watch(paymentsRepositoryProvider);
      final authState = ref.watch(authNotifierProvider);
      final student = authState.student;

      if (student == null || paymentId.isEmpty) return null;

      return repo.getPaymentDetails(
        paymentId: paymentId,
        studentRecordId: student.studentRecordId,
      );
    });

/// Provider for retrieving a single fee payment request by ID
final singleFeePaymentRequestProvider =
    FutureProvider.family<FeePaymentRequest?, String>((ref, requestId) async {
      final repo = ref.watch(paymentsRepositoryProvider);
      return repo.getFeePaymentRequest(requestId);
    });

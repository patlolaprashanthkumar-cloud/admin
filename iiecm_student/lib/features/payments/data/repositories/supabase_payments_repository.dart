import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/fee_payment_request.dart';
import '../../domain/models/student_payment.dart';
import '../../domain/repositories/payments_repository.dart';

/// Concrete Supabase implementation of PaymentsRepository
class SupabasePaymentsRepository implements PaymentsRepository {
  SupabaseClient get _client => AppSupabase.client;

  @override
  Future<List<StudentPayment>> getStudentPayments(
    String studentRecordId,
  ) async {
    if (!AppSupabase.isInitialized) {
      throw StateError('Supabase is not initialized.');
    }
    if (studentRecordId.isEmpty) return [];

    try {
      // 1. Fetch payments for the authenticated student's record with joined student registration code
      try {
        final List<dynamic> rows = await _client
            .from('payments')
            .select('*, students(student_id)')
            .eq('student_id', studentRecordId)
            .order('payment_date', ascending: false)
            .timeout(const Duration(seconds: 10));

        return rows
            .map((r) => StudentPayment.fromJson(r as Map<String, dynamic>))
            .toList();
      } catch (e) {
        developer.log(
          'Joined query failed, executing fallback payments query: $e',
          name: 'SupabasePaymentsRepository',
        );
        // Fallback without relation
        final List<dynamic> fallbackRows = await _client
            .from('payments')
            .select('*')
            .eq('student_id', studentRecordId)
            .order('payment_date', ascending: false)
            .timeout(const Duration(seconds: 8));

        return fallbackRows
            .map((r) => StudentPayment.fromJson(r as Map<String, dynamic>))
            .toList();
      }
    } catch (e, stack) {
      developer.log(
        'Error fetching payments for student $studentRecordId: $e',
        name: 'SupabasePaymentsRepository',
        error: e,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  @override
  Future<StudentPayment?> getPaymentDetails({
    required String paymentId,
    required String studentRecordId,
  }) async {
    if (!AppSupabase.isInitialized) {
      throw StateError('Supabase is not initialized.');
    }
    if (paymentId.isEmpty || studentRecordId.isEmpty) return null;

    try {
      try {
        final List<dynamic> rows = await _client
            .from('payments')
            .select('*, students(student_id)')
            .eq('id', paymentId)
            .eq('student_id', studentRecordId)
            .limit(1)
            .timeout(const Duration(seconds: 8));

        if (rows.isEmpty) return null;
        return StudentPayment.fromJson(rows.first as Map<String, dynamic>);
      } catch (e) {
        developer.log(
          'Joined payment details failed, fallback: $e',
          name: 'SupabasePaymentsRepository',
        );
        final List<dynamic> rows = await _client
            .from('payments')
            .select('*')
            .eq('id', paymentId)
            .eq('student_id', studentRecordId)
            .limit(1)
            .timeout(const Duration(seconds: 8));

        if (rows.isEmpty) return null;
        return StudentPayment.fromJson(rows.first as Map<String, dynamic>);
      }
    } catch (e, stack) {
      developer.log(
        'Error fetching payment details for $paymentId: $e',
        name: 'SupabasePaymentsRepository',
        error: e,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  @override
  Future<List<FeePaymentRequest>> getStudentFeePaymentRequests(
    String studentRecordId,
  ) async {
    if (!AppSupabase.isInitialized) {
      throw StateError('Supabase is not initialized.');
    }
    if (studentRecordId.isEmpty) return [];

    try {
      final List<dynamic> rows = await _client
          .from('fee_payment_requests')
          .select('*, students(full_name, student_id), course_enrollments(courses(title))')
          .eq('student_id', studentRecordId)
          .order('created_at', ascending: false)
          .timeout(const Duration(seconds: 10));

      return rows
          .map((r) => FeePaymentRequest.fromJson(r as Map<String, dynamic>))
          .toList();
    } catch (e, stack) {
      developer.log(
        'Error fetching fee payment requests for student $studentRecordId: $e',
        name: 'SupabasePaymentsRepository',
        error: e,
        stackTrace: stack,
      );
      return [];
    }
  }

  @override
  Future<FeePaymentRequest?> getFeePaymentRequest(String requestId) async {
    if (!AppSupabase.isInitialized) {
      throw StateError('Supabase is not initialized.');
    }
    if (requestId.isEmpty) return null;

    try {
      final List<dynamic> rows = await _client
          .from('fee_payment_requests')
          .select('*, students(full_name, student_id), course_enrollments(courses(title))')
          .eq('id', requestId)
          .limit(1)
          .timeout(const Duration(seconds: 8));

      if (rows.isEmpty) return null;
      return FeePaymentRequest.fromJson(rows.first as Map<String, dynamic>);
    } catch (e, stack) {
      developer.log(
        'Error fetching fee payment request $requestId: $e',
        name: 'SupabasePaymentsRepository',
        error: e,
        stackTrace: stack,
      );
      return null;
    }
  }

  @override
  Future<Map<String, dynamic>> createCheckoutOrder({
    required String paymentRequestId,
    required double amount,
  }) async {
    if (!AppSupabase.isInitialized) {
      throw StateError('Supabase is not initialized.');
    }

    try {
      final response = await _client.functions.invoke(
        'create-razorpay-order',
        body: {
          'paymentRequestId': paymentRequestId,
          'amount': amount,
        },
      );

      if (response.status != 200) {
        final errorMsg = response.data is Map && response.data['error'] != null
            ? response.data['error'].toString()
            : 'Order generation failed (HTTP ${response.status})';
        throw Exception(errorMsg);
      }

      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};
      return data;
    } on FunctionException catch (e, stack) {
      String msg = 'Checkout service error';
      if (e.details is Map && e.details['error'] != null) {
        msg = e.details['error'].toString();
      } else if (e.details is String &&
          (e.details as String).trim().isNotEmpty) {
        msg = e.details as String;
      } else if (e.reasonPhrase != null && e.reasonPhrase!.isNotEmpty) {
        msg = e.reasonPhrase!;
      }
      developer.log(
        'createCheckoutOrder FunctionException: $msg (status: ${e.status})',
        name: 'SupabasePaymentsRepository',
        error: e,
        stackTrace: stack,
      );
      throw Exception(msg);
    } catch (e, stack) {
      developer.log(
        'createCheckoutOrder failed: $e',
        name: 'SupabasePaymentsRepository',
        error: e,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  @override
  Future<Map<String, dynamic>> verifyCheckoutPayment({
    required String orderId,
    required String paymentId,
    required String signature,
    required String paymentRequestId,
  }) async {
    if (!AppSupabase.isInitialized) {
      throw StateError('Supabase is not initialized.');
    }

    try {
      final response = await _client.functions.invoke(
        'verify-razorpay-payment',
        body: {
          'razorpayOrderId': orderId,
          'razorpayPaymentId': paymentId,
          'razorpaySignature': signature,
          'paymentRequestId': paymentRequestId,
        },
      );

      if (response.status != 200) {
        final errorMsg = response.data is Map && response.data['error'] != null
            ? response.data['error'].toString()
            : 'Payment verification failed (HTTP ${response.status})';
        throw Exception(errorMsg);
      }

      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};

      if (data['success'] != true) {
        final errorMsg =
            data['error']?.toString() ?? 'Payment verification rejected by server';
        throw Exception(errorMsg);
      }

      return data;
    } on FunctionException catch (e, stack) {
      String msg = 'Payment verification rejected';
      if (e.details is Map && e.details['error'] != null) {
        msg = e.details['error'].toString();
      } else if (e.details is String &&
          (e.details as String).trim().isNotEmpty) {
        msg = e.details as String;
      } else if (e.reasonPhrase != null && e.reasonPhrase!.isNotEmpty) {
        msg = e.reasonPhrase!;
      }
      developer.log(
        'verifyCheckoutPayment FunctionException: $msg (status: ${e.status})',
        name: 'SupabasePaymentsRepository',
        error: e,
        stackTrace: stack,
      );
      throw Exception(msg);
    } catch (e, stack) {
      developer.log(
        'verifyCheckoutPayment failed: $e',
        name: 'SupabasePaymentsRepository',
        error: e,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  @override
  Future<Map<String, dynamic>> cancelCheckoutReservation({
    required String reservationId,
    String? orderId,
  }) async {
    if (!AppSupabase.isInitialized) {
      throw StateError('Supabase is not initialized.');
    }

    try {
      final response = await _client.functions.invoke(
        'create-razorpay-order',
        body: {
          'action': 'cancel',
          'reservationId': reservationId,
          'orderId': ?orderId,
        },
      );

      if (response.status == 200 && response.data is Map) {
        return Map<String, dynamic>.from(response.data as Map);
      }

      // If function returns unexpected status, try direct RPC fallback
      final rpcRes = await _client.rpc(
        'cancel_course_fee_checkout_reservation',
        params: {
          'p_reservation_id': reservationId,
          'p_order_id': ?orderId,
        },
      );
      if (rpcRes is Map) {
        return Map<String, dynamic>.from(rpcRes);
      }

      final errorMsg = response.data is Map && response.data['error'] != null
          ? response.data['error'].toString()
          : 'Cancellation failed (HTTP ${response.status})';
      throw Exception(errorMsg);
    } catch (e, stack) {
      developer.log(
        'cancelCheckoutReservation error: $e',
        name: 'SupabasePaymentsRepository',
        error: e,
        stackTrace: stack,
      );
      // Attempt direct RPC fallback if Edge Function invocation had a network or transient error
      try {
        final rpcRes = await _client.rpc(
          'cancel_course_fee_checkout_reservation',
          params: {
            'p_reservation_id': reservationId,
            'p_order_id': ?orderId,
          },
        );
        if (rpcRes is Map) {
          return Map<String, dynamic>.from(rpcRes);
        }
      } catch (_) {}
      rethrow;
    }
  }
}

import 'dart:developer' as developer;
import 'dart:math' as math;

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/fee_payment_request.dart';
import '../../domain/models/payment.dart';
import '../../domain/models/payment_filter.dart';
import '../../domain/models/payment_summary.dart';
import '../../domain/models/pending_refund_exception.dart';
import '../../domain/models/razorpay_models.dart';
import '../../domain/models/student_fee_profile.dart';
import '../../domain/models/unmatched_gateway_capture.dart';
import '../../domain/repositories/payment_repository.dart';

class SupabasePaymentRepository implements PaymentRepository {
  @override
  Future<List<Payment>> fetchPayments({PaymentFilter? filter}) async {
    final client = AppSupabase.client;

    try {
      var query = client.from('payments').select('*, students(student_id)');

      if (filter != null) {
        // Status filter
        if (filter.status != null &&
            filter.status!.isNotEmpty &&
            filter.status != 'all') {
          query = query.eq('status', filter.status!.toLowerCase());
        }

        // Method filter
        if (filter.paymentMethod != null &&
            filter.paymentMethod!.isNotEmpty &&
            filter.paymentMethod != 'all') {
          query = query.eq(
            'payment_method',
            filter.paymentMethod!.toLowerCase(),
          );
        }

        // Date range filter
        final range = filter.dateRange;
        if (range.start != null) {
          query = query.gte('payment_date', range.start!.toIso8601String());
        }
        if (range.end != null) {
          query = query.lte('payment_date', range.end!.toIso8601String());
        }
      }

      final sortField = (filter != null && filter.sortBy == 'amount')
          ? 'amount'
          : 'payment_date';
      final ascending = (filter != null && !filter.sortDescending);

      final List<dynamic> rows = await query.order(
        sortField,
        ascending: ascending,
      );
      List<Payment> payments = rows
          .map((r) => Payment.fromJson(r as Map<String, dynamic>))
          .toList();

      // Search query in memory for cross-field matching (student name, code, txn ref, course)
      if (filter != null && filter.searchQuery.trim().isNotEmpty) {
        final q = filter.searchQuery.trim().toLowerCase();
        payments = payments.where((p) {
          final matchesRef = p.transactionRef.toLowerCase().contains(q);
          final matchesStudent = p.studentName.toLowerCase().contains(q);
          final matchesCode = p.studentCode?.toLowerCase().contains(q) ?? false;
          final matchesCourse =
              p.courseName?.toLowerCase().contains(q) ?? false;
          final matchesReceipt = p.receiptNumber.toLowerCase().contains(q);
          return matchesRef ||
              matchesStudent ||
              matchesCode ||
              matchesCourse ||
              matchesReceipt;
        }).toList();
      }

      return payments;
    } catch (e, stack) {
      developer.log(
        'Error fetching payments: $e',
        name: 'SupabasePaymentRepository',
        error: e,
        stackTrace: stack,
      );
      return [];
    }
  }

  @override
  Future<PaymentSummary> fetchPaymentSummary({PaymentFilter? filter}) async {
    try {
      final payments = await fetchPayments(filter: filter);
      final feeProfiles = await fetchAllStudentFeeProfiles();

      double totalFeesCollected = 0.0;
      int totalPaymentsReceived = 0;
      int pendingPaymentsCount = 0;
      double pendingPaymentsAmount = 0.0;
      double refundTotal = 0.0;
      double currentMonthRevenue = 0.0;

      final Map<String, double> dailyCollections = {};
      final Map<String, double> monthlyCollections = {};
      final Map<String, double> courseWiseCollections = {};
      final Map<String, double> methodBreakdown = {};
      final Map<String, int> statusBreakdown = {};

      final now = DateTime.now();

      for (final p in payments) {
        final statusKey = p.status.toLowerCase();
        statusBreakdown[statusKey] = (statusBreakdown[statusKey] ?? 0) + 1;

        if (p.isVerified) {
          totalFeesCollected += p.amount;
          totalPaymentsReceived += 1;

          // Daily tracking
          final dKey =
              '${p.paymentDate.year}-${p.paymentDate.month.toString().padLeft(2, '0')}-${p.paymentDate.day.toString().padLeft(2, '0')}';
          dailyCollections[dKey] = (dailyCollections[dKey] ?? 0.0) + p.amount;

          // Monthly tracking
          final mKey = '${p.paymentDate.year}-${p.paymentDate.month.toString().padLeft(2, '0')}';
          monthlyCollections[mKey] = (monthlyCollections[mKey] ?? 0.0) + p.amount;

          // Current month
          if (p.paymentDate.year == now.year &&
              p.paymentDate.month == now.month) {
            currentMonthRevenue += p.amount;
          }

          // Course-wise
          final courseKey = p.courseName ?? 'General / Subscription';
          courseWiseCollections[courseKey] =
              (courseWiseCollections[courseKey] ?? 0.0) + p.amount;

          // Method breakdown
          final methodKey = p.formattedMethod;
          methodBreakdown[methodKey] =
              (methodBreakdown[methodKey] ?? 0.0) + p.amount;
        } else if (p.isPending) {
          pendingPaymentsCount += 1;
          pendingPaymentsAmount += p.amount;
        }

        if (p.isRefunded) {
          refundTotal += p.amount;
        }
      }

      // Compute student-level totals
      double totalOutstanding = 0.0;
      int overdueCount = 0;
      int partiallyPaidCount = 0;

      for (final profile in feeProfiles) {
        totalOutstanding += profile.outstandingBalance;
        if (profile.derivedStatus == 'overdue') {
          overdueCount++;
        } else if (profile.derivedStatus == 'partially_paid') {
          partiallyPaidCount++;
        }
      }

      final recentTxns = payments.take(10).toList();

      return PaymentSummary(
        totalFeesCollected: totalFeesCollected,
        totalPaymentsReceived: totalPaymentsReceived,
        totalOutstandingAmount: totalOutstanding,
        pendingPaymentsCount: pendingPaymentsCount,
        pendingPaymentsAmount: pendingPaymentsAmount,
        overduePaymentsCount: overdueCount,
        partiallyPaidStudentsCount: partiallyPaidCount,
        refundTotal: refundTotal,
        monthlyRevenue: currentMonthRevenue,
        dailyCollections: dailyCollections,
        monthlyCollections: monthlyCollections,
        courseWiseCollections: courseWiseCollections,
        methodBreakdown: methodBreakdown,
        statusBreakdown: statusBreakdown,
        recentTransactions: recentTxns,
      );
    } catch (e, stack) {
      developer.log(
        'Error calculating payment summary: $e',
        name: 'SupabasePaymentRepository',
        error: e,
        stackTrace: stack,
      );
      return PaymentSummary.empty();
    }
  }

  @override
  Future<StudentFeeProfile?> fetchStudentFeeProfile(String studentId) async {
    final client = AppSupabase.client;

    try {
      // 1. Fetch student row
      final studentRow = await client
          .from('students')
          .select('id, student_id, full_name, email, phone')
          .eq('id', studentId)
          .maybeSingle();

      if (studentRow == null) return null;

      // 2. Fetch enrolled courses with immutable agreed_fee and fee_category
      final List<dynamic> enrollments = await client
          .from('course_enrollments')
          .select('id, status, enrolled_at, agreed_fee, fee_category, waiver_reason, courses(id, title, fee, category_name)')
          .eq('student_id', studentId);

      final List<EnrolledCourseFeeInfo> courses = [];
      for (final e in enrollments) {
        if (e['courses'] != null && e['courses'] is Map) {
          final cMap = Map<String, dynamic>.from(e['courses'] as Map);
          cMap['enrollment_id'] = e['id'];
          cMap['status'] = e['status'];
          cMap['enrolled_at'] = e['enrolled_at'];
          cMap['agreed_fee'] = e['agreed_fee'];
          cMap['fee_category'] = e['fee_category'];
          cMap['waiver_reason'] = e['waiver_reason'];
          courses.add(EnrolledCourseFeeInfo.fromJson(cMap));
        }
      }

      // 3. Fetch all payments for this student
      final List<dynamic> paymentRows = await client
          .from('payments')
          .select('*')
          .eq('student_id', studentId)
          .order('payment_date', ascending: false);

      final List<Payment> payments = paymentRows
          .map((p) => Payment.fromJson(p as Map<String, dynamic>))
          .toList();

      return StudentFeeProfile.calculate(
        studentId: studentRow['id']?.toString() ?? '',
        studentCode: studentRow['student_id']?.toString() ?? 'N/A',
        studentName: studentRow['full_name']?.toString() ?? 'Student',
        email: studentRow['email']?.toString() ?? '',
        phone: studentRow['phone']?.toString() ?? '',
        enrolledCourses: courses,
        payments: payments,
      );
    } catch (e, stack) {
      developer.log(
        'Error fetching student fee profile for $studentId: $e',
        name: 'SupabasePaymentRepository',
        error: e,
        stackTrace: stack,
      );
      return null;
    }
  }

  @override
  Future<List<StudentFeeProfile>> fetchAllStudentFeeProfiles() async {
    final client = AppSupabase.client;

    try {
      // 1. Fetch all active students
      final List<dynamic> studentRows = await client
          .from('students')
          .select('id, student_id, full_name, email, phone')
          .order('full_name');

      // 2. Fetch all course enrollments with immutable agreed_fee
      final List<dynamic> allEnrollments = await client
          .from('course_enrollments')
          .select(
            'id, student_id, status, enrolled_at, agreed_fee, fee_category, waiver_reason, courses(id, title, fee, category_name)',
          );

      final Map<String, List<EnrolledCourseFeeInfo>> studentCourses = {};
      for (final e in allEnrollments) {
        final sId = e['student_id']?.toString() ?? '';
        if (e['courses'] != null && e['courses'] is Map) {
          final cMap = Map<String, dynamic>.from(e['courses'] as Map);
          cMap['enrollment_id'] = e['id'];
          cMap['status'] = e['status'];
          cMap['enrolled_at'] = e['enrolled_at'];
          cMap['agreed_fee'] = e['agreed_fee'];
          cMap['fee_category'] = e['fee_category'];
          cMap['waiver_reason'] = e['waiver_reason'];
          studentCourses
              .putIfAbsent(sId, () => [])
              .add(EnrolledCourseFeeInfo.fromJson(cMap));
        }
      }

      // 3. Fetch all payments
      final List<dynamic> allPayments = await client
          .from('payments')
          .select('*')
          .order('payment_date', ascending: false);

      final Map<String, List<Payment>> studentPayments = {};
      for (final p in allPayments) {
        final sId = p['student_id']?.toString() ?? '';
        studentPayments
            .putIfAbsent(sId, () => [])
            .add(Payment.fromJson(p as Map<String, dynamic>));
      }

      // 4. Assemble profiles
      return studentRows.map((s) {
        final sId = s['id']?.toString() ?? '';
        return StudentFeeProfile.calculate(
          studentId: sId,
          studentCode: s['student_id']?.toString() ?? 'N/A',
          studentName: s['full_name']?.toString() ?? '',
          email: s['email']?.toString() ?? '',
          phone: s['phone']?.toString() ?? '',
          enrolledCourses: studentCourses[sId] ?? [],
          payments: studentPayments[sId] ?? [],
        );
      }).toList();
    } catch (e, stack) {
      developer.log(
        'Error fetching all fee profiles: $e',
        name: 'SupabasePaymentRepository',
        error: e,
        stackTrace: stack,
      );
      return [];
    }
  }

  @override
  Future<bool> checkTransactionRefExists(String transactionRef) async {
    final client = AppSupabase.client;
    try {
      final rows = await client
          .from('payments')
          .select('id')
          .eq('transaction_ref', transactionRef.trim())
          .limit(1);
      return rows.isNotEmpty;
    } catch (e) {
      return false;
    }
  }

  @override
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
  }) async {
    final client = AppSupabase.client;

    final amountPaise = (amount * 100).round();
    final Map<String, dynamic> insertData = {
      'student_id': studentId,
      'student_name': studentName,
      'course_id': courseId,
      'course_name': courseName,
      'subscription_plan': subscriptionPlan,
      'amount': amount,
      'currency': 'INR',
      'payment_method': paymentMethod.toLowerCase(),
      'status': status.toLowerCase(),
      'payment_date': paymentDate.toIso8601String(),
      'transaction_ref': transactionRef.trim(),
      'notes': notes,
      'verified_by': verifiedBy,
      'retained_tuition_amount': amount,
      'excess_unrefunded_amount': 0.00,
      'retained_tuition_paise': amountPaise,
      'excess_unrefunded_paise': 0,
      'raw_provider_payload': rawProviderPayload ??
          {
            'receipt_number': 'REC-${transactionRef.trim()}',
            'recorded_offline': true,
          },
      'created_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    };

    final Map<String, dynamic> row = await client
        .from('payments')
        .insert(insertData)
        .select('*, students(student_id)')
        .single();

    return Payment.fromJson(row);
  }

  @override
  Future<Payment> verifyPayment(String paymentId, {required String verifiedBy}) async {
    final client = AppSupabase.client;

    final Map<String, dynamic> row = await client
        .from('payments')
        .update({
          'status': 'verified',
          'verified_by': verifiedBy,
          'rejection_reason': null,
          'updated_at': DateTime.now().toIso8601String(),
        })
        .eq('id', paymentId)
        .select('*, students(student_id)')
        .single();

    return Payment.fromJson(row);
  }

  @override
  Future<Payment> rejectPayment(String paymentId, {required String reason}) async {
    final client = AppSupabase.client;

    final Map<String, dynamic> row = await client
        .from('payments')
        .update({
          'status': 'rejected',
          'rejection_reason': reason,
          'updated_at': DateTime.now().toIso8601String(),
        })
        .eq('id', paymentId)
        .select('*, students(student_id)')
        .single();

    return Payment.fromJson(row);
  }

  @override
  Future<Payment> processRefund(
    String paymentId, {
    required double amount,
    required String reason,
  }) async {
    final client = AppSupabase.client;

    final paymentRow = await client
        .from('payments')
        .select('*')
        .eq('id', paymentId)
        .single();

    final currentPayment = Payment.fromJson(paymentRow);
    final currentPayload = Map<String, dynamic>.from(
      currentPayment.rawProviderPayload ?? {},
    );

    final currentRefunds = currentPayment.refundedAmount;
    final newTotalRefunded = currentRefunds + amount;
    currentPayload['total_refunded_amount'] = newTotalRefunded;

    final isFullRefund = amount >= currentPayment.amount;

    final Map<String, dynamic> row = await client
        .from('payments')
        .update({
          'status': isFullRefund ? 'refunded' : currentPayment.status,
          'refund_status': 'completed',
          'notes': currentPayment.notes != null
              ? '${currentPayment.notes}\n[Refund: ₹$amount - $reason]'
              : '[Refund: ₹$amount - $reason]',
          'raw_provider_payload': currentPayload,
          'updated_at': DateTime.now().toIso8601String(),
        })
        .eq('id', paymentId)
        .select()
        .single();

    return Payment.fromJson(row);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchStudentsWithEnrollments() async {
    final client = AppSupabase.client;

    try {
      final List<dynamic> students = await client
          .from('students')
          .select('id, student_id, full_name, email, phone')
          .eq('account_status', 'active')
          .order('full_name');

      final List<dynamic> enrollments = await client
          .from('course_enrollments')
          .select('id, student_id, agreed_fee, fee_category, waiver_reason, courses(id, title, fee, category_name)');

      final Map<String, List<Map<String, dynamic>>> enrolledMap = {};
      for (final e in enrollments) {
        final sId = e['student_id']?.toString() ?? '';
        if (e['courses'] != null && e['courses'] is Map) {
          final cMap = Map<String, dynamic>.from(e['courses'] as Map);
          cMap['enrollment_id'] = e['id'];
          cMap['agreed_fee'] = e['agreed_fee'];
          cMap['fee_category'] = e['fee_category'];
          cMap['waiver_reason'] = e['waiver_reason'];
          enrolledMap
              .putIfAbsent(sId, () => [])
              .add(cMap);
        }
      }

      final List<dynamic> payments = await client
          .from('payments')
          .select('student_id, course_id, amount, status, refund_status, raw_provider_payload');

      final Map<String, double> studentTotalPaid = {};
      final Map<String, Map<String, double>> studentCoursePaid = {};

      for (final p in payments) {
        if (p['status'] == 'verified') {
          final sId = p['student_id']?.toString() ?? '';
          final cId = p['course_id']?.toString() ?? '';
          final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;

          double refunded = 0.0;
          if (p['refund_status'] == 'completed' || p['status'] == 'refunded') {
            final payload = p['raw_provider_payload'];
            if (payload is Map && payload['total_refunded_amount'] != null) {
              refunded = (payload['total_refunded_amount'] as num).toDouble();
            } else {
              refunded = amt;
            }
          }
          final net = math.max(0.0, amt - refunded);

          studentTotalPaid[sId] = (studentTotalPaid[sId] ?? 0.0) + net;
          if (cId.isNotEmpty) {
            studentCoursePaid.putIfAbsent(sId, () => {});
            studentCoursePaid[sId]![cId] =
                (studentCoursePaid[sId]![cId] ?? 0.0) + net;
          }
        }
      }

      return students.map((s) {
        final sId = s['id']?.toString() ?? '';
        final courses = enrolledMap[sId] ?? [];
        final totalPaid = studentTotalPaid[sId] ?? 0.0;

        final coursesWithBalances = courses.map((c) {
          final cId = c['id']?.toString() ?? '';
          final agreed = c['agreed_fee'] != null
              ? (c['agreed_fee'] as num).toDouble()
              : (c['fee'] as num?)?.toDouble() ?? 0.0;
          final cPaid = studentCoursePaid[sId]?[cId] ?? 0.0;
          final cBalance = math.max(0.0, agreed - cPaid);
          return {
            ...c,
            'agreed_fee': agreed,
            'fee': agreed,
            'paid': cPaid,
            'paid_amount': cPaid,
            'balance': cBalance,
            'outstanding_balance': cBalance,
          };
        }).toList();

        final totalFees = coursesWithBalances.fold<double>(
          0.0,
          (sum, c) => sum + (c['agreed_fee'] as double),
        );
        final totalBalance = math.max(0.0, totalFees - totalPaid);

        return {
          'id': sId,
          'student_id': s['student_id']?.toString() ?? '',
          'full_name': s['full_name']?.toString() ?? '',
          'email': s['email']?.toString() ?? '',
          'phone': s['phone']?.toString() ?? '',
          'courses': coursesWithBalances,
          'total_fee': totalFees,
          'total_fees': totalFees,
          'total_paid': totalPaid,
          'balance': totalBalance,
          'outstanding_balance': totalBalance,
        };
      }).toList();
    } catch (e, stack) {
      developer.log(
        'fetchStudentsWithEnrollments error: $e',
        name: 'SupabasePaymentRepository',
        error: e,
        stackTrace: stack,
      );
      return [];
    }
  }

  @override
  Future<RazorpayOrderResponse> createRazorpayOrder(
    RazorpayOrderRequest request,
  ) async {
    final client = AppSupabase.client;
    try {
      final response = await client.functions.invoke(
        'create-razorpay-order',
        body: request.toJson(),
      );

      if (response.status != 200) {
        final errorMsg = response.data is Map && response.data['error'] != null
            ? response.data['error'].toString()
            : 'Failed to create Razorpay Order (HTTP ${response.status})';
        throw Exception(errorMsg);
      }

      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};

      if (data['success'] != true) {
        throw Exception(
          data['error']?.toString() ?? 'Failed to initiate Razorpay order.',
        );
      }

      return RazorpayOrderResponse.fromJson(data);
    } catch (e, stack) {
      developer.log(
        'createRazorpayOrder failed: $e',
        name: 'SupabasePaymentRepository',
        error: e,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  @override
  Future<RazorpayVerificationResult> verifyRazorpayPayment(
    RazorpayVerificationRequest request,
  ) async {
    final client = AppSupabase.client;
    try {
      final response = await client.functions.invoke(
        'verify-razorpay-payment',
        body: request.toJson(),
      );

      if (response.status != 200) {
        final errorMsg = response.data is Map && response.data['error'] != null
            ? response.data['error'].toString()
            : 'Payment verification failed (HTTP ${response.status})';
        return RazorpayVerificationResult.failure(error: errorMsg);
      }

      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};

      if (data['success'] == true && data['payment'] != null) {
        final paymentMap = Map<String, dynamic>.from(data['payment'] as Map);
        final payment = Payment.fromJson(paymentMap);
        return RazorpayVerificationResult.success(
          payment: payment,
          receiptNumber: data['receiptNumber']?.toString(),
          message: data['message']?.toString(),
        );
      } else {
        return RazorpayVerificationResult.failure(
          error: data['error']?.toString() ?? 'Verification unsuccessful',
        );
      }
    } catch (e, stack) {
      developer.log(
        'verifyRazorpayPayment failed: $e',
        name: 'SupabasePaymentRepository',
        error: e,
        stackTrace: stack,
      );
      return RazorpayVerificationResult.failure(error: e.toString());
    }
  }

  @override
  Future<List<FeePaymentRequest>> fetchFeePaymentRequests({
    String? studentId,
    String? enrollmentId,
  }) async {
    final client = AppSupabase.client;
    try {
      var query = client.from('fee_payment_requests').select(
        '*, students(full_name, student_id), course_enrollments(courses(title))',
      );
      if (studentId != null) query = query.eq('student_id', studentId);
      if (enrollmentId != null) query = query.eq('enrollment_id', enrollmentId);

      final List<dynamic> rows = await query.order('created_at', ascending: false);
      return rows
          .map((r) => FeePaymentRequest.fromJson(r as Map<String, dynamic>))
          .toList();
    } catch (e, stack) {
      developer.log(
        'fetchFeePaymentRequests error: $e',
        name: 'SupabasePaymentRepository',
        error: e,
        stackTrace: stack,
      );
      return [];
    }
  }

  @override
  Future<Map<String, dynamic>> createFeePaymentRequest({
    required String enrollmentId,
    required double amountRequested,
    required DateTime dueDate,
    String amountMode = 'exact',
    double? minFlexibleAmount,
    String? notes,
  }) async {
    final client = AppSupabase.client;
    final res = await client.rpc('create_fee_payment_request', params: {
      'p_enrollment_id': enrollmentId,
      'p_amount_requested': amountRequested,
      'p_due_date': dueDate.toIso8601String(),
      'p_amount_mode': amountMode,
      'p_min_flexible_amount': minFlexibleAmount,
      'p_notes': notes,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> cancelFeePaymentRequest({
    required String requestId,
    required String cancellationReason,
  }) async {
    final client = AppSupabase.client;
    final res = await client.rpc('cancel_fee_payment_request', params: {
      'p_request_id': requestId,
      'p_cancellation_reason': cancellationReason,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> recordOfflineCourseFeePayment({
    required String enrollmentId,
    required double amount,
    required String paymentMethod,
    required String transactionRef,
    String? paymentRequestId,
    String? notes,
  }) async {
    final client = AppSupabase.client;
    final res = await client.rpc('record_offline_course_fee_payment', params: {
      'p_enrollment_id': enrollmentId,
      'p_amount': amount,
      'p_payment_method': paymentMethod.toLowerCase(),
      'p_transaction_ref': transactionRef.trim(),
      'p_payment_request_id': paymentRequestId,
      'p_notes': notes,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<List<UnmatchedGatewayCapture>> fetchUnmatchedGatewayCaptures() async {
    final client = AppSupabase.client;
    try {
      final List<dynamic> rows =
          await client.from('vw_unmatched_gateway_captures').select('*');
      return rows
          .map((r) => UnmatchedGatewayCapture.fromJson(r as Map<String, dynamic>))
          .toList();
    } catch (e) {
      return [];
    }
  }

  @override
  Future<List<PendingRefundException>> fetchPendingRefundExceptions() async {
    final client = AppSupabase.client;
    try {
      final List<dynamic> rows =
          await client.from('vw_pending_refund_exceptions').select('*');
      return rows
          .map((r) => PendingRefundException.fromJson(r as Map<String, dynamic>))
          .toList();
    } catch (e) {
      return [];
    }
  }

  @override
  Future<Map<String, dynamic>> reconcileUnmatchedGatewayPayment({
    required String paymentId,
    required String studentId,
    String? enrollmentId,
    required String evidenceTier,
    required String evidenceReference,
    String? evidenceDocumentUrl,
    required String justification,
  }) async {
    final client = AppSupabase.client;
    final res = await client.rpc('reconcile_unmatched_gateway_payment', params: {
      'p_payment_id': paymentId,
      'p_student_id': studentId,
      'p_enrollment_id': enrollmentId,
      'p_evidence_tier': evidenceTier,
      'p_evidence_reference': evidenceReference,
      'p_evidence_document_url': evidenceDocumentUrl,
      'p_justification': justification,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> reconcileEnrollmentAgreedFee({
    required String enrollmentId,
    required double newFee,
    required String newCategory,
    String? waiverReason,
    required String justification,
  }) async {
    final client = AppSupabase.client;
    final res = await client.rpc('reconcile_enrollment_agreed_fee', params: {
      'p_enrollment_id': enrollmentId,
      'p_new_fee': newFee,
      'p_new_category': newCategory,
      'p_waiver_reason': waiverReason,
      'p_justification': justification,
    });
    return Map<String, dynamic>.from(res as Map);
  }
}

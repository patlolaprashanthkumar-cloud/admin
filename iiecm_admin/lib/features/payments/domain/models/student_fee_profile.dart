import 'dart:math' as math;

import 'payment.dart';

class EnrolledCourseFeeInfo {
  final String courseId;
  final String? enrollmentId;
  final String title;
  final double fee; // catalog course fee
  final double agreedFee; // immutable enrollment agreed fee
  final String feeCategory; // 'standard', 'universal_free', 'scholarship_waiver'
  final String? waiverReason;
  final String categoryName;
  final String enrollmentStatus;
  final DateTime? enrolledAt;

  const EnrolledCourseFeeInfo({
    required this.courseId,
    this.enrollmentId,
    required this.title,
    required this.fee,
    double? agreedFee,
    this.feeCategory = 'standard',
    this.waiverReason,
    required this.categoryName,
    this.enrollmentStatus = 'active',
    this.enrolledAt,
  }) : agreedFee = agreedFee ?? fee;

  bool get isTuitionFree => feeCategory == 'universal_free' || feeCategory == 'scholarship_waiver' || agreedFee == 0.0;
  bool get isScholarshipWaiver => feeCategory == 'scholarship_waiver';

  factory EnrolledCourseFeeInfo.fromJson(Map<String, dynamic> json) {
    final cat = json['fee_category']?.toString() ?? 'standard';
    final rawAgreed = json['agreed_fee'];
    final catalogFee = (json['fee'] is num)
        ? (json['fee'] as num).toDouble()
        : double.tryParse(json['fee']?.toString() ?? '0') ?? 0.0;

    double parsedAgreedFee;
    if (rawAgreed != null) {
      parsedAgreedFee = (rawAgreed is num)
          ? rawAgreed.toDouble()
          : double.tryParse(rawAgreed.toString()) ?? 0.0;
    } else if (cat == 'universal_free' || cat == 'scholarship_waiver') {
      parsedAgreedFee = 0.0;
    } else {
      parsedAgreedFee = catalogFee;
    }

    return EnrolledCourseFeeInfo(
      courseId: json['course_id']?.toString() ?? json['id']?.toString() ?? '',
      enrollmentId: json['enrollment_id']?.toString() ?? json['id']?.toString(),
      title: json['title']?.toString() ?? 'Course',
      fee: catalogFee,
      agreedFee: parsedAgreedFee,
      feeCategory: cat,
      waiverReason: json['waiver_reason']?.toString(),
      categoryName: json['category_name']?.toString() ?? 'General',
      enrollmentStatus: json['status']?.toString() ?? 'active',
      enrolledAt: json['enrolled_at'] != null
          ? DateTime.tryParse(json['enrolled_at'].toString())
          : null,
    );
  }
}

/// Comprehensive fee and billing profile for a student
class StudentFeeProfile {
  final String studentId; // Supabase UUID
  final String studentCode; // e.g. STU-2026-001
  final String studentName;
  final String email;
  final String phone;
  final List<EnrolledCourseFeeInfo> enrolledCourses;
  final List<Payment> payments;
  final double totalCourseFee; // sum of agreed fees
  final double totalPaid;
  final double outstandingBalance;
  final double paymentCompletionPercentage;
  final String derivedStatus; // 'paid', 'partially_paid', 'pending', 'overdue', 'refunded', 'partially_refunded'

  const StudentFeeProfile({
    required this.studentId,
    required this.studentCode,
    required this.studentName,
    required this.email,
    required this.phone,
    required this.enrolledCourses,
    required this.payments,
    required this.totalCourseFee,
    required this.totalPaid,
    required this.outstandingBalance,
    required this.paymentCompletionPercentage,
    required this.derivedStatus,
  });

  List<Payment> get verifiedPayments =>
      payments.where((p) => p.isVerified).toList();

  List<Payment> get pendingPayments =>
      payments.where((p) => p.isPending).toList();

  List<Payment> get refundPayments =>
      payments.where((p) => p.isRefunded).toList();

  DateTime? get lastPaymentDate {
    final verified = verifiedPayments;
    if (verified.isEmpty) return null;
    verified.sort((a, b) => b.paymentDate.compareTo(a.paymentDate));
    return verified.first.paymentDate;
  }

  /// Calculates student fee profile deterministically from courses and payments
  factory StudentFeeProfile.calculate({
    required String studentId,
    required String studentCode,
    required String studentName,
    required String email,
    required String phone,
    required List<EnrolledCourseFeeInfo> enrolledCourses,
    required List<Payment> payments,
  }) {
    // 1. Total fee is sum of agreed fees for student's enrolled courses
    final totalFee = enrolledCourses.fold<double>(0.0, (sum, c) => sum + c.agreedFee);

    // 2. Net verified paid amount accounting for partial and full refunds
    final netPaid = payments
        .where((p) => p.isVerified)
        .fold<double>(0.0, (sum, p) => sum + p.netRetainedAmount);

    // 3. Total refunded amount across all transactions
    final refundedAmount = payments.fold<double>(
      0.0,
      (sum, p) => sum + p.refundedAmount,
    );

    final balance = math.max(0.0, totalFee - netPaid);

    final percentage = totalFee > 0
        ? ((netPaid / totalFee) * 100).clamp(0.0, 100.0)
        : (netPaid > 0 ? 100.0 : 0.0);

    // 4. Determine authoritative derived status
    String status = 'pending';
    if (refundedAmount > 0 && netPaid == 0) {
      status = 'refunded';
    } else if (refundedAmount > 0 && netPaid > 0) {
      status = 'partially_refunded';
    } else if (netPaid >= totalFee && totalFee > 0) {
      status = 'paid';
    } else if (netPaid > 0) {
      status = 'partially_paid';
    } else {
      status = 'pending';
    }

    return StudentFeeProfile(
      studentId: studentId,
      studentCode: studentCode,
      studentName: studentName,
      email: email,
      phone: phone,
      enrolledCourses: enrolledCourses,
      payments: payments,
      totalCourseFee: totalFee,
      totalPaid: netPaid,
      outstandingBalance: balance,
      paymentCompletionPercentage: percentage,
      derivedStatus: status,
    );
  }
}

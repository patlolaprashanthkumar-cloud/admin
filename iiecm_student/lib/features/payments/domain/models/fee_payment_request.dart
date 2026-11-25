class FeePaymentRequest {
  final String id;
  final String enrollmentId;
  final String studentId;
  final String? studentName;
  final String? studentCode;
  final String? courseTitle;
  final String requestNumber;
  final double amountRequested;
  final String amountMode; // 'exact' or 'flexible'
  final double? minFlexibleAmount;
  final double totalPaidAmount;
  final String status; // 'pending', 'partially_paid', 'completed', 'overdue', 'cancelled', 'closed'
  final DateTime dueDate;
  final String? notes;
  final String requestedBy;
  final bool hasUnresolvedRefunds;
  final DateTime? completedAt;
  final DateTime? cancelledAt;
  final String? cancellationReason;
  final DateTime createdAt;
  final DateTime updatedAt;

  const FeePaymentRequest({
    required this.id,
    required this.enrollmentId,
    required this.studentId,
    this.studentName,
    this.studentCode,
    this.courseTitle,
    required this.requestNumber,
    required this.amountRequested,
    this.amountMode = 'exact',
    this.minFlexibleAmount,
    this.totalPaidAmount = 0.0,
    this.status = 'pending',
    required this.dueDate,
    this.notes,
    required this.requestedBy,
    this.hasUnresolvedRefunds = false,
    this.completedAt,
    this.cancelledAt,
    this.cancellationReason,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isExact => amountMode == 'exact';
  bool get isFlexible => amountMode == 'flexible';
  bool get isCompleted => status == 'completed';
  bool get isPartiallyPaid => status == 'partially_paid';
  bool get isPending => status == 'pending';
  bool get isOverdue =>
      status == 'overdue' ||
      (dueDate.isBefore(DateTime.now()) &&
          status != 'completed' &&
          status != 'cancelled' &&
          status != 'closed');
  bool get isCancelled => status == 'cancelled';
  bool get isClosed => status == 'closed';
  bool get isPayable => (isPending || isPartiallyPaid || isOverdue) && remainingAmount > 0;

  double get remainingAmount => (amountRequested - totalPaidAmount) > 0
      ? (amountRequested - totalPaidAmount)
      : 0.0;

  factory FeePaymentRequest.fromJson(Map<String, dynamic> json) {
    return FeePaymentRequest(
      id: json['id']?.toString() ?? '',
      enrollmentId: json['enrollment_id']?.toString() ?? '',
      studentId: json['student_id']?.toString() ?? '',
      studentName: json['student_name']?.toString() ??
          json['students']?['full_name']?.toString(),
      studentCode: json['student_code']?.toString() ??
          json['students']?['student_id']?.toString(),
      courseTitle: json['course_title']?.toString() ??
          json['course_enrollments']?['courses']?['title']?.toString(),
      requestNumber: json['request_number']?.toString() ?? '',
      amountRequested: (json['amount_requested'] is num)
          ? (json['amount_requested'] as num).toDouble()
          : double.tryParse(json['amount_requested']?.toString() ?? '0') ?? 0.0,
      amountMode: json['amount_mode']?.toString() ?? 'exact',
      minFlexibleAmount: json['min_flexible_amount'] != null
          ? ((json['min_flexible_amount'] is num)
              ? (json['min_flexible_amount'] as num).toDouble()
              : double.tryParse(json['min_flexible_amount']?.toString() ?? ''))
          : null,
      totalPaidAmount: (json['total_paid_amount'] is num)
          ? (json['total_paid_amount'] as num).toDouble()
          : double.tryParse(json['total_paid_amount']?.toString() ?? '0') ?? 0.0,
      status: json['status']?.toString() ?? 'pending',
      dueDate: json['due_date'] != null
          ? DateTime.tryParse(json['due_date'].toString()) ?? DateTime.now()
          : DateTime.now(),
      notes: json['notes']?.toString(),
      requestedBy: json['requested_by']?.toString() ?? '',
      hasUnresolvedRefunds: json['has_unresolved_refunds'] == true,
      completedAt: json['completed_at'] != null
          ? DateTime.tryParse(json['completed_at'].toString())
          : null,
      cancelledAt: json['cancelled_at'] != null
          ? DateTime.tryParse(json['cancelled_at'].toString())
          : null,
      cancellationReason: json['cancellation_reason']?.toString(),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'enrollment_id': enrollmentId,
      'student_id': studentId,
      'request_number': requestNumber,
      'amount_requested': amountRequested,
      'amount_mode': amountMode,
      'min_flexible_amount': minFlexibleAmount,
      'total_paid_amount': totalPaidAmount,
      'status': status,
      'due_date': dueDate.toIso8601String(),
      'notes': notes,
      'requested_by': requestedBy,
      'has_unresolved_refunds': hasUnresolvedRefunds,
      'completed_at': completedAt?.toIso8601String(),
      'cancelled_at': cancelledAt?.toIso8601String(),
      'cancellation_reason': cancellationReason,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }
}

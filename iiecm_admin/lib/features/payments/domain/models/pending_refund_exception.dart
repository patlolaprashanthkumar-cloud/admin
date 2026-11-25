class PendingRefundException {
  final String refundOperationId;
  final String paymentId;
  final String razorpayPaymentId;
  final String? enrollmentId;
  final String? studentCode;
  final String? studentName;
  final String refundType; // 'excess_refund' or 'tuition_refund'
  final double refundAmount;
  final String status;
  final String? gatewayErrorCode;
  final String? gatewayErrorDescription;
  final DateTime createdAt;

  const PendingRefundException({
    required this.refundOperationId,
    required this.paymentId,
    required this.razorpayPaymentId,
    this.enrollmentId,
    this.studentCode,
    this.studentName,
    required this.refundType,
    required this.refundAmount,
    required this.status,
    this.gatewayErrorCode,
    this.gatewayErrorDescription,
    required this.createdAt,
  });

  factory PendingRefundException.fromJson(Map<String, dynamic> json) {
    return PendingRefundException(
      refundOperationId: json['refund_operation_id']?.toString() ?? '',
      paymentId: json['payment_id']?.toString() ?? '',
      razorpayPaymentId: json['razorpay_payment_id']?.toString() ?? '',
      enrollmentId: json['enrollment_id']?.toString(),
      studentCode: json['student_code']?.toString(),
      studentName: json['student_name']?.toString(),
      refundType: json['refund_type']?.toString() ?? 'excess_refund',
      refundAmount: (json['refund_amount'] is num)
          ? (json['refund_amount'] as num).toDouble()
          : double.tryParse(json['refund_amount']?.toString() ?? '0') ?? 0.0,
      status: json['status']?.toString() ?? 'pending',
      gatewayErrorCode: json['gateway_error_code']?.toString(),
      gatewayErrorDescription: json['gateway_error_description']?.toString(),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}

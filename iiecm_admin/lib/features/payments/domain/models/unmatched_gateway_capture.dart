class UnmatchedGatewayCapture {
  final String paymentId;
  final String razorpayPaymentId;
  final double amount;
  final String currency;
  final DateTime capturedAt;
  final String? razorpayOrderId;
  final dynamic gatewayNotes;
  final String? capturedEmail;
  final String? capturedPhone;

  const UnmatchedGatewayCapture({
    required this.paymentId,
    required this.razorpayPaymentId,
    required this.amount,
    required this.currency,
    required this.capturedAt,
    this.razorpayOrderId,
    this.gatewayNotes,
    this.capturedEmail,
    this.capturedPhone,
  });

  factory UnmatchedGatewayCapture.fromJson(Map<String, dynamic> json) {
    return UnmatchedGatewayCapture(
      paymentId: json['payment_id']?.toString() ?? '',
      razorpayPaymentId: json['razorpay_payment_id']?.toString() ?? '',
      amount: (json['amount'] is num)
          ? (json['amount'] as num).toDouble()
          : double.tryParse(json['amount']?.toString() ?? '0') ?? 0.0,
      currency: json['currency']?.toString() ?? 'INR',
      capturedAt: json['captured_at'] != null
          ? DateTime.tryParse(json['captured_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      razorpayOrderId: json['razorpay_order_id']?.toString(),
      gatewayNotes: json['gateway_notes'],
      capturedEmail: json['captured_email']?.toString(),
      capturedPhone: json['captured_phone']?.toString(),
    );
  }
}

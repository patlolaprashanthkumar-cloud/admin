import 'dart:developer' as developer;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../../../../core/constants/app_colors.dart';
import '../../domain/models/fee_payment_request.dart';
import '../providers/payments_provider.dart';
import '../services/razorpay_checkout_service.dart';

class PaymentRequestCheckoutSheet extends ConsumerStatefulWidget {
  final FeePaymentRequest request;

  const PaymentRequestCheckoutSheet({super.key, required this.request});

  static Future<void> show(BuildContext context, FeePaymentRequest request) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => PaymentRequestCheckoutSheet(request: request),
    );
  }

  @override
  ConsumerState<PaymentRequestCheckoutSheet> createState() =>
      _PaymentRequestCheckoutSheetState();
}

class _PaymentRequestCheckoutSheetState
    extends ConsumerState<PaymentRequestCheckoutSheet> {
  final _amountController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final _razorpayService = RazorpayCheckoutService();
  bool _isProcessing = false;
  String? _errorMessage;
  String? _activeOrderId;
  String? _activeReservationId;
  int _checkoutAttemptCounter = 0;
  double _activeAmountToPay = 0.0;

  @override
  void initState() {
    super.initState();
    // Default amount to remaining balance
    _amountController.text =
        widget.request.remainingAmount.toStringAsFixed(0);
    _razorpayService.initialize(
      onSuccess: _onRazorpaySuccess,
      onFailure: _onRazorpayFailure,
      onWallet: _onRazorpayWallet,
    );
  }

  @override
  void dispose() {
    _razorpayService.dispose();
    _amountController.dispose();
    if (_activeReservationId != null) {
      final resId = _activeReservationId!;
      final ordId = _activeOrderId;
      ref
          .read(paymentsRepositoryProvider)
          .cancelCheckoutReservation(
            reservationId: resId,
            orderId: ordId,
          )
          .catchError((_) => <String, dynamic>{});
    }
    super.dispose();
  }

  double get _payableAmount {
    if (!widget.request.isFlexible) {
      return widget.request.remainingAmount;
    }
    return double.tryParse(_amountController.text.trim()) ?? 0.0;
  }

  Future<void> _initiateCheckout() async {
    if (widget.request.isFlexible && !_formKey.currentState!.validate()) return;

    final amountToPay = _payableAmount;
    if (amountToPay <= 0 || amountToPay > widget.request.remainingAmount) {
      setState(() {
        _errorMessage =
            'Payment amount must be between ₹1 and ₹${widget.request.remainingAmount.toStringAsFixed(0)}.';
      });
      return;
    }

    if (widget.request.isFlexible && widget.request.minFlexibleAmount != null) {
      if (amountToPay < widget.request.minFlexibleAmount!) {
        setState(() {
          _errorMessage =
              'Minimum installment amount is ₹${widget.request.minFlexibleAmount!.toStringAsFixed(0)}.';
        });
        return;
      }
    }

    final currentAttempt = ++_checkoutAttemptCounter;

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
      _activeAmountToPay = amountToPay;
    });

    final paymentsNotifier =
        ref.read(studentPaymentsNotifierProvider.notifier);

    // If an existing unfulfilled reservation was pending from a previous attempt on this sheet,
    // safely release it first before creating a fresh one.
    if (_activeReservationId != null) {
      final oldResId = _activeReservationId!;
      final oldOrdId = _activeOrderId;
      _activeReservationId = null;
      _activeOrderId = null;
      try {
        await paymentsNotifier.cancelCheckoutReservation(
          reservationId: oldResId,
          orderId: oldOrdId,
        );
      } catch (err) {
        developer.log('Prior reservation cleanup error (handled): $err');
      }
    }

    try {
      // Step 1: Create Order via Edge Function `create-razorpay-order`
      final orderData = await paymentsNotifier.createCheckoutOrder(
        paymentRequestId: widget.request.id,
        amount: amountToPay,
      );

      // Guard against old/interleaved checkout attempts
      if (currentAttempt != _checkoutAttemptCounter) return;

      final orderId = orderData['orderId']?.toString();
      final reservationId = orderData['reservationId']?.toString();
      final keyId = orderData['keyId']?.toString();
      final amountPaise = (orderData['amountPaise'] as num?)?.toInt() ??
          (amountToPay * 100).toInt();
      final studentName =
          orderData['studentName']?.toString() ?? 'Student';
      final studentEmail = orderData['studentEmail']?.toString();
      final studentPhone = orderData['studentPhone']?.toString();

      if (orderId == null || orderId.isEmpty || keyId == null || keyId.isEmpty) {
        throw Exception('Failed to initialize gateway order.');
      }

      _activeOrderId = orderId;
      _activeReservationId = reservationId;

      if (!mounted) return;

      // Step 2: Open official native Razorpay Checkout Sheet
      _razorpayService.openCheckout(
        keyId: keyId,
        orderId: orderId,
        amountPaise: amountPaise,
        studentName: studentName,
        studentEmail: studentEmail,
        studentPhone: studentPhone,
        courseTitle: widget.request.courseTitle,
      );
    } catch (e, stack) {
      _razorpayService.resetActiveState();
      developer.log(
        'Checkout initiation error: $e',
        name: 'PaymentRequestCheckoutSheet',
        error: e,
        stackTrace: stack,
      );
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _onRazorpaySuccess(PaymentSuccessResponse response) async {
    _activeReservationId = null;
    _activeOrderId = null;
    if (!mounted) return;
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final paymentsNotifier =
          ref.read(studentPaymentsNotifierProvider.notifier);

      // Verify payment with real cryptographic signature from Razorpay
      final verifyResult = await paymentsNotifier.verifyCheckoutPayment(
        orderId: response.orderId ?? _activeOrderId ?? '',
        paymentId: response.paymentId ?? '',
        signature: response.signature ?? '',
        paymentRequestId: widget.request.id,
      );

      if (!mounted) return;
      Navigator.pop(context); // Close checkout sheet

      // Show comprehensive success acknowledgment
      final receiptNo =
          verifyResult['receipt_number'] ?? 'REC-${response.paymentId}';
      final retainedTuition = (verifyResult['retained_tuition'] as num?)?.toDouble() ??
          _activeAmountToPay;
      final excessRefund =
          (verifyResult['excess_refund'] as num?)?.toDouble() ?? 0.0;

      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.check_circle, color: AppColors.success, size: 24),
              SizedBox(width: 8),
              Text('Payment Successful'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Fee payment of ₹${_activeAmountToPay.toStringAsFixed(2)} has been recorded and verified.',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Text('Receipt No: $receiptNo',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              Text('Payment ID: ${response.paymentId}',
                  style: const TextStyle(
                      fontFamily: 'monospace', fontSize: 11, color: Colors.grey)),
              Text('Retained Tuition: ₹${retainedTuition.toStringAsFixed(2)}',
                  style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.successSoft,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: AppColors.success.withValues(alpha: 0.3)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.check_circle_rounded,
                        color: AppColors.success, size: 16),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Invoice marked as PAID. Official receipt issued & admin notified.',
                        style: TextStyle(
                            fontSize: 11,
                            color: AppColors.success,
                            fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
              if (excessRefund > 0) ...[
                const SizedBox(height: 8),
                Text(
                  'Excess Refund Due: ₹${excessRefund.toStringAsFixed(2)}',
                  style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.terracotta,
                      fontWeight: FontWeight.w700),
                ),
                const Text(
                  'The excess over the agreed course fee will be credited back by the accounts office.',
                  style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                ),
              ],
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primaryNavy),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Payment verification error: $e';
      });
    }
  }

  void _onRazorpayFailure(PaymentFailureResponse response) {
    _razorpayService.resetActiveState();
    final failedOrderId = _activeOrderId;
    final failedReservationId = _activeReservationId;

    // Reset active checkout references so subsequent Pay Now clicks create a fresh reservation
    _activeOrderId = null;
    _activeReservationId = null;

    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      _errorMessage = response.code == Razorpay.PAYMENT_CANCELLED
          ? 'Payment was cancelled. You can tap Pay with Razorpay to try again.'
          : 'Payment failed (Code ${response.code}): ${response.message ?? "Transaction declined"}';
    });

    // Release held reservation in background
    if (failedReservationId != null && failedReservationId.isNotEmpty) {
      ref
          .read(studentPaymentsNotifierProvider.notifier)
          .cancelCheckoutReservation(
            reservationId: failedReservationId,
            orderId: failedOrderId,
          )
          .catchError((err) {
        developer.log(
          'Background reservation release error (handled): $err',
          name: 'PaymentRequestCheckoutSheet',
        );
        return <String, dynamic>{};
      });
    }
  }

  void _onRazorpayWallet(ExternalWalletResponse response) {
    developer.log('External wallet selected: ${response.walletName}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final req = widget.request;

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.45,
      maxChildSize: 0.90,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              // Sheet Drag Handle
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Title Header
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Course Fee Checkout',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: isDark ? AppColors.darkTextPrimary : AppColors.primaryNavy,
                          ),
                        ),
                        Text(
                          'Demand Note: ${req.requestNumber}',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),

              // Form & Details
              Expanded(
                child: Form(
                  key: _formKey,
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.all(20),
                    children: [
                      // Course Info Card
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppColors.darkSurfaceElevated
                              : AppColors.forestSoft.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.primaryNavy.withValues(alpha: 0.15),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              req.courseTitle ?? 'Enrolled Course Module',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _buildSummaryCell('Requested', '₹${req.amountRequested.toStringAsFixed(0)}'),
                                _buildSummaryCell('Paid So Far', '₹${req.totalPaidAmount.toStringAsFixed(0)}'),
                                _buildSummaryCell(
                                  'Outstanding',
                                  '₹${req.remainingAmount.toStringAsFixed(0)}',
                                  isHighlight: true,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Due Date & Mode Notice
                      Row(
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 15,
                            color: req.isOverdue ? AppColors.terracotta : AppColors.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Due Date: ${DateFormat('dd MMM yyyy').format(req.dueDate)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: req.isOverdue ? FontWeight.w800 : FontWeight.w600,
                              color: req.isOverdue ? AppColors.terracotta : AppColors.textSecondary,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.primaryNavy.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              req.isFlexible ? 'FLEXIBLE INSTALLMENTS' : 'EXACT PAYMENT',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),

                      // Amount Input
                      if (req.isFlexible) ...[
                        Text(
                          'Enter installment amount to pay today:',
                          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        if (req.minFlexibleAmount != null)
                          Text(
                            'Minimum installment: ₹${req.minFlexibleAmount!.toStringAsFixed(0)}',
                            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                          ),
                        const SizedBox(height: 8),
                        TextFormField(
                          controller: _amountController,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.currency_rupee),
                            labelText: 'Payment Amount (₹) *',
                            border: OutlineInputBorder(),
                          ),
                          validator: (val) {
                            if (val == null || val.trim().isEmpty) return 'Enter amount';
                            final parsed = double.tryParse(val.trim());
                            if (parsed == null || parsed <= 0) return 'Invalid amount';
                            if (parsed > req.remainingAmount) {
                              return 'Exceeds remaining ₹${req.remainingAmount.toStringAsFixed(0)}';
                            }
                            if (req.minFlexibleAmount != null && parsed < req.minFlexibleAmount!) {
                              return 'Minimum allowed is ₹${req.minFlexibleAmount!.toStringAsFixed(0)}';
                            }
                            return null;
                          },
                        ),
                      ] else ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: isDark ? AppColors.darkSurfaceElevated : Colors.grey.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.grey.withValues(alpha: 0.2)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Fixed Amount Due:',
                                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                              ),
                              Text(
                                '₹${req.remainingAmount.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 16,
                                  color: AppColors.primaryNavy,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (_errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _errorMessage!,
                          style: const TextStyle(color: AppColors.terracotta, fontSize: 12),
                        ),
                      ],

                      const SizedBox(height: 24),

                      // Razorpay Pay Button
                      FilledButton(
                        onPressed: _isProcessing ? null : _initiateCheckout,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primaryNavy,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: _isProcessing
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                              )
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.payment, size: 18),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Pay with Razorpay (₹${_payableAmount.toStringAsFixed(0)})',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSummaryCell(String title, String value, {bool isHighlight = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isHighlight ? FontWeight.w900 : FontWeight.w700,
            color: isHighlight ? AppColors.terracotta : AppColors.primaryNavy,
          ),
        ),
      ],
    );
  }
}

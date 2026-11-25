import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../domain/models/fee_payment_request.dart';
import '../providers/payments_provider.dart';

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
  bool _isProcessing = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    // Default amount to remaining balance
    _amountController.text =
        widget.request.remainingAmount.toStringAsFixed(0);
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  double get _payableAmount {
    return double.tryParse(_amountController.text.trim()) ?? 0.0;
  }

  Future<void> _initiateCheckout() async {
    if (!_formKey.currentState!.validate()) return;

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

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final paymentsNotifier =
          ref.read(studentPaymentsNotifierProvider.notifier);

      // Step 1: Create Order via Edge Function `create-razorpay-order`
      final orderData = await paymentsNotifier.createCheckoutOrder(
        paymentRequestId: widget.request.id,
        amount: amountToPay,
      );

      final orderId = orderData['orderId']?.toString();
      if (orderId == null || orderId.isEmpty) {
        throw Exception('Failed to initialize gateway order.');
      }

      if (!mounted) return;

      // Step 2: Show Institutional Payment Gateway Confirmation
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Razorpay Secure Checkout'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Order ID: $orderId'),
              const SizedBox(height: 8),
              Text('Course: ${widget.request.courseTitle ?? "Tuition Fee"}'),
              const SizedBox(height: 8),
              Text(
                'Amount to Pay: ₹${amountToPay.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              const SizedBox(height: 12),
              const Text(
                'Simulate payment capture or complete gateway checkout?',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.primaryNavy),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm & Pay'),
            ),
          ],
        ),
      );

      if (confirmed != true) {
        setState(() => _isProcessing = false);
        return;
      }

      // Step 3: Verify Payment via Edge Function `verify-razorpay-payment`
      final simulatedPaymentId = 'pay_${DateTime.now().millisecondsSinceEpoch}';
      const simulatedSignature = 'sig_gateway_verified';

      await paymentsNotifier.verifyCheckoutPayment(
        orderId: orderId,
        paymentId: simulatedPaymentId,
        signature: simulatedSignature,
        paymentRequestId: widget.request.id,
      );

      if (!mounted) return;

      Navigator.pop(context); // Close checkout sheet
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Payment of ₹${amountToPay.toStringAsFixed(2)} completed successfully!',
          ),
          backgroundColor: AppColors.primaryNavy,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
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

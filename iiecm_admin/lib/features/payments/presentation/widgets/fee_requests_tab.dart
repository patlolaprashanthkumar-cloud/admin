import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/widgets/app_card.dart';
import '../../domain/models/fee_payment_request.dart';
import '../providers/payment_providers.dart';
import 'create_fee_request_sheet.dart';

class FeeRequestsTab extends ConsumerStatefulWidget {
  const FeeRequestsTab({super.key});

  @override
  ConsumerState<FeeRequestsTab> createState() => _FeeRequestsTabState();
}

class _FeeRequestsTabState extends ConsumerState<FeeRequestsTab> {
  String _selectedStatus = 'all';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final requestsAsync = ref.watch(allFeePaymentRequestsProvider);

    return RefreshIndicator(
      color: AppColors.primaryForest,
      onRefresh: () async {
        ref.invalidate(allFeePaymentRequestsProvider);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Bar with "Send Invoice" action
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Payment Invoices & Demands',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: isDark ? AppColors.darkTextPrimary : AppColors.primaryForest,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Official payment invoices sent to students for tuition payment',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                FilledButton.icon(
                  onPressed: () => CreateFeeRequestSheet.show(context),
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const Text('Send Invoice'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryForest,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Status Filter Chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildFilterChip('All Invoices', 'all'),
                  const SizedBox(width: 8),
                  _buildFilterChip('Pending', 'pending'),
                  const SizedBox(width: 8),
                  _buildFilterChip('Partially Paid', 'partially_paid'),
                  const SizedBox(width: 8),
                  _buildFilterChip('Paid', 'completed'),
                  const SizedBox(width: 8),
                  _buildFilterChip('Cancelled', 'cancelled'),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Requests List
            requestsAsync.when(
              loading: () => const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: CircularProgressIndicator(),
                ),
              ),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Column(
                    children: [
                      const Icon(Icons.error_outline, size: 40, color: AppColors.accentTerracotta),
                      const SizedBox(height: 8),
                      Text('Failed to load requests: $err'),
                    ],
                  ),
                ),
              ),
              data: (requests) {
                final filtered = _selectedStatus == 'all'
                    ? requests
                    : requests.where((r) {
                        final s = r.status.toLowerCase();
                        if (_selectedStatus == 'completed') {
                          return s == 'completed' || s == 'fulfilled' || s == 'paid';
                        }
                        return s == _selectedStatus;
                      }).toList();

                if (filtered.isEmpty) {
                  return AppCard(
                    padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.receipt_outlined,
                            size: 48,
                            color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No Fee Requests Found',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _selectedStatus == 'all'
                                ? 'No student fee requests have been issued yet.'
                                : 'No fee requests match the selected status filter.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filtered.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final req = filtered[index];
                    return _buildRequestCard(context, req, isDark, theme);
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(String label, String statusKey) {
    final isSelected = _selectedStatus == statusKey;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (selected) {
        if (selected) {
          setState(() => _selectedStatus = statusKey);
        }
      },
      selectedColor: AppColors.primaryForest.withValues(alpha: 0.15),
      labelStyle: TextStyle(
        color: isSelected ? AppColors.primaryForest : null,
        fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
        fontSize: 12,
      ),
    );
  }

  Widget _buildRequestCard(
    BuildContext context,
    FeePaymentRequest req,
    bool isDark,
    ThemeData theme,
  ) {
    Color statusBgColor;
    Color statusTextColor;
    String displayStatusText;
    switch (req.status.toLowerCase()) {
      case 'completed':
      case 'fulfilled':
      case 'paid':
        statusBgColor = AppColors.primaryForest.withValues(alpha: 0.12);
        statusTextColor = AppColors.primaryForest;
        displayStatusText = 'PAID';
        break;
      case 'pending':
        statusBgColor = Colors.orange.withValues(alpha: 0.15);
        statusTextColor = Colors.orange.shade800;
        displayStatusText = 'PENDING';
        break;
      case 'partially_paid':
        statusBgColor = Colors.blue.withValues(alpha: 0.15);
        statusTextColor = Colors.blue.shade800;
        displayStatusText = 'PARTIALLY PAID';
        break;
      case 'cancelled':
        statusBgColor = AppColors.accentTerracotta.withValues(alpha: 0.15);
        statusTextColor = AppColors.accentTerracotta;
        displayStatusText = 'CANCELLED';
        break;
      default:
        statusBgColor = Colors.grey.withValues(alpha: 0.15);
        statusTextColor = Colors.grey.shade700;
        displayStatusText = req.status.replaceAll('_', ' ').toUpperCase();
    }

    final isActionable = req.status.toLowerCase() == 'pending' || req.status.toLowerCase() == 'partially_paid';

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      req.studentName ?? 'Student Request',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${req.studentCode != null ? "ID: ${req.studentCode} · " : ""}Invoice: ${req.requestNumber}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      req.courseTitle ?? 'Enrolled Course',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppColors.primaryForest,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: statusBgColor,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  displayStatusText,
                  style: TextStyle(
                    color: statusTextColor,
                    fontWeight: FontWeight.w800,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildMetaItem(
                'Requested',
                CurrencyFormatter.format(req.amountRequested),
                fontWeight: FontWeight.w700,
              ),
              _buildMetaItem(
                'Paid',
                CurrencyFormatter.format(req.totalPaidAmount),
                color: AppColors.primaryForest,
                fontWeight: FontWeight.w700,
              ),
              _buildMetaItem(
                'Remaining',
                CurrencyFormatter.format(req.remainingAmount),
                color: req.remainingAmount > 0 ? AppColors.accentTerracotta : AppColors.primaryForest,
                fontWeight: FontWeight.w800,
              ),
              _buildMetaItem(
                'Mode',
                req.amountMode.toUpperCase(),
                fontSize: 11,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.event_outlined, size: 14, color: AppColors.textSecondary),
                  const SizedBox(width: 4),
                  Text(
                    'Due: ${DateFormat('dd MMM yyyy').format(req.dueDate)}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: req.isOverdue ? AppColors.accentTerracotta : (isDark ? AppColors.darkTextSecondary : AppColors.textSecondary),
                      fontWeight: req.isOverdue ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
              if (isActionable)
                TextButton.icon(
                  onPressed: () => _confirmCancelRequest(context, req),
                  icon: const Icon(Icons.cancel_outlined, size: 14, color: AppColors.accentTerracotta),
                  label: const Text(
                    'Cancel Request',
                    style: TextStyle(color: AppColors.accentTerracotta, fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
          if (req.notes != null && req.notes!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : AppColors.warmCream,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'Note: ${req.notes}',
                style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetaItem(
    String label,
    String value, {
    Color? color,
    FontWeight fontWeight = FontWeight.w600,
    double fontSize = 13,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 10.5, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: fontWeight,
            color: color,
          ),
        ),
      ],
    );
  }

  Future<void> _confirmCancelRequest(BuildContext context, FeePaymentRequest req) async {
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Payment Request'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Are you sure you want to cancel this payment request for ${req.studentName}?'),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              decoration: const InputDecoration(
                labelText: 'Cancellation Reason',
                hintText: 'e.g., Requested offline cash instead / Administrative fee revised',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Active'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.accentTerracotta),
            onPressed: () {
              if (reasonController.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Confirm Cancellation'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final success = await ref.read(paymentActionsProvider.notifier).cancelFeePaymentRequest(
            requestId: req.id,
            cancellationReason: reasonController.text.trim(),
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(success ? 'Payment request cancelled.' : 'Failed to cancel payment request.'),
            backgroundColor: success ? AppColors.primaryForest : AppColors.accentTerracotta,
          ),
        );
      }
    }
  }
}

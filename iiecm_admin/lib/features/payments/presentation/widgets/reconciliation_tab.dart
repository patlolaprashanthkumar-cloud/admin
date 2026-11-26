import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/widgets/app_card.dart';
import '../../domain/models/pending_refund_exception.dart';
import '../../domain/models/unmatched_gateway_capture.dart';
import '../providers/payment_providers.dart';

class ReconciliationTab extends ConsumerWidget {
  const ReconciliationTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final unmatchedAsync = ref.watch(unmatchedCapturesProvider);
    final refundsAsync = ref.watch(pendingRefundExceptionsProvider);

    return RefreshIndicator(
      color: AppColors.primaryForest,
      onRefresh: () async {
        ref.invalidate(unmatchedCapturesProvider);
        ref.invalidate(pendingRefundExceptionsProvider);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Section 1: Unmatched Gateway Captures
            _buildSectionHeader(
              context,
              title: 'Unmatched Gateway Captures',
              subtitle: 'Gateway transactions captured without an active student reservation',
              icon: Icons.warning_amber_rounded,
              iconColor: Colors.orange.shade800,
              isDark: isDark,
            ),
            const SizedBox(height: 12),

            unmatchedAsync.when(
              loading: () => const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: CircularProgressIndicator(),
                ),
              ),
              error: (err, _) => AppCard(
                padding: const EdgeInsets.all(16),
                child: Text('Error loading unmatched captures: $err'),
              ),
              data: (captures) {
                if (captures.isEmpty) {
                  return AppCard(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Column(
                        children: [
                          const Icon(Icons.check_circle_outline, size: 40, color: AppColors.primaryForest),
                          const SizedBox(height: 8),
                          Text(
                            'All Gateway Captures Reconciled',
                            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'No unmatched or orphaned gateway captures currently require administrative action.',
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
                  itemCount: captures.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final capture = captures[index];
                    return _buildUnmatchedCaptureCard(context, ref, capture, isDark, theme);
                  },
                );
              },
            ),

            const SizedBox(height: 28),

            // Section 2: Pending Refund Exceptions
            _buildSectionHeader(
              context,
              title: 'Pending Refund Exceptions',
              subtitle: 'Excess payment refunds requiring manual gateway follow-up',
              icon: Icons.assignment_late_outlined,
              iconColor: AppColors.accentTerracotta,
              isDark: isDark,
            ),
            const SizedBox(height: 12),

            refundsAsync.when(
              loading: () => const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: CircularProgressIndicator(),
                ),
              ),
              error: (err, _) => AppCard(
                padding: const EdgeInsets.all(16),
                child: Text('Error loading refund exceptions: $err'),
              ),
              data: (refunds) {
                if (refunds.isEmpty) {
                  return AppCard(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Column(
                        children: [
                          const Icon(Icons.verified_outlined, size: 40, color: AppColors.primaryForest),
                          const SizedBox(height: 8),
                          Text(
                            'No Pending Refund Exceptions',
                            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'All overpayment and refund operations have been settled or completed automatically.',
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
                  itemCount: refunds.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final refEx = refunds[index];
                    return _buildRefundExceptionCard(context, refEx, isDark, theme);
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(
    BuildContext context, {
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required bool isDark,
  }) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: iconColor, size: 24),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: isDark ? AppColors.darkTextPrimary : AppColors.primaryForest,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUnmatchedCaptureCard(
    BuildContext context,
    WidgetRef ref,
    UnmatchedGatewayCapture capture,
    bool isDark,
    ThemeData theme,
  ) {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Capture: ${capture.razorpayPaymentId.isNotEmpty ? capture.razorpayPaymentId : capture.paymentId.substring(0, 8)}',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'UNMATCHED LIABILITY',
                  style: TextStyle(
                    color: Colors.orange.shade800,
                    fontWeight: FontWeight.w800,
                    fontSize: 10,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Amount: ${CurrencyFormatter.format(capture.amount)}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.accentTerracotta),
              ),
              Text(
                DateFormat('dd MMM yyyy, HH:mm').format(capture.capturedAt),
                style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Liability: ${CurrencyFormatter.format(capture.amount)} held in institutional suspense account.',
            style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic),
          ),
          const Divider(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: () => _openReconcileDialog(context, ref, capture),
              icon: const Icon(Icons.assignment_turned_in_outlined, size: 14),
              label: const Text('Reconcile to Student Enrollment'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primaryForest,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRefundExceptionCard(
    BuildContext context,
    PendingRefundException refEx,
    bool isDark,
    ThemeData theme,
  ) {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                refEx.studentName ?? 'Student Refund',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.accentTerracotta.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  refEx.status.replaceAll('_', ' ').toUpperCase(),
                  style: const TextStyle(
                    color: AppColors.accentTerracotta,
                    fontWeight: FontWeight.w800,
                    fontSize: 10,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Refund Amount: ${CurrencyFormatter.format(refEx.refundAmount)}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.accentTerracotta),
              ),
              Text(
                'Type: ${refEx.refundType.replaceAll('_', ' ').toUpperCase()}',
                style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
              ),
            ],
          ),
          if (refEx.gatewayErrorDescription != null || refEx.gatewayErrorCode != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : AppColors.warmCream,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'Gateway Response: ${refEx.gatewayErrorDescription ?? refEx.gatewayErrorCode}',
                style: const TextStyle(fontSize: 11, color: AppColors.accentTerracotta),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openReconcileDialog(
    BuildContext context,
    WidgetRef ref,
    UnmatchedGatewayCapture capture,
  ) async {
    final formKey = GlobalKey<FormState>();
    String? selectedStudentId;
    Map<String, dynamic>? selectedStudent;
    String? selectedEnrollmentId;

    String evidenceTier = 'primary_bank_settlement';
    final utrController = TextEditingController();
    final docUrlController = TextEditingController();
    final justController = TextEditingController();

    final students = await ref.read(studentsWithEnrollmentsProvider.future);

    if (!context.mounted) return;

    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final courses = (selectedStudent?['courses'] as List<dynamic>?) ?? [];

            return AlertDialog(
              title: const Text('Reconcile Unmatched Gateway Capture'),
              content: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Match payment ${CurrencyFormatter.format(capture.amount)} to the verified student:',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 12),

                      // Select Student
                      DropdownButtonFormField<String>(
                        initialValue: selectedStudentId,
                        decoration: const InputDecoration(
                          labelText: 'Select Student *',
                          border: OutlineInputBorder(),
                        ),
                        items: students.map((s) {
                          return DropdownMenuItem<String>(
                            value: s['id'].toString(),
                            child: Text('${s['full_name']} (${s['student_id']})'),
                          );
                        }).toList(),
                        onChanged: (val) {
                          setDialogState(() {
                            selectedStudentId = val;
                            selectedStudent = students.firstWhere((s) => s['id'].toString() == val);
                            final cList = (selectedStudent?['courses'] as List<dynamic>?) ?? [];
                            selectedEnrollmentId = cList.isNotEmpty ? cList.first['enrollment_id']?.toString() : null;
                          });
                        },
                        validator: (val) => val == null ? 'Please select a student' : null,
                      ),
                      const SizedBox(height: 12),

                      // Select Enrollment
                      if (courses.isNotEmpty)
                        DropdownButtonFormField<String>(
                          initialValue: selectedEnrollmentId,
                          decoration: const InputDecoration(
                            labelText: 'Enrollment / Course',
                            border: OutlineInputBorder(),
                          ),
                          items: courses.map((c) {
                            final cMap = c as Map<String, dynamic>;
                            return DropdownMenuItem<String>(
                              value: cMap['enrollment_id']?.toString(),
                              child: Text(cMap['title']?.toString() ?? 'Course'),
                            );
                          }).toList(),
                          onChanged: (val) {
                            setDialogState(() => selectedEnrollmentId = val);
                          },
                        ),
                      const SizedBox(height: 12),

                      // Evidence Tier
                      DropdownButtonFormField<String>(
                        initialValue: evidenceTier,
                        decoration: const InputDecoration(
                          labelText: 'Evidence Tier *',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'primary_bank_settlement', child: Text('Primary Bank Settlement')),
                          DropdownMenuItem(value: 'external_bank_proof', child: Text('External Bank Proof (UTR)')),
                          DropdownMenuItem(value: 'gateway_dispute_resolution', child: Text('Gateway Dispute Resolution')),
                        ],
                        onChanged: (val) {
                          if (val != null) setDialogState(() => evidenceTier = val);
                        },
                      ),
                      const SizedBox(height: 12),

                      // Evidence Reference (UTR)
                      TextFormField(
                        controller: utrController,
                        decoration: const InputDecoration(
                          labelText: 'Evidence Reference / UTR *',
                          hintText: 'e.g. UTR-20261126-0001',
                          border: OutlineInputBorder(),
                        ),
                        validator: (val) {
                          if (val == null || val.trim().length < 5) {
                            return 'Enter a valid reference (min 5 chars)';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),

                      // Document URL
                      TextFormField(
                        controller: docUrlController,
                        decoration: const InputDecoration(
                          labelText: 'Document URL (Optional)',
                          hintText: 'https://...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Justification
                      TextFormField(
                        controller: justController,
                        decoration: const InputDecoration(
                          labelText: 'Administrative Justification *',
                          hintText: 'Reason for assigning orphaned capture (min 10 chars)',
                          border: OutlineInputBorder(),
                        ),
                        maxLines: 2,
                        validator: (val) {
                          if (val == null || val.trim().length < 10) {
                            return 'Justification must be at least 10 characters';
                          }
                          return null;
                        },
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryForest),
                  onPressed: () async {
                    if (!formKey.currentState!.validate()) return;
                    Navigator.pop(ctx);

                    final success = await ref.read(paymentActionsProvider.notifier).reconcileUnmatchedGatewayPayment(
                          paymentId: capture.paymentId,
                          studentId: selectedStudentId!,
                          enrollmentId: selectedEnrollmentId,
                          evidenceTier: evidenceTier,
                          evidenceReference: utrController.text.trim(),
                          evidenceDocumentUrl: docUrlController.text.trim().isEmpty ? null : docUrlController.text.trim(),
                          justification: justController.text.trim(),
                        );

                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(success ? 'Payment reconciled successfully!' : 'Reconciliation failed.'),
                          backgroundColor: success ? AppColors.primaryForest : AppColors.accentTerracotta,
                        ),
                      );
                    }
                  },
                  child: const Text('Confirm Reconciliation'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../providers/payment_providers.dart';

class CreateFeeRequestSheet extends ConsumerStatefulWidget {
  final String? initialStudentId;

  const CreateFeeRequestSheet({super.key, this.initialStudentId});

  static Future<void> show(BuildContext context, {String? initialStudentId}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => CreateFeeRequestSheet(initialStudentId: initialStudentId),
    );
  }

  @override
  ConsumerState<CreateFeeRequestSheet> createState() => _CreateFeeRequestSheetState();
}

class _CreateFeeRequestSheetState extends ConsumerState<CreateFeeRequestSheet> {
  final _formKey = GlobalKey<FormState>();

  Map<String, dynamic>? _selectedStudent;
  Map<String, dynamic>? _selectedCourse;

  final _amountController = TextEditingController();
  final _minFlexibleAmountController = TextEditingController();
  final _notesController = TextEditingController();

  DateTime _dueDate = DateTime.now().add(const Duration(days: 14));
  String _amountMode = 'exact'; // 'exact' or 'flexible'

  @override
  void dispose() {
    _amountController.dispose();
    _minFlexibleAmountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _onStudentSelected(Map<String, dynamic> student) {
    setState(() {
      _selectedStudent = student;
      final courses = (student['courses'] as List<dynamic>?) ?? [];
      if (courses.isNotEmpty) {
        _selectedCourse = courses.first as Map<String, dynamic>;
        final bal = ((_selectedCourse?['balance'] ?? _selectedCourse?['outstanding_balance'] ?? 0.0) as num).toDouble();
        if (bal > 0) {
          _amountController.text = bal.toStringAsFixed(0);
        }
      } else {
        _selectedCourse = null;
        _amountController.clear();
      }
    });
  }

  void _onCourseSelected(String? courseId) {
    if (courseId == null || _selectedStudent == null) return;
    final courses = (_selectedStudent!['courses'] as List<dynamic>?) ?? [];
    final matching = courses.where((c) => c is Map && c['id'] == courseId);
    setState(() {
      _selectedCourse = matching.isNotEmpty ? matching.first as Map<String, dynamic> : null;
      final bal = ((_selectedCourse?['balance'] ?? _selectedCourse?['outstanding_balance'] ?? 0.0) as num).toDouble();
      if (bal > 0) {
        _amountController.text = bal.toStringAsFixed(0);
      }
    });
  }

  Future<void> _submitRequest() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedCourse == null || _selectedCourse!['enrollment_id'] == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select an active course enrollment.'),
          backgroundColor: AppColors.accentTerracotta,
        ),
      );
      return;
    }

    final amount = double.tryParse(_amountController.text.trim()) ?? 0.0;
    final outstanding = ((_selectedCourse?['balance'] ?? _selectedCourse?['outstanding_balance'] ?? 0.0) as num).toDouble();
    if (amount <= 0 || amount > outstanding) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Requested amount must be between 1 and ${CurrencyFormatter.format(outstanding)}.'),
          backgroundColor: AppColors.accentTerracotta,
        ),
      );
      return;
    }

    double? minFlex;
    if (_amountMode == 'flexible') {
      minFlex = double.tryParse(_minFlexibleAmountController.text.trim());
      if (minFlex == null || minFlex <= 0 || minFlex > amount) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Minimum flexible amount must be positive and not exceed total requested amount.'),
            backgroundColor: AppColors.accentTerracotta,
          ),
        );
        return;
      }
    }

    final enrollmentId = _selectedCourse!['enrollment_id'].toString();

    final success = await ref.read(paymentActionsProvider.notifier).createFeePaymentRequest(
          enrollmentId: enrollmentId,
          amountRequested: amount,
          dueDate: _dueDate,
          amountMode: _amountMode,
          minFlexibleAmount: minFlex,
          notes: _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
        );

    if (!mounted) return;

    if (success) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Payment invoice of ${CurrencyFormatter.format(amount)} sent to student. Student notified.'),
          backgroundColor: AppColors.primaryForest,
        ),
      );
    } else {
      final err = ref.read(paymentActionsProvider).errorMessage;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err ?? 'Failed to issue payment request.'),
          backgroundColor: AppColors.accentTerracotta,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final studentsAsync = ref.watch(studentsWithEnrollmentsProvider);
    final actionState = ref.watch(paymentActionsProvider);

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.warmCream,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              // Handle
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.4),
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
                    Text(
                      'Generate Student Invoice',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: isDark ? AppColors.darkTextPrimary : AppColors.primaryForest,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),

              // Form Content
              Expanded(
                child: Form(
                  key: _formKey,
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.all(20),
                    children: [
                      // 1. Student Selection
                      studentsAsync.when(
                        loading: () => const LinearProgressIndicator(),
                        error: (e, _) => Text('Error loading students: $e'),
                        data: (students) {
                          if (_selectedStudent == null && widget.initialStudentId != null) {
                            final matching = students.where((s) =>
                                s['id']?.toString() == widget.initialStudentId ||
                                s['student_id']?.toString() == widget.initialStudentId);
                            if (matching.isNotEmpty) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted && _selectedStudent == null) {
                                  _onStudentSelected(matching.first);
                                }
                              });
                            }
                          }
                          return DropdownButtonFormField<String>(
                            initialValue: _selectedStudent?['id']?.toString(),
                            decoration: const InputDecoration(
                              labelText: 'Select Student *',
                              prefixIcon: Icon(Icons.person_outline),
                              border: OutlineInputBorder(),
                            ),
                            items: students.map((s) {
                              final name = s['full_name'] ?? 'Unknown';
                              final sCode = s['student_id'] ?? '';
                              return DropdownMenuItem<String>(
                                value: s['id'].toString(),
                                child: Text('$name ($sCode)'),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val == null) return;
                              final s = students.firstWhere((st) => st['id'].toString() == val);
                              _onStudentSelected(s);
                            },
                            validator: (val) => val == null ? 'Please select a student' : null,
                          );
                        },
                      ),
                      const SizedBox(height: 16),

                      // 2. Course Enrollment Selection
                      if (_selectedStudent != null) ...[
                        DropdownButtonFormField<String>(
                          initialValue: _selectedCourse?['id']?.toString(),
                          decoration: const InputDecoration(
                            labelText: 'Select Enrolled Course *',
                            prefixIcon: Icon(Icons.school_outlined),
                            border: OutlineInputBorder(),
                          ),
                          items: ((_selectedStudent!['courses'] as List<dynamic>?) ?? []).map((c) {
                            final cMap = c as Map<String, dynamic>;
                            final agreedFee = ((cMap['agreed_fee'] ?? cMap['fee'] ?? 0.0) as num).toDouble();
                            return DropdownMenuItem<String>(
                              value: cMap['id'].toString(),
                              child: Text('${cMap['title']} (Fee: ${CurrencyFormatter.format(agreedFee)})'),
                            );
                          }).toList(),
                          onChanged: _onCourseSelected,
                          validator: (val) => val == null ? 'Please select a course' : null,
                        ),
                        const SizedBox(height: 12),

                        // Balance Telemetry
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.terracottaSoft.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.accentTerracotta.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _buildTelemetryItem(
                                'Agreed Fee',
                                CurrencyFormatter.format(
                                  ((_selectedCourse?['agreed_fee'] ?? _selectedCourse?['fee'] ?? 0.0) as num).toDouble(),
                                ),
                              ),
                              _buildTelemetryItem(
                                'Paid Amount',
                                CurrencyFormatter.format(
                                  ((_selectedCourse?['paid'] ?? _selectedCourse?['paid_amount'] ?? 0.0) as num).toDouble(),
                                ),
                                color: AppColors.primaryForest,
                              ),
                              _buildTelemetryItem(
                                'Outstanding',
                                CurrencyFormatter.format(
                                  ((_selectedCourse?['balance'] ?? _selectedCourse?['outstanding_balance'] ?? 0.0) as num).toDouble(),
                                ),
                                color: AppColors.accentTerracotta,
                                isBold: true,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // 3. Amount Mode (Exact vs Flexible)
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment<String>(
                            value: 'exact',
                            label: Text('Exact Amount'),
                            icon: Icon(Icons.lock_outline, size: 16),
                          ),
                          ButtonSegment<String>(
                            value: 'flexible',
                            label: Text('Flexible / Partial'),
                            icon: Icon(Icons.tune, size: 16),
                          ),
                        ],
                        selected: {_amountMode},
                        onSelectionChanged: (newSelection) {
                          setState(() {
                            _amountMode = newSelection.first;
                          });
                        },
                      ),
                      const SizedBox(height: 16),

                      // 4. Requested Amount
                      TextFormField(
                        controller: _amountController,
                        decoration: const InputDecoration(
                          labelText: 'Requested Amount (₹) *',
                          prefixIcon: Icon(Icons.currency_rupee),
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) return 'Enter amount';
                          final numVal = double.tryParse(val.trim());
                          if (numVal == null || numVal <= 0) return 'Enter a valid amount';
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),

                      // If Flexible: Minimum partial payment amount
                      if (_amountMode == 'flexible') ...[
                        TextFormField(
                          controller: _minFlexibleAmountController,
                          decoration: const InputDecoration(
                            labelText: 'Minimum Installment / Partial Amount (₹) *',
                            prefixIcon: Icon(Icons.payments_outlined),
                            helperText: 'Minimum amount student can pay in one installment',
                            border: OutlineInputBorder(),
                          ),
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          validator: (val) {
                            if (_amountMode == 'flexible') {
                              if (val == null || val.trim().isEmpty) return 'Enter minimum amount';
                              final numVal = double.tryParse(val.trim());
                              if (numVal == null || numVal <= 0) return 'Must be greater than 0';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 16),
                      ],

                      // 5. Due Date Picker
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.calendar_today, color: AppColors.primaryForest),
                        title: const Text('Payment Due Date', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        subtitle: Text(
                          DateFormat('EEEE, dd MMMM yyyy').format(_dueDate),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        trailing: OutlinedButton(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _dueDate,
                              firstDate: DateTime.now(),
                              lastDate: DateTime.now().add(const Duration(days: 365)),
                            );
                            if (picked != null) {
                              setState(() => _dueDate = picked);
                            }
                          },
                          child: const Text('Change'),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 6. Notes / Memo
                      TextFormField(
                        controller: _notesController,
                        decoration: const InputDecoration(
                          labelText: 'Administrative Notes / Reason (Optional)',
                          hintText: 'e.g. Second installment for Semester 1 tuition',
                          prefixIcon: Icon(Icons.note_alt_outlined),
                          border: OutlineInputBorder(),
                        ),
                        maxLines: 2,
                      ),
                      const SizedBox(height: 24),

                      // Submit Button
                      FilledButton(
                        onPressed: actionState.isLoading ? null : _submitRequest,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primaryForest,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        child: actionState.isLoading
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.send_rounded, size: 16, color: Colors.white),
                                  SizedBox(width: 8),
                                  Text(
                                    'Generate & Send Invoice',
                                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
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

  Widget _buildTelemetryItem(String label, String value, {Color? color, bool isBold = false}) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}

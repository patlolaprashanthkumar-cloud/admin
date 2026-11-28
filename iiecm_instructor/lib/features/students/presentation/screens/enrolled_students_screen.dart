import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/loading_view.dart';
import '../../../../core/widgets/empty_state_view.dart';
import '../../domain/models/enrolled_student_model.dart';
import '../providers/instructor_students_provider.dart';

class EnrolledStudentsScreen extends ConsumerStatefulWidget {
  const EnrolledStudentsScreen({super.key});

  @override
  ConsumerState<EnrolledStudentsScreen> createState() => _EnrolledStudentsScreenState();
}

class _EnrolledStudentsScreenState extends ConsumerState<EnrolledStudentsScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  String? _selectedCourseFilter;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final studentsAsync = ref.watch(enrolledStudentsProvider);

    return Scaffold(
      backgroundColor: AppColors.warmOffWhite,
      appBar: AppBar(
        title: const Text('Enrolled Students Directory'),
      ),
      body: Column(
        children: [
          // Search & Filter header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            color: AppColors.white,
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search by student name, code, or email...',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          setState(() {
                            _searchController.clear();
                            _searchQuery = '';
                          });
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              onChanged: (val) {
                setState(() {
                  _searchQuery = val.trim().toLowerCase();
                });
              },
            ),
          ),
          const Divider(height: 1),

          // Students List
          Expanded(
            child: studentsAsync.when(
              loading: () => const LoadingView(message: 'Loading enrolled students for your assigned courses...'),
              error: (err, _) => Center(child: Text('Error loading students: $err')),
              data: (allStudents) {
                // Extract unique courses for filtering
                final Map<String, String> courseOptions = {};
                for (final s in allStudents) {
                  if (s.courseId.isNotEmpty) {
                    courseOptions[s.courseId] = s.courseTitle;
                  }
                }

                final filtered = allStudents.where((s) {
                  if (_selectedCourseFilter != null && s.courseId != _selectedCourseFilter) {
                    return false;
                  }
                  if (_searchQuery.isEmpty) return true;
                  return s.fullName.toLowerCase().contains(_searchQuery) ||
                      s.email.toLowerCase().contains(_searchQuery) ||
                      s.studentCode.toLowerCase().contains(_searchQuery) ||
                      s.courseTitle.toLowerCase().contains(_searchQuery) ||
                      (s.city != null && s.city!.toLowerCase().contains(_searchQuery));
                }).toList();

                if (allStudents.isEmpty) {
                  return const EmptyStateView(
                    icon: Icons.people_outline_rounded,
                    title: 'No Students Enrolled Yet',
                    message: 'Students who enroll in courses assigned to you will be listed here.',
                  );
                }

                return Column(
                  children: [
                    // Course Filter Chips if multiple courses exist
                    if (courseOptions.length > 1)
                      Container(
                        color: AppColors.white,
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: FilterChip(
                                  label: Text('All Courses (${allStudents.length})'),
                                  selected: _selectedCourseFilter == null,
                                  onSelected: (selected) {
                                    setState(() {
                                      _selectedCourseFilter = null;
                                    });
                                  },
                                  selectedColor: AppColors.primaryNavy.withValues(alpha: 0.12),
                                  checkmarkColor: AppColors.primaryNavy,
                                  labelStyle: TextStyle(
                                    fontSize: 12,
                                    fontWeight: _selectedCourseFilter == null ? FontWeight.w700 : FontWeight.w500,
                                    color: _selectedCourseFilter == null ? AppColors.primaryNavy : AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              ...courseOptions.entries.map((entry) {
                                final isSelected = _selectedCourseFilter == entry.key;
                                final count = allStudents.where((s) => s.courseId == entry.key).length;
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: FilterChip(
                                    label: Text('${entry.value} ($count)'),
                                    selected: isSelected,
                                    onSelected: (selected) {
                                      setState(() {
                                        _selectedCourseFilter = selected ? entry.key : null;
                                      });
                                    },
                                    selectedColor: AppColors.primaryNavy.withValues(alpha: 0.12),
                                    checkmarkColor: AppColors.primaryNavy,
                                    labelStyle: TextStyle(
                                      fontSize: 12,
                                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                      color: isSelected ? AppColors.primaryNavy : AppColors.textPrimary,
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      ),

                    Expanded(
                      child: filtered.isEmpty
                          ? EmptyStateView(
                              icon: Icons.search_off_rounded,
                              title: 'No Matching Students',
                              message: 'No student found matching "$_searchQuery".',
                            )
                          : RefreshIndicator(
                              onRefresh: () async => ref.invalidate(enrolledStudentsProvider),
                              child: ListView.builder(
                                padding: const EdgeInsets.all(20),
                                itemCount: filtered.length,
                                itemBuilder: (context, index) {
                                  final student = filtered[index];
                                  return _buildStudentCard(student);
                                },
                              ),
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStudentCard(EnrolledStudentModel student) {
    final enrollDate = DateFormat('dd MMM yyyy').format(student.enrolledAt);

    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      onTap: () => _showStudentDetailSheet(context, student),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primaryNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  student.studentCode,
                  style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryNavy,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.forestSoft,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  student.status.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: AppColors.forest,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          Text(
            student.fullName,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.primaryNavy,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Course: ${student.courseTitle} (${student.categoryName})',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.accentTerracotta,
            ),
          ),
          const SizedBox(height: 10),

          Row(
            children: [
              const Icon(Icons.email_outlined, size: 14, color: AppColors.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  student.email,
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ),
            ],
          ),
          if (student.phone.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.phone_outlined, size: 14, color: AppColors.textMuted),
                const SizedBox(width: 6),
                Text(
                  student.phone,
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ],
          const Divider(height: 20),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Enrolled on $enrollDate',
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (student.qualification != null && student.qualification!.isNotEmpty)
                    Text(
                      student.qualification!,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  if (student.city != null && student.city!.isNotEmpty)
                    Text(
                      '• ${student.city!}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showStudentDetailSheet(BuildContext context, EnrolledStudentModel student) {
    final enrollDate = DateFormat('dd MMM yyyy, hh:mm a').format(student.enrolledAt);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              Row(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: AppColors.primaryNavy.withValues(alpha: 0.1),
                    child: Text(
                      student.fullName.isNotEmpty
                          ? student.fullName.substring(0, 1).toUpperCase()
                          : 'S',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryNavy,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          student.fullName,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryNavy,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.primaryNavy.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                student.studentCode,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primaryNavy,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.forestSoft,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                student.status.toUpperCase(),
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.forest,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const Divider(height: 1),
              const SizedBox(height: 16),

              _buildDetailRow(
                icon: Icons.school_rounded,
                title: 'Enrolled Course',
                value: student.courseTitle,
                subtitle: 'Category: ${student.categoryName}',
              ),
              const SizedBox(height: 14),

              _buildDetailRow(
                icon: Icons.email_outlined,
                title: 'Email Address',
                value: student.email,
                trailing: IconButton(
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  tooltip: 'Copy Email',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: student.email));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Email copied to clipboard'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                ),
              ),

              if (student.phone.isNotEmpty) ...[
                const SizedBox(height: 14),
                _buildDetailRow(
                  icon: Icons.phone_outlined,
                  title: 'Phone Number',
                  value: student.phone,
                  trailing: IconButton(
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    tooltip: 'Copy Phone',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: student.phone));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Phone copied to clipboard'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                  ),
                ),
              ],

              if (student.qualification != null && student.qualification!.isNotEmpty) ...[
                const SizedBox(height: 14),
                _buildDetailRow(
                  icon: Icons.workspace_premium_outlined,
                  title: 'Qualification',
                  value: student.qualification!,
                  subtitle: student.educationLevel != null ? 'Education Level: ${student.educationLevel}' : null,
                ),
              ],

              if (student.city != null && student.city!.isNotEmpty) ...[
                const SizedBox(height: 14),
                _buildDetailRow(
                  icon: Icons.location_on_outlined,
                  title: 'Location / City',
                  value: student.city!,
                ),
              ],

              const SizedBox(height: 14),
              _buildDetailRow(
                icon: Icons.calendar_today_outlined,
                title: 'Enrollment Timestamp',
                value: enrollDate,
              ),

              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Close Details'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetailRow({
    required IconData icon,
    required String title,
    required String value,
    String? subtitle,
    Widget? trailing,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppColors.primaryNavy.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 18, color: AppColors.primaryNavy),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryNavy,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

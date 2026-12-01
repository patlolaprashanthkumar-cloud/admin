import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../shared/widgets/app_card.dart';

class StudentFaqItem {
  final String category;
  final String question;
  final String answer;

  const StudentFaqItem({
    required this.category,
    required this.question,
    required this.answer,
  });
}

class StudentFaqScreen extends StatefulWidget {
  const StudentFaqScreen({super.key});

  @override
  State<StudentFaqScreen> createState() => _StudentFaqScreenState();
}

class _StudentFaqScreenState extends State<StudentFaqScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCategory = 'All';

  static const List<String> _categories = [
    'All',
    'Courses',
    'Live Classes',
    'Assignments',
    'Assessments',
    'Payments',
    'Account',
  ];

  static const List<StudentFaqItem> _faqs = [
    StudentFaqItem(
      category: 'Courses',
      question: 'Where can I view my enrolled courses and study materials?',
      answer:
          'Open the Courses tab in the bottom navigation bar. Tap any enrolled course to explore its curriculum modules, recorded videos, PDFs, images, and downloadable resources.',
    ),
    StudentFaqItem(
      category: 'Courses',
      question: 'How is my course progress percentage calculated?',
      answer:
          'Your course completion updates automatically as you view lessons and mark each module item completed inside the course syllabus.',
    ),
    StudentFaqItem(
      category: 'Live Classes',
      question: 'How do I join a scheduled live class?',
      answer:
          'Upcoming live classes appear on your Dashboard and in Notifications. Tap a class card to view its date, duration, instructor, and copy/open the mandatory Class Link to join.',
    ),
    StudentFaqItem(
      category: 'Live Classes',
      question: 'Where do I find recordings of past live sessions?',
      answer:
          'After a live session ends and your instructor uploads the recording, it is added directly to the corresponding course module under My Courses as a recorded video lesson.',
    ),
    StudentFaqItem(
      category: 'Assignments',
      question: 'How do I submit an assignment and update it if needed?',
      answer:
          'Navigate to Assignments from your Dashboard, select an active assignment, review the instructions and due date, enter your submission response, and tap Submit. You can revise your submission until faculty grades it.',
    ),
    StudentFaqItem(
      category: 'Assessments',
      question: 'How do timed MCQ assessments and results work?',
      answer:
          'Open the Assessments tab to view active exams and quizzes. Read the instructions before starting your attempt. Once submitted, your score, pass status, and faculty feedback appear under Results.',
    ),
    StudentFaqItem(
      category: 'Payments',
      question: 'How do I pay course fees and download my receipt?',
      answer:
          'Go to Profile -> Payments & Invoices (or the Payments card on Dashboard). Select any pending fee request to complete secure online payment via Razorpay or review verified offline receipts.',
    ),
    StudentFaqItem(
      category: 'Account',
      question: 'Why am I not seeing notifications or how do I manage alerts?',
      answer:
          'Tap the Notification bell at the top right of your Dashboard to view course notices, live class alerts, and payment updates. Pull down to refresh or tap Mark All Read to clear unread badges.',
    ),
  ];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final query = _searchCtrl.text.trim().toLowerCase();

    final filtered = _faqs.where((item) {
      final matchesCat =
          _selectedCategory == 'All' || item.category == _selectedCategory;
      final matchesQuery =
          query.isEmpty ||
          item.question.toLowerCase().contains(query) ||
          item.answer.toLowerCase().contains(query);
      return matchesCat && matchesQuery;
    }).toList();

    return Scaffold(
      backgroundColor: isDark
          ? AppColors.darkBackground
          : AppColors.backgroundWarmOffWhite,
      appBar: AppBar(
        title: const Text('Student FAQ & Help'),
        backgroundColor: isDark
            ? AppColors.darkSurface
            : AppColors.backgroundWarmOffWhite,
        actions: [
          TextButton.icon(
            onPressed: () => context.push('/ai-assistant'),
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: const Text('AI Chat'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Search student FAQs...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() {});
                          },
                        )
                      : null,
                ),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: _categories.map((cat) {
                  final selected = cat == _selectedCategory;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(cat),
                      selected: selected,
                      selectedColor: AppColors.primaryNavy,
                      labelStyle: TextStyle(
                        color: selected
                            ? Colors.white
                            : (isDark
                                  ? AppColors.darkTextPrimary
                                  : AppColors.textPrimary),
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                      onSelected: (_) =>
                          setState(() => _selectedCategory = cat),
                    ),
                  );
                }).toList(),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (filtered.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(
                        child: Text(
                          'No matching FAQ topics found. Try asking our AI Assistant!',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  else
                    ...filtered.map(
                      (faq) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: AppCard(
                          padding: EdgeInsets.zero,
                          borderRadius: AppConstants.radiusMd,
                          child: ExpansionTile(
                            tilePadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              14,
                              0,
                              14,
                              14,
                            ),
                            leading: Container(
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: AppColors.primaryNavy.withValues(
                                  alpha: 0.1,
                                ),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.help_outline_rounded,
                                size: 18,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                            title: Text(
                              faq.question,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                            subtitle: Text(
                              faq.category,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.terracotta,
                              ),
                            ),
                            children: [
                              Text(
                                faq.answer,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.45,
                                  color: isDark
                                      ? AppColors.darkTextSecondary
                                      : AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  AppCard(
                    backgroundColor: isDark
                        ? AppColors.darkSurfaceElevated
                        : const Color(0xFFF3EEFF),
                    borderColor: const Color(0xFF6B21A8).withValues(alpha: 0.3),
                    child: Row(
                      children: [
                        const CircleAvatar(
                          backgroundColor: Color(0xFF6B21A8),
                          foregroundColor: Colors.white,
                          child: Icon(Icons.auto_awesome_rounded, size: 20),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Need personalized help?',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Chat with the IIECM Student AI Assistant for instant answers on your classes, courses & fees.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF6B21A8),
                          ),
                          onPressed: () => context.push('/ai-assistant'),
                          child: const Text('Ask AI'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

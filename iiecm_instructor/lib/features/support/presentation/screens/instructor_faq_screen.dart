import 'package:flutter/material.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';

class InstructorFaqItem {
  final String category;
  final String question;
  final String answer;

  const InstructorFaqItem({
    required this.category,
    required this.question,
    required this.answer,
  });
}

class InstructorFaqScreen extends StatefulWidget {
  final VoidCallback? onOpenAiChat;

  const InstructorFaqScreen({super.key, this.onOpenAiChat});

  @override
  State<InstructorFaqScreen> createState() => _InstructorFaqScreenState();
}

class _InstructorFaqScreenState extends State<InstructorFaqScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCat = 'All';

  static const List<String> _categories = [
    'All',
    'Categories & Access',
    'Curriculum & Media',
    'Live Classes',
    'Students',
    'Notifications',
  ];

  static const List<InstructorFaqItem> _faqs = [
    InstructorFaqItem(
      category: 'Categories & Access',
      question: 'Why do I only see specific course categories and courses?',
      answer:
          'Instructor access is strictly category-isolated by the institution administrator. You can view and manage courses, curricula, live classes, and students belonging to your assigned categories.',
    ),
    InstructorFaqItem(
      category: 'Curriculum & Media',
      question: 'How do I upload device videos, PDFs, or documents to a module?',
      answer:
          'Open the Curriculum tab, select an assigned category and course, add or open a Module, and choose Add Lesson. You can pick videos, PDFs, images, or documents directly from your device storage—clean titles are auto-filled.',
    ),
    InstructorFaqItem(
      category: 'Curriculum & Media',
      question: 'Why can\'t recorded video lessons be edited or deleted once uploaded?',
      answer:
          'By institutional audit policy, published recorded video lessons are append-only/immutable to preserve student completion tracking and compliance. Non-video reading materials and assignments can be updated normally.',
    ),
    InstructorFaqItem(
      category: 'Live Classes',
      question: 'What is required when scheduling a new live class?',
      answer:
          'A valid Class Link * (Zoom, Google Meet, or webinar URL starting with https:// or http://) is mandatory along with the session title, category, course, date, and time. Students enrolled in that course are notified automatically.',
    ),
    InstructorFaqItem(
      category: 'Live Classes',
      question: 'How do I attach a recording after a live session finishes?',
      answer:
          'In the Live Classes tab, tap Upload Recording on the completed session card, paste or provide the recording link, and optionally select a course module to publish it straight into the curriculum.',
    ),
    InstructorFaqItem(
      category: 'Students',
      question: 'How can I view students enrolled in my courses?',
      answer:
          'Open the Students tab in the bottom navigation bar to browse enrolled students scoped to your assigned categories, filter by cohort, or view contact information.',
    ),
    InstructorFaqItem(
      category: 'Notifications',
      question: 'How do faculty notifications work?',
      answer:
          'Tap the Notification bell icon in the top bar from any screen to view admin-scheduled classes assigned to you, curriculum announcements, and institutional updates.',
    ),
  ];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = _faqs.where((f) {
      final matchesCat = _selectedCat == 'All' || f.category == _selectedCat;
      final matchesQ =
          q.isEmpty ||
          f.question.toLowerCase().contains(q) ||
          f.answer.toLowerCase().contains(q);
      return matchesCat && matchesQ;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search faculty FAQs...',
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
              final selected = cat == _selectedCat;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(cat),
                  selected: selected,
                  selectedColor: AppColors.primaryNavy,
                  labelStyle: TextStyle(
                    color: selected ? Colors.white : AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                  onSelected: (_) => setState(() => _selectedCat = cat),
                ),
              );
            }).toList(),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
            children: [
              ...filtered.map(
                (faq) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: AppCard(
                    padding: EdgeInsets.zero,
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
                          color: AppColors.forest.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.help_outline_rounded,
                          size: 18,
                          color: AppColors.forest,
                        ),
                      ),
                      title: Text(
                        faq.question,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                          color: AppColors.primaryNavy,
                        ),
                      ),
                      subtitle: Text(
                        faq.category,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.forest,
                        ),
                      ),
                      children: [
                        Text(
                          faq.answer,
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.45,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.onOpenAiChat != null) ...[
                const SizedBox(height: 8),
                AppCard(
                  color: AppColors.forestSoft,
                  child: Row(
                    children: [
                      const CircleAvatar(
                        backgroundColor: AppColors.forest,
                        foregroundColor: Colors.white,
                        child: Icon(Icons.auto_awesome_rounded, size: 20),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Ask Faculty AI Assistant',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Get instant answers on your assigned categories, live classes, and students.',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.forest,
                        ),
                        onPressed: widget.onOpenAiChat,
                        child: const Text('Chat'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

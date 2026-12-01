import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../categories/presentation/providers/instructor_category_provider.dart';
import '../../../live_classes/presentation/providers/live_class_provider.dart';
import '../../../notifications/presentation/providers/instructor_notifications_provider.dart';
import '../../../students/presentation/providers/instructor_students_provider.dart';
import '../../data/instructor_ai_assistant_service.dart';
import 'instructor_faq_screen.dart';

class _FacultyMessage {
  final String text;
  final bool isUser;
  final int? tabIndex;

  const _FacultyMessage({
    required this.text,
    required this.isUser,
    this.tabIndex,
  });
}

class InstructorSupportHubScreen extends ConsumerStatefulWidget {
  final ValueChanged<int>? onSwitchTab;

  const InstructorSupportHubScreen({super.key, this.onSwitchTab});

  @override
  ConsumerState<InstructorSupportHubScreen> createState() =>
      _InstructorSupportHubScreenState();
}

class _InstructorSupportHubScreenState
    extends ConsumerState<InstructorSupportHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final List<_FacultyMessage> _messages = [];
  bool _isThinking = false;

  static const List<String> _suggestions = [
    'Show my assigned categories',
    'My upcoming live sessions',
    'How many students are enrolled?',
    'How to upload curriculum media?',
    'Why can\'t I edit a recorded video?',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _messages.add(
      const _FacultyMessage(
        text:
            'Hello! I am the IIECM Faculty AI Assistant. Ask me about your assigned categories, curriculum uploads, live class scheduling, or enrolled students.',
        isUser: false,
      ),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _send(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _isThinking) return;

    _inputCtrl.clear();
    setState(() {
      _messages.add(_FacultyMessage(text: text, isUser: true));
      _isThinking = true;
    });
    _scrollToBottom();

    final instructor = ref.read(authNotifierProvider).asData?.value;
    final categories = ref.read(assignedCategoriesProvider).value ?? [];
    final liveClasses = ref.read(instructorLiveClassesProvider).value ?? [];
    final students = ref.read(enrolledStudentsProvider).value ?? [];
    final notifs = ref.read(instructorNotificationsProvider);

    final history = _messages
        .map(
          (m) => {
            'role': m.isUser ? 'user' : 'assistant',
            'content': m.text,
          },
        )
        .toList();

    final reply = await InstructorAiAssistantService.ask(
      question: text,
      instructor: instructor,
      categories: categories,
      liveClasses: liveClasses,
      students: students,
      notifications: notifs,
      history: history,
    );

    if (!mounted) return;
    setState(() {
      _isThinking = false;
      _messages.add(
        _FacultyMessage(
          text: reply.text,
          isUser: false,
          tabIndex: reply.navigateTabIndex,
        ),
      );
    });
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _tabLabel(int idx) {
    switch (idx) {
      case 0:
        return 'Open Dashboard';
      case 1:
        return 'Open Curriculum';
      case 2:
        return 'Open Live Classes';
      case 3:
        return 'Open Students';
      default:
        return 'Open';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          color: AppColors.white,
          child: TabBar(
            controller: _tabController,
            labelColor: AppColors.forest,
            unselectedLabelColor: AppColors.textSecondary,
            indicatorColor: AppColors.forest,
            tabs: const [
              Tab(
                icon: Icon(Icons.auto_awesome_rounded, size: 18),
                text: 'Faculty AI Chat',
              ),
              Tab(
                icon: Icon(Icons.help_outline_rounded, size: 18),
                text: 'Faculty FAQ',
              ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              Column(
                children: [
                  Expanded(
                    child: ListView.builder(
                      controller: _scrollCtrl,
                      padding: const EdgeInsets.all(16),
                      itemCount: _messages.length + (_isThinking ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (_isThinking && index == _messages.length) {
                          return const Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'Thinking...',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        final msg = _messages[index];
                        return Align(
                          alignment: msg.isUser
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            constraints: BoxConstraints(
                              maxWidth:
                                  MediaQuery.of(context).size.width * 0.80,
                            ),
                            decoration: BoxDecoration(
                              color: msg.isUser
                                  ? AppColors.forest
                                  : AppColors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: msg.isUser
                                  ? null
                                  : Border.all(
                                      color: AppColors.textMuted.withValues(
                                        alpha: 0.3,
                                      ),
                                    ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  msg.text,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.4,
                                    color: msg.isUser
                                        ? Colors.white
                                        : AppColors.primaryNavy,
                                  ),
                                ),
                                if (!msg.isUser &&
                                    msg.tabIndex != null &&
                                    widget.onSwitchTab != null) ...[
                                  const SizedBox(height: 8),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      foregroundColor: AppColors.forest,
                                    ),
                                    onPressed: () =>
                                        widget.onSwitchTab!(msg.tabIndex!),
                                    icon: const Icon(
                                      Icons.arrow_forward_rounded,
                                      size: 15,
                                    ),
                                    label: Text(_tabLabel(msg.tabIndex!)),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: Row(
                      children: _suggestions
                          .map(
                            (s) => Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ActionChip(
                                label: Text(
                                  s,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                onPressed: () => _send(s),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    decoration: BoxDecoration(
                      color: AppColors.white,
                      border: Border(
                        top: BorderSide(
                          color: AppColors.textMuted.withValues(alpha: 0.25),
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _inputCtrl,
                            textInputAction: TextInputAction.send,
                            onSubmitted: _send,
                            decoration: const InputDecoration(
                              hintText: 'Ask the Faculty AI Assistant...',
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                            ),
                          ),
                        ),
                        IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: AppColors.forest,
                          ),
                          onPressed: _isThinking
                              ? null
                              : () => _send(_inputCtrl.text),
                          icon: const Icon(
                            Icons.send_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              InstructorFaqScreen(
                onOpenAiChat: () => _tabController.animateTo(0),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

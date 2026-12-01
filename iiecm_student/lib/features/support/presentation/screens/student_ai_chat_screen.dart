import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../dashboard/presentation/providers/dashboard_provider.dart';
import '../../../notifications/presentation/providers/notifications_provider.dart';
import '../../data/student_ai_assistant_service.dart';

class _ChatMessage {
  final String text;
  final bool isUser;
  final String? actionLabel;
  final String? actionRoute;

  const _ChatMessage({
    required this.text,
    required this.isUser,
    this.actionLabel,
    this.actionRoute,
  });
}

class StudentAiChatScreen extends ConsumerStatefulWidget {
  const StudentAiChatScreen({super.key});

  @override
  ConsumerState<StudentAiChatScreen> createState() =>
      _StudentAiChatScreenState();
}

class _StudentAiChatScreenState extends ConsumerState<StudentAiChatScreen> {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final List<_ChatMessage> _messages = [];
  bool _isThinking = false;

  static const List<String> _suggestions = [
    'My upcoming live classes',
    'My enrolled courses & progress',
    'How do I submit an assignment?',
    'How do fee payments work?',
    'Check my unread notifications',
  ];

  @override
  void initState() {
    super.initState();
    _messages.add(
      const _ChatMessage(
        text:
            'Hi! I am the IIECM Student AI Assistant. Ask me about your enrolled courses, upcoming live classes, assignments, exams, or fee payments.',
        isUser: false,
      ),
    );
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _send(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _isThinking) return;

    _inputCtrl.clear();
    setState(() {
      _messages.add(_ChatMessage(text: text, isUser: true));
      _isThinking = true;
    });
    _scrollToBottom();

    final student = ref.read(authNotifierProvider).student;
    final dashboard = ref.read(dashboardNotifierProvider).data;
    final notifications = ref.read(notificationsNotifierProvider);

    final history = _messages
        .map(
          (m) => {
            'role': m.isUser ? 'user' : 'assistant',
            'content': m.text,
          },
        )
        .toList();

    final reply = await StudentAiAssistantService.ask(
      question: text,
      student: student,
      dashboard: dashboard,
      notifications: notifications,
      history: history,
    );

    if (!mounted) return;
    setState(() {
      _isThinking = false;
      _messages.add(
        _ChatMessage(
          text: reply.text,
          isUser: false,
          actionLabel: reply.actionLabel,
          actionRoute: reply.actionRoute,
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark
          ? AppColors.darkBackground
          : AppColors.backgroundWarmOffWhite,
      appBar: AppBar(
        title: const Row(
          children: [
            CircleAvatar(
              radius: 15,
              backgroundColor: Color(0xFF6B21A8),
              foregroundColor: Colors.white,
              child: Icon(Icons.auto_awesome_rounded, size: 17),
            ),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Student AI Assistant',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    'Role-aware academic & portal help',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ],
        ),
        backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
        actions: [
          TextButton.icon(
            onPressed: () => context.push('/faq'),
            icon: const Icon(Icons.help_outline_rounded, size: 17),
            label: const Text('FAQ'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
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
                              child: CircularProgressIndicator(strokeWidth: 2),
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
                        maxWidth: MediaQuery.of(context).size.width * 0.80,
                      ),
                      decoration: BoxDecoration(
                        color: msg.isUser
                            ? const Color(0xFF6B21A8)
                            : (isDark
                                  ? AppColors.darkSurfaceElevated
                                  : Colors.white),
                        borderRadius: BorderRadius.circular(14),
                        border: msg.isUser
                            ? null
                            : Border.all(
                                color: isDark
                                    ? AppColors.darkBorder
                                    : AppColors.borderSubtle,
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
                                  : (isDark
                                        ? AppColors.darkTextPrimary
                                        : AppColors.textPrimary),
                            ),
                          ),
                          if (!msg.isUser &&
                              msg.actionLabel != null &&
                              msg.actionRoute != null) ...[
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                foregroundColor: const Color(0xFF6B21A8),
                              ),
                              onPressed: () {
                                if (msg.actionRoute == '/') {
                                  context.go('/');
                                } else {
                                  context.push(msg.actionRoute!);
                                }
                              },
                              icon: const Icon(
                                Icons.arrow_forward_rounded,
                                size: 15,
                              ),
                              label: Text(msg.actionLabel!),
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
                          label: Text(s, style: const TextStyle(fontSize: 11.5)),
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
                color: isDark ? AppColors.darkSurface : Colors.white,
                border: Border(
                  top: BorderSide(
                    color: isDark
                        ? AppColors.darkBorder
                        : AppColors.borderSubtle,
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
                        hintText: 'Ask the Student AI Assistant...',
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(horizontal: 12),
                      ),
                    ),
                  ),
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFF6B21A8),
                    ),
                    onPressed: _isThinking ? null : () => _send(_inputCtrl.text),
                    icon: const Icon(Icons.send_rounded, color: Colors.white),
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

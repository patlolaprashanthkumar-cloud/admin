import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/network/supabase_client.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/responsive_layout.dart';
import '../../../dashboard/presentation/providers/dashboard_provider.dart';

enum AdminNotifFilter { all, unread, classes, payments, system }

class AdminNotificationsState {
  final List<Map<String, dynamic>> items;
  final bool isLoading;
  final String? error;
  final AdminNotifFilter filter;

  const AdminNotificationsState({
    this.items = const [],
    this.isLoading = false,
    this.error,
    this.filter = AdminNotifFilter.all,
  });

  int get unreadCount => items.where((n) => n['read'] != true).length;

  List<Map<String, dynamic>> get filteredItems {
    switch (filter) {
      case AdminNotifFilter.unread:
        return items.where((n) => n['read'] != true).toList();
      case AdminNotifFilter.classes:
        return items
            .where((n) => ['class', 'course'].contains(n['type']?.toString()))
            .toList();
      case AdminNotifFilter.payments:
        return items.where((n) => n['type']?.toString() == 'payment').toList();
      case AdminNotifFilter.system:
        return items
            .where(
              (n) => ['system', 'instructor', 'student'].contains(
                n['type']?.toString(),
              ),
            )
            .toList();
      case AdminNotifFilter.all:
        return items;
    }
  }

  AdminNotificationsState copyWith({
    List<Map<String, dynamic>>? items,
    bool? isLoading,
    String? error,
    bool clearError = false,
    AdminNotifFilter? filter,
  }) {
    return AdminNotificationsState(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      filter: filter ?? this.filter,
    );
  }
}

bool isFeeRelatedNotification(Map<String, dynamic> n) {
  final type = n['type']?.toString().toLowerCase().trim() ?? '';
  if (type == 'payment') return true;
  final text =
      '${n['title'] ?? ''} ${n['message'] ?? ''} ${n['action_url'] ?? ''}'
          .toLowerCase();
  return text.contains('fee') ||
      text.contains('payment') ||
      text.contains('invoice') ||
      text.contains('tuition') ||
      text.contains('receipt');
}

class AdminNotificationsNotifier extends StateNotifier<AdminNotificationsState> {
  final Ref _ref;

  AdminNotificationsNotifier(this._ref)
    : super(const AdminNotificationsState()) {
    loadNotifications();
  }

  Future<void> loadNotifications() async {
    if (!AppSupabase.isInitialized) return;
    state = state.copyWith(isLoading: state.items.isEmpty, clearError: true);
    try {
      final rows = await AppSupabase.client
          .from('notifications')
          .select('*')
          .order('created_at', ascending: false)
          .limit(100);
      final list = List<Map<String, dynamic>>.from(
        rows.map((r) => Map<String, dynamic>.from(r as Map)),
      ).where((n) => n['read'] != true || isFeeRelatedNotification(n)).toList();
      state = state.copyWith(items: list, isLoading: false, clearError: true);
    } catch (e) {
      developer.log(
        'Error loading admin notifications: $e',
        name: 'AdminNotificationsNotifier',
      );
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void setFilter(AdminNotifFilter filter) {
    state = state.copyWith(filter: filter);
  }

  Future<void> markAsRead(String id) async {
    state = state.copyWith(
      items: state.items
          .where((item) => item['id'] != id || isFeeRelatedNotification(item))
          .map((item) => item['id'] == id ? {...item, 'read': true} : item)
          .toList(),
    );
    try {
      try {
        await AppSupabase.client.rpc(
          'mark_notification_read',
          params: {'p_notification_id': id},
        );
      } catch (_) {
        await AppSupabase.client
            .from('notifications')
            .update({'read': true})
            .eq('id', id);
      }
      _ref.invalidate(dashboardStatsProvider);
    } catch (e) {
      developer.log(
        'Failed marking notification read: $e',
        name: 'AdminNotificationsNotifier',
      );
    }
  }

  Future<void> markAllAsRead() async {
    state = state.copyWith(
      items: state.items
          .where(isFeeRelatedNotification)
          .map((item) => {...item, 'read': true})
          .toList(),
    );
    try {
      try {
        await AppSupabase.client.rpc('mark_all_notifications_read');
      } catch (_) {
        await AppSupabase.client
            .from('notifications')
            .update({'read': true})
            .eq('read', false);
      }
      _ref.invalidate(dashboardStatsProvider);
    } catch (e) {
      developer.log(
        'Failed marking all notifications read: $e',
        name: 'AdminNotificationsNotifier',
      );
    }
  }

  Future<bool> sendBroadcast({
    required String targetRole,
    required String title,
    required String message,
    String type = 'system',
    String priority = 'medium',
  }) async {
    try {
      try {
        await AppSupabase.client.rpc(
          'dispatch_role_broadcast',
          params: {
            'p_target_role': targetRole,
            'p_title': title.trim(),
            'p_message': message.trim(),
            'p_type': type,
            'p_priority': priority,
          },
        );
      } catch (_) {
        await AppSupabase.client.from('notifications').insert({
          'user_id': null,
          'title': title.trim(),
          'message': message.trim(),
          'type': type,
          'priority': priority,
          'read': false,
          'target_role': targetRole,
        });
      }
      await loadNotifications();
      _ref.invalidate(dashboardStatsProvider);
      return true;
    } catch (e) {
      developer.log(
        'Failed sending broadcast: $e',
        name: 'AdminNotificationsNotifier',
      );
      return false;
    }
  }
}

final adminNotificationsNotifierProvider =
    StateNotifierProvider.autoDispose<
      AdminNotificationsNotifier,
      AdminNotificationsState
    >((ref) => AdminNotificationsNotifier(ref));

class AdminNotificationsScreen extends ConsumerWidget {
  const AdminNotificationsScreen({super.key});

  String _formatDate(String? iso) {
    if (iso == null) return 'Recently';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return 'Recently';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return DateFormat('h:mm a').format(dt);
    return DateFormat('dd MMM yyyy, h:mm a').format(dt);
  }

  void _showComposeSheet(BuildContext context, WidgetRef ref) {
    final formKey = GlobalKey<FormState>();
    final titleCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    String targetRole = 'all';
    String priority = 'medium';
    bool isSending = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : Colors.white,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
              ),
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.campaign_rounded,
                          color: AppColors.primaryNavy,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Send Notification',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: targetRole,
                      decoration: const InputDecoration(
                        labelText: 'Audience',
                        prefixIcon: Icon(Icons.groups_rounded),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'all',
                          child: Text('All Students & Instructors'),
                        ),
                        DropdownMenuItem(
                          value: 'student',
                          child: Text('Students Only'),
                        ),
                        DropdownMenuItem(
                          value: 'instructor',
                          child: Text('Instructors Only'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setModalState(() => targetRole = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: priority,
                      decoration: const InputDecoration(
                        labelText: 'Priority',
                        prefixIcon: Icon(Icons.flag_outlined),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'low', child: Text('Normal')),
                        DropdownMenuItem(
                          value: 'medium',
                          child: Text('Important'),
                        ),
                        DropdownMenuItem(value: 'high', child: Text('Urgent')),
                      ],
                      onChanged: (v) {
                        if (v != null) setModalState(() => priority = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Title *',
                        hintText: 'e.g. Updated Schedule Notice',
                      ),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'Required' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: msgCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Message *',
                        hintText: 'Enter announcement details...',
                      ),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'Required' : null,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      icon: isSending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send_rounded),
                      label: Text(isSending ? 'Sending...' : 'Send Notice'),
                      onPressed: isSending
                          ? null
                          : () async {
                              if (!formKey.currentState!.validate()) return;
                              setModalState(() => isSending = true);
                              final ok = await ref
                                  .read(
                                    adminNotificationsNotifierProvider.notifier,
                                  )
                                  .sendBroadcast(
                                    targetRole: targetRole,
                                    title: titleCtrl.text,
                                    message: msgCtrl.text,
                                    type: targetRole == 'instructor'
                                        ? 'instructor'
                                        : 'system',
                                    priority: priority,
                                  );
                              if (!ctx.mounted) return;
                              Navigator.pop(ctx);
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    ok
                                        ? 'Notification dispatched successfully.'
                                        : 'Failed to dispatch notification.',
                                  ),
                                  backgroundColor: ok
                                      ? AppColors.primaryForest
                                      : AppColors.error,
                                ),
                              );
                            },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final state = ref.watch(adminNotificationsNotifierProvider);
    final notifier = ref.read(adminNotificationsNotifierProvider.notifier);
    final filtered = state.filteredItems;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.warmCream,
      appBar: AppBar(
        title: const Text('Notifications'),
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.warmCream,
        actions: [
          if (state.unreadCount > 0)
            TextButton.icon(
              onPressed: () => notifier.markAllAsRead(),
              icon: const Icon(Icons.done_all_rounded, size: 18),
              label: const Text('Mark All Read'),
            ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => notifier.loadNotifications(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.primaryNavy,
        foregroundColor: Colors.white,
        onPressed: () => _showComposeSheet(context, ref),
        icon: const Icon(Icons.campaign_rounded),
        label: const Text('Send Notice'),
      ),
      body: SafeArea(
        child: ResponsiveLayout(
          child: Column(
            children: [
              // Filter bar
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  children: [
                    _chip(
                      'All (${state.items.length})',
                      AdminNotifFilter.all,
                      state.filter,
                      notifier.setFilter,
                    ),
                    const SizedBox(width: 8),
                    _chip(
                      'Unread (${state.unreadCount})',
                      AdminNotifFilter.unread,
                      state.filter,
                      notifier.setFilter,
                    ),
                    const SizedBox(width: 8),
                    _chip(
                      'Classes',
                      AdminNotifFilter.classes,
                      state.filter,
                      notifier.setFilter,
                    ),
                    const SizedBox(width: 8),
                    _chip(
                      'Payments',
                      AdminNotifFilter.payments,
                      state.filter,
                      notifier.setFilter,
                    ),
                    const SizedBox(width: 8),
                    _chip(
                      'System',
                      AdminNotifFilter.system,
                      state.filter,
                      notifier.setFilter,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: state.isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : RefreshIndicator(
                        onRefresh: () => notifier.loadNotifications(),
                        child: filtered.isEmpty
                            ? ListView(
                                children: const [
                                  SizedBox(height: 120),
                                  Center(
                                    child: Column(
                                      children: [
                                        Icon(
                                          Icons.notifications_none_rounded,
                                          size: 52,
                                          color: AppColors.textMuted,
                                        ),
                                        SizedBox(height: 10),
                                        Text(
                                          'No notifications found',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : ListView.separated(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  8,
                                  16,
                                  96,
                                ),
                                itemCount: filtered.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (context, index) {
                                  final item = filtered[index];
                                  final isRead = item['read'] == true;
                                  final type =
                                      item['type']?.toString() ?? 'system';
                                  final priority =
                                      item['priority']?.toString() ?? 'low';
                                  final targetRole =
                                      item['target_role']?.toString();

                                  return AppCard(
                                    onTap: () {
                                      if (!isRead) {
                                        notifier.markAsRead(
                                          item['id'].toString(),
                                        );
                                      }
                                    },
                                    backgroundColor: isRead
                                        ? (isDark
                                              ? AppColors.darkSurfaceContainerLow
                                              : Colors.white)
                                        : (isDark
                                              ? AppColors.darkSurface
                                              : const Color(0xFFF0F6FF)),
                                    borderSide: isRead
                                        ? null
                                        : BorderSide(
                                            color: AppColors.primaryNavy
                                                .withValues(alpha: 0.3),
                                          ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(9),
                                          decoration: BoxDecoration(
                                            color: _typeColor(
                                              type,
                                            ).withValues(alpha: 0.12),
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            _typeIcon(type),
                                            size: 18,
                                            color: _typeColor(type),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      item['title']
                                                              ?.toString() ??
                                                          'Notification',
                                                      style: TextStyle(
                                                        fontWeight: isRead
                                                            ? FontWeight.w600
                                                            : FontWeight.w800,
                                                        fontSize: 13.5,
                                                      ),
                                                    ),
                                                  ),
                                                  if (!isRead)
                                                    Container(
                                                      width: 8,
                                                      height: 8,
                                                      decoration:
                                                          const BoxDecoration(
                                                            color: AppColors
                                                                .primaryNavy,
                                                            shape:
                                                                BoxShape.circle,
                                                          ),
                                                    ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                item['message']?.toString() ??
                                                    '',
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  color: isDark
                                                      ? AppColors
                                                            .darkTextSecondary
                                                      : AppColors.textSecondary,
                                                  height: 1.35,
                                                ),
                                              ),
                                              const SizedBox(height: 6),
                                              Wrap(
                                                spacing: 8,
                                                runSpacing: 4,
                                                children: [
                                                  Text(
                                                    _formatDate(
                                                      item['created_at']
                                                          ?.toString(),
                                                    ),
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color:
                                                          AppColors.textMuted,
                                                    ),
                                                  ),
                                                  if (priority == 'high')
                                                    const Text(
                                                      '• Urgent',
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: AppColors.error,
                                                      ),
                                                    ),
                                                  if (targetRole != null &&
                                                      targetRole.isNotEmpty)
                                                    Text(
                                                      '• To: ${targetRole.toUpperCase()}',
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: AppColors
                                                            .primaryForest,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(
    String label,
    AdminNotifFilter value,
    AdminNotifFilter current,
    ValueChanged<AdminNotifFilter> onSelect,
  ) {
    final selected = value == current;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onSelect(value),
      selectedColor: AppColors.primaryNavy,
      labelStyle: TextStyle(
        color: selected ? Colors.white : AppColors.textPrimary,
        fontWeight: FontWeight.w700,
        fontSize: 12,
      ),
    );
  }

  IconData _typeIcon(String type) {
    switch (type) {
      case 'payment':
        return Icons.payments_rounded;
      case 'class':
        return Icons.video_camera_front_rounded;
      case 'course':
        return Icons.menu_book_rounded;
      case 'instructor':
        return Icons.school_rounded;
      case 'student':
        return Icons.person_outline_rounded;
      default:
        return Icons.notifications_active_rounded;
    }
  }

  Color _typeColor(String type) {
    switch (type) {
      case 'payment':
        return AppColors.accentOrange;
      case 'class':
        return Colors.blueAccent;
      case 'course':
        return AppColors.primaryForest;
      case 'instructor':
        return const Color(0xFF008744);
      case 'student':
        return const Color(0xFF6B21A8);
      default:
        return AppColors.primaryNavy;
    }
  }
}

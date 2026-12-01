import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';
import '../../domain/models/instructor_notification.dart';
import '../providers/instructor_notifications_provider.dart';

class InstructorNotificationsScreen extends ConsumerWidget {
  const InstructorNotificationsScreen({super.key});

  String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1 && now.day == dt.day) {
      return 'Today at ${DateFormat('h:mm a').format(dt)}';
    }
    return DateFormat('dd MMM yyyy, h:mm a').format(dt);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(instructorNotificationsProvider);
    final notifier = ref.read(instructorNotificationsProvider.notifier);
    final filtered = state.filteredItems;

    return Scaffold(
      backgroundColor: AppColors.warmOffWhite,
      appBar: AppBar(
        title: const Text('Faculty Notifications'),
        backgroundColor: AppColors.white,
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
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Row(
              children: [
                _filterChip(
                  'All (${state.items.length})',
                  InstructorNotificationFilter.all,
                  state.filter,
                  notifier.setFilter,
                ),
                const SizedBox(width: 8),
                _filterChip(
                  'Unread (${state.unreadCount})',
                  InstructorNotificationFilter.unread,
                  state.filter,
                  notifier.setFilter,
                ),
                const SizedBox(width: 8),
                _filterChip(
                  'Live Classes & Courses',
                  InstructorNotificationFilter.classes,
                  state.filter,
                  notifier.setFilter,
                ),
                const SizedBox(width: 8),
                _filterChip(
                  'Institutional',
                  InstructorNotificationFilter.system,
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
                                      'No Faculty Notifications',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15,
                                        color: AppColors.primaryNavy,
                                      ),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      'Schedule updates and institutional bulletins will appear here.',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final item = filtered[index];
                              final isRead = state.isRead(item);
                              return AppCard(
                                onTap: () {
                                  if (!isRead) notifier.markAsRead(item);
                                  if (item.actionUrl != null &&
                                      item.actionUrl!.trim().isNotEmpty &&
                                      item.actionUrl!.trim().startsWith(
                                        'http',
                                      )) {
                                    Clipboard.setData(
                                      ClipboardData(
                                        text: item.actionUrl!.trim(),
                                      ),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Class link copied: ${item.actionUrl!.trim()}',
                                        ),
                                        backgroundColor: AppColors.primaryNavy,
                                      ),
                                    );
                                  }
                                },
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(9),
                                      decoration: BoxDecoration(
                                        color:
                                            (item.type == 'class'
                                                    ? Colors.blueAccent
                                                    : AppColors.primaryNavy)
                                                .withValues(alpha: 0.1),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        item.type == 'class'
                                            ? Icons.video_camera_front_rounded
                                            : Icons.campaign_rounded,
                                        size: 18,
                                        color: item.type == 'class'
                                            ? Colors.blueAccent
                                            : AppColors.primaryNavy,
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
                                                  item.title,
                                                  style: TextStyle(
                                                    fontWeight: isRead
                                                        ? FontWeight.w600
                                                        : FontWeight.w800,
                                                    fontSize: 13.5,
                                                    color:
                                                        AppColors.primaryNavy,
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
                                                            .accentTerracotta,
                                                        shape: BoxShape.circle,
                                                      ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            item.message,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color: AppColors.textSecondary,
                                              height: 1.35,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Row(
                                            children: [
                                              Text(
                                                _formatTime(item.createdAt),
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: AppColors.textMuted,
                                                ),
                                              ),
                                              if (item.actionUrl != null &&
                                                  item.actionUrl!
                                                      .trim()
                                                      .isNotEmpty) ...[
                                                const SizedBox(width: 10),
                                                const Text(
                                                  '• Tap to copy link',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppColors.forest,
                                                  ),
                                                ),
                                              ],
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
    );
  }

  Widget _filterChip(
    String label,
    InstructorNotificationFilter value,
    InstructorNotificationFilter current,
    ValueChanged<InstructorNotificationFilter> onSelect,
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
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../../core/network/supabase_client.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../data/repositories/supabase_notifications_repository.dart';
import '../../domain/models/student_notification.dart';
import '../../domain/repositories/notifications_repository.dart';
import 'notifications_state.dart';

/// Provider exposing the NotificationsRepository contract
final notificationsRepositoryProvider = Provider<NotificationsRepository>((
  ref,
) {
  return SupabaseNotificationsRepository();
});

/// StateNotifierProvider managing student notifications, unread counts, and category filters
final notificationsNotifierProvider =
    StateNotifierProvider<NotificationsNotifier, NotificationsState>((ref) {
      final repository = ref.watch(notificationsRepositoryProvider);
      final authState = ref.watch(authNotifierProvider);
      final authUserId = AppSupabase.isInitialized
          ? AppSupabase.client.auth.currentUser?.id
          : null;
      final userId = (authUserId != null && authUserId.isNotEmpty)
          ? authUserId
          : authState.student?.userId;
      return NotificationsNotifier(repository, userId);
    });

class NotificationsNotifier extends StateNotifier<NotificationsState> {
  final NotificationsRepository _repository;
  final String? _userId;
  sb.RealtimeChannel? _channel;

  NotificationsNotifier(this._repository, this._userId)
    : super(const NotificationsState()) {
    if (_userId != null && _userId.isNotEmpty) {
      loadNotifications();
      _subscribeRealtime();
    }
  }

  void _subscribeRealtime() {
    if (!AppSupabase.isInitialized || _userId == null || _userId.isEmpty) {
      return;
    }
    try {
      _channel = AppSupabase.client
          .channel('student_notifications_$_userId')
          .onPostgresChanges(
            event: sb.PostgresChangeEvent.all,
            schema: 'public',
            table: 'notifications',
            callback: (_) => loadNotifications(isRefresh: true),
          )
          .subscribe();
    } catch (_) {}
  }

  @override
  void dispose() {
    try {
      if (_channel != null && AppSupabase.isInitialized) {
        AppSupabase.client.removeChannel(_channel!);
      }
    } catch (_) {}
    super.dispose();
  }

  /// Fetches real notifications scoped to authenticated student session
  Future<void> loadNotifications({bool isRefresh = false}) async {
    if (_userId == null || _userId.isEmpty) {
      state = state.copyWith(
        status: NotificationsStatus.loaded,
        notifications: [],
      );
      return;
    }

    if (!isRefresh && state.status == NotificationsStatus.initial) {
      state = state.copyWith(status: NotificationsStatus.loading);
    }

    try {
      final notifications = (await _repository.getStudentNotifications(
        userId: _userId,
      ))
          .where((n) => n.isFeeRelated || !n.read)
          .toList();

      state = state.copyWith(
        status: NotificationsStatus.loaded,
        notifications: notifications,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(
        status: NotificationsStatus.error,
        errorMessage: e.toString().replaceAll('Exception: ', ''),
      );
    }
  }

  /// Sets active category tab filter
  void selectCategory(NotificationCategory category) {
    state = state.copyWith(selectedCategory: category);
  }

  /// Marks a specific notification as read in database and removes non-fee notifications
  Future<void> markAsRead(StudentNotification notification) async {
    final updatedReadIds = Set<String>.from(state.localReadIds)
      ..add(notification.id);
    final updatedNotifications = state.notifications
        .where((n) => n.id != notification.id || n.isFeeRelated)
        .toList();
    state = state.copyWith(
      notifications: updatedNotifications,
      localReadIds: updatedReadIds,
    );

    if (_userId != null) {
      await _repository.markAsRead(
        notificationId: notification.id,
        userId: _userId,
      );
    }
  }

  /// Marks all current notifications as read and keeps only fee-related notifications
  Future<void> markAllAsRead() async {
    final allIds = state.notifications.map((n) => n.id).toSet();
    final remainingFeeItems = state.notifications
        .where((n) => n.isFeeRelated)
        .toList();
    state = state.copyWith(
      notifications: remainingFeeItems,
      localReadIds: {...state.localReadIds, ...allIds},
    );

    if (_userId != null && _userId.isNotEmpty) {
      await _repository.markAllAsRead(userId: _userId);
    }
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../data/repositories/supabase_instructor_notifications_repository.dart';
import '../../domain/models/instructor_notification.dart';

class InstructorNotificationsState {
  final List<InstructorNotification> items;
  final Set<String> localReadIds;
  final bool isLoading;
  final String? error;
  final InstructorNotificationFilter filter;

  const InstructorNotificationsState({
    this.items = const [],
    this.localReadIds = const {},
    this.isLoading = false,
    this.error,
    this.filter = InstructorNotificationFilter.all,
  });

  bool isRead(InstructorNotification n) =>
      n.read || localReadIds.contains(n.id);

  List<InstructorNotification> get visibleItems =>
      items.where((n) => !isRead(n) || n.isFeeRelated).toList();

  int get unreadCount => visibleItems.where((n) => !isRead(n)).length;

  List<InstructorNotification> get filteredItems {
    final visible = visibleItems;
    switch (filter) {
      case InstructorNotificationFilter.unread:
        return visible.where((n) => !isRead(n)).toList();
      case InstructorNotificationFilter.classes:
        return visible
            .where((n) => n.type == 'class' || n.type == 'course')
            .toList();
      case InstructorNotificationFilter.system:
        return visible
            .where((n) => n.type == 'system' || n.type == 'instructor')
            .toList();
      case InstructorNotificationFilter.all:
        return visible;
    }
  }

  InstructorNotificationsState copyWith({
    List<InstructorNotification>? items,
    Set<String>? localReadIds,
    bool? isLoading,
    String? error,
    bool clearError = false,
    InstructorNotificationFilter? filter,
  }) {
    return InstructorNotificationsState(
      items: items ?? this.items,
      localReadIds: localReadIds ?? this.localReadIds,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      filter: filter ?? this.filter,
    );
  }
}

final instructorNotificationsRepositoryProvider =
    Provider<SupabaseInstructorNotificationsRepository>(
      (ref) => SupabaseInstructorNotificationsRepository(),
    );

final instructorNotificationsProvider =
    StateNotifierProvider<
      InstructorNotificationsNotifier,
      InstructorNotificationsState
    >((ref) {
      final repo = ref.watch(instructorNotificationsRepositoryProvider);
      final authState = ref.watch(authNotifierProvider);
      final instructor = authState.asData?.value;
      final authUserId = AppSupabase.isInitialized
          ? AppSupabase.client.auth.currentUser?.id
          : null;
      final userId = (authUserId != null && authUserId.isNotEmpty)
          ? authUserId
          : instructor?.profileId;
      return InstructorNotificationsNotifier(repo, userId);
    });

class InstructorNotificationsNotifier
    extends StateNotifier<InstructorNotificationsState> {
  final SupabaseInstructorNotificationsRepository _repo;
  final String? _userId;
  RealtimeChannel? _channel;

  InstructorNotificationsNotifier(this._repo, this._userId)
    : super(const InstructorNotificationsState()) {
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
          .channel('instructor_notifications_$_userId')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'notifications',
            callback: (_) => loadNotifications(),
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

  Future<void> loadNotifications() async {
    if (_userId == null || _userId.isEmpty) return;
    state = state.copyWith(isLoading: state.items.isEmpty, clearError: true);
    try {
      final list = (await _repo.getNotifications(_userId))
          .where((n) => !n.read || n.isFeeRelated)
          .toList();
      state = state.copyWith(items: list, isLoading: false, clearError: true);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void setFilter(InstructorNotificationFilter filter) {
    state = state.copyWith(filter: filter);
  }

  Future<void> markAsRead(InstructorNotification n) async {
    final nextRead = {...state.localReadIds, n.id};
    final updatedItems = state.items
        .where((item) => item.id != n.id || item.isFeeRelated)
        .toList();
    state = state.copyWith(items: updatedItems, localReadIds: nextRead);
    if (_userId != null) {
      await _repo.markAsRead(notificationId: n.id, userId: _userId);
    }
  }

  Future<void> markAllAsRead() async {
    final allIds = state.items.map((e) => e.id).toSet();
    final remainingFeeItems = state.items
        .where((item) => item.isFeeRelated)
        .toList();
    state = state.copyWith(
      items: remainingFeeItems,
      localReadIds: {...state.localReadIds, ...allIds},
    );
    if (_userId != null) {
      await _repo.markAllAsRead(_userId);
    }
  }
}

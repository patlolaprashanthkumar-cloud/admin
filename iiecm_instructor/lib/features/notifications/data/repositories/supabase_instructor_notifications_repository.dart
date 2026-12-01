import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/instructor_notification.dart';

class SupabaseInstructorNotificationsRepository {
  SupabaseClient get _client => AppSupabase.client;

  Future<List<InstructorNotification>> getNotifications(String userId) async {
    if (!AppSupabase.isInitialized || userId.trim().isEmpty) return [];

    try {
      final List<dynamic> rows = await _client
          .from('notifications')
          .select('*')
          .or('user_id.eq.$userId,user_id.is.null')
          .order('created_at', ascending: false)
          .limit(100);

      final Set<String> readBroadcastIds = {};
      try {
        final List<dynamic> reads = await _client
            .from('notification_reads')
            .select('notification_id')
            .eq('user_id', userId);
        for (final r in reads) {
          final nid = (r as Map)['notification_id']?.toString();
          if (nid != null && nid.isNotEmpty) readBroadcastIds.add(nid);
        }
      } catch (_) {}

      return rows
          .where((item) {
            final map = item as Map<String, dynamic>;
            if (map['user_id']?.toString() == userId) return true;
            final type = map['type']?.toString().toLowerCase() ?? 'system';
            final targetRole = map['target_role']?.toString().toLowerCase();
            if (type == 'payment' || type == 'student') return false;
            if (targetRole != null &&
                targetRole.isNotEmpty &&
                targetRole != 'all' &&
                targetRole != 'instructor') {
              return false;
            }
            return true;
          })
          .map((item) {
            final map = Map<String, dynamic>.from(item as Map<String, dynamic>);
            final id = map['id']?.toString() ?? '';
            if (readBroadcastIds.contains(id)) {
              map['read'] = true;
            }
            return InstructorNotification.fromMap(map);
          })
          .toList();
    } catch (e) {
      developer.log('Error loading instructor notifications: $e');
      rethrow;
    }
  }

  Future<void> markAsRead({
    required String notificationId,
    required String userId,
  }) async {
    if (!AppSupabase.isInitialized || notificationId.isEmpty) return;
    try {
      try {
        await _client.rpc(
          'mark_notification_read',
          params: {'p_notification_id': notificationId},
        );
        return;
      } catch (_) {}
      await _client
          .from('notifications')
          .update({'read': true})
          .eq('id', notificationId)
          .eq('user_id', userId);
    } catch (e) {
      developer.log('Error marking instructor notification read: $e');
    }
  }

  Future<void> markAllAsRead(String userId) async {
    if (!AppSupabase.isInitialized || userId.trim().isEmpty) return;
    try {
      try {
        await _client.rpc('mark_all_notifications_read');
        return;
      } catch (_) {}
      await _client
          .from('notifications')
          .update({'read': true})
          .eq('user_id', userId)
          .eq('read', false);
    } catch (e) {
      developer.log('Error marking all instructor notifications read: $e');
    }
  }
}

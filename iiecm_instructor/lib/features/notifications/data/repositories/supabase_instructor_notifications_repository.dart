import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/instructor_notification.dart';

class SupabaseInstructorNotificationsRepository {
  SupabaseClient get _client => AppSupabase.client;

  Future<List<InstructorNotification>> getNotifications(String userId) async {
    if (!AppSupabase.isInitialized || userId.trim().isEmpty) return [];

    try {
      // Determine courses accessible to this specific instructor via category assignments
      final Set<String> assignedCourseIds = {};
      try {
        final instRow = await _client
            .from('instructors')
            .select('id')
            .eq('profile_id', userId)
            .maybeSingle();
        final instId = instRow?['id']?.toString();
        if (instId != null && instId.isNotEmpty) {
          final List<dynamic> catRows = await _client
              .from('instructor_categories')
              .select('category_id')
              .eq('instructor_id', instId);
          final catIds = catRows
              .map((r) => (r as Map)['category_id']?.toString() ?? '')
              .where((id) => id.isNotEmpty)
              .toList();
          if (catIds.isNotEmpty) {
            final List<dynamic> courseRows = await _client
                .from('courses')
                .select('id')
                .inFilter('category_id', catIds);
            for (final c in courseRows) {
              final cid = (c as Map)['id']?.toString();
              if (cid != null && cid.isNotEmpty) assignedCourseIds.add(cid);
            }
          }
        }
      } catch (_) {}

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
            final courseId = map['course_id']?.toString();
            if (type == 'payment' || type == 'student') return false;
            if (targetRole == 'student' || targetRole == 'admin') return false;

            // Only show broadcast notices explicitly addressed to instructors
            // OR notices tied to one of this instructor's assigned courses.
            if (courseId != null && courseId.isNotEmpty) {
              return assignedCourseIds.contains(courseId) &&
                  (targetRole == null ||
                      targetRole.isEmpty ||
                      targetRole == 'all' ||
                      targetRole == 'instructor');
            }
            return targetRole == 'instructor';
          })
          .map((item) {
            final map = Map<String, dynamic>.from(item as Map<String, dynamic>);
            final id = map['id']?.toString() ?? '';
            if (readBroadcastIds.contains(id)) {
              map['read'] = true;
            }
            return InstructorNotification.fromMap(map);
          })
          .where((n) => !n.read || n.isFeeRelated)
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

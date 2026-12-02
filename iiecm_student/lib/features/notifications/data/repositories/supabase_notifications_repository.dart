import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../../core/network/supabase_client.dart';
import '../../../auth/domain/models/auth_exception.dart';
import '../../domain/models/student_notification.dart';
import '../../domain/repositories/notifications_repository.dart';

/// Concrete Supabase repository for notifications
class SupabaseNotificationsRepository implements NotificationsRepository {
  sb.SupabaseClient get _client => AppSupabase.client;

  @override
  Future<List<StudentNotification>> getStudentNotifications({
    required String userId,
  }) async {
    if (!AppSupabase.isInitialized) {
      throw const UnconfiguredAuthException();
    }

    if (userId.trim().isEmpty) {
      return [];
    }

    try {
      // Determine student's active enrolled courses for course-scoped broadcasts
      final Set<String> enrolledCourseIds = {};
      try {
        final stuRow = await _client
            .from('students')
            .select('id')
            .eq('profile_id', userId)
            .maybeSingle();
        final stuId = stuRow?['id']?.toString();
        if (stuId != null && stuId.isNotEmpty) {
          final List<dynamic> enrollments = await _client
              .from('course_enrollments')
              .select('course_id, status')
              .eq('student_id', stuId);
          for (final e in enrollments) {
            final row = e as Map;
            if (row['status']?.toString().toLowerCase() == 'dropped') continue;
            final cid = row['course_id']?.toString();
            if (cid != null && cid.isNotEmpty) enrolledCourseIds.add(cid);
          }
        }
      } catch (_) {}

      // Query notifications targeted specifically to this student OR system-wide broadcasts (user_id IS NULL)
      final List<dynamic> response = await _client
          .from('notifications')
          .select('*')
          .or('user_id.eq.$userId,user_id.is.null')
          .order('created_at', ascending: false)
          .limit(100)
          .timeout(const Duration(seconds: 15));

      // Load per-user broadcast read receipts if available
      final Set<String> readBroadcastIds = {};
      try {
        final List<dynamic> reads = await _client
            .from('notification_reads')
            .select('notification_id')
            .eq('user_id', userId)
            .timeout(const Duration(seconds: 10));
        for (final r in reads) {
          final nid = (r as Map)['notification_id']?.toString();
          if (nid != null && nid.isNotEmpty) readBroadcastIds.add(nid);
        }
      } catch (_) {
        // Ignore if notification_reads migration has not yet been applied
      }

      return response
          .where((item) {
            final map = item as Map<String, dynamic>;
            final itemUserId = map['user_id']?.toString();
            if (itemUserId == userId) return true;
            // Filter broadcasts for student audience
            final type = map['type']?.toString().toLowerCase() ?? 'system';
            final targetRole = map['target_role']?.toString().toLowerCase();
            final courseId = map['course_id']?.toString();
            if (type == 'instructor') return false;
            if (targetRole != null &&
                targetRole.isNotEmpty &&
                targetRole != 'all' &&
                targetRole != 'student') {
              return false;
            }
            if (courseId != null &&
                courseId.isNotEmpty &&
                !enrolledCourseIds.contains(courseId)) {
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
            return StudentNotification.fromMap(map);
          })
          .where((n) => !n.read || n.isFeeRelated)
          .toList();
    } on sb.PostgrestException catch (e) {
      developer.log(
        'Supabase PostgrestException fetching notifications: ${e.message}',
        name: 'SupabaseNotificationsRepository',
        error: e,
      );
      throw GenericAuthException(
        'Could not retrieve notifications: ${e.message}',
      );
    } catch (e, stack) {
      developer.log(
        'Error fetching notifications: $e',
        name: 'SupabaseNotificationsRepository',
        error: e,
        stackTrace: stack,
      );
      if (e is SocketException || e is TimeoutException) {
        throw const AuthNetworkException(
          'Network connection timeout. Please check your internet connection.',
        );
      }
      throw GenericAuthException(e.toString());
    }
  }

  @override
  Future<void> markAsRead({
    required String notificationId,
    required String userId,
  }) async {
    if (!AppSupabase.isInitialized || notificationId.trim().isEmpty) {
      return;
    }

    try {
      try {
        await _client
            .rpc(
              'mark_notification_read',
              params: {'p_notification_id': notificationId},
            )
            .timeout(const Duration(seconds: 10));
        return;
      } catch (_) {}

      await _client
          .from('notifications')
          .update({'read': true})
          .eq('id', notificationId)
          .eq('user_id', userId)
          .timeout(const Duration(seconds: 10));
    } on sb.PostgrestException catch (e) {
      developer.log(
        'PostgrestException marking notification read: ${e.message}',
        name: 'SupabaseNotificationsRepository',
        error: e,
      );
      // Suppress RLS failure for broadcasts so UI flow is never broken
    } catch (e) {
      developer.log(
        'Error marking notification as read: $e',
        name: 'SupabaseNotificationsRepository',
        error: e,
      );
    }
  }

  @override
  Future<void> markAllAsRead({required String userId}) async {
    if (!AppSupabase.isInitialized || userId.trim().isEmpty) {
      return;
    }

    try {
      try {
        await _client
            .rpc('mark_all_notifications_read')
            .timeout(const Duration(seconds: 10));
        return;
      } catch (_) {}

      await _client
          .from('notifications')
          .update({'read': true})
          .eq('user_id', userId)
          .eq('read', false)
          .timeout(const Duration(seconds: 10));
    } on sb.PostgrestException catch (e) {
      developer.log(
        'PostgrestException marking all notifications read: ${e.message}',
        name: 'SupabaseNotificationsRepository',
        error: e,
      );
    } catch (e) {
      developer.log(
        'Error marking all notifications as read: $e',
        name: 'SupabaseNotificationsRepository',
        error: e,
      );
    }
  }
}

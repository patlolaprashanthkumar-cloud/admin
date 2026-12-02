import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../../curriculum/domain/models/curriculum_models.dart';
import '../../domain/models/course_recorded_video.dart';
import '../../domain/models/live_class_model.dart';

class SupabaseLiveClassRepository {
  final SupabaseClient? _injectedClient;

  SupabaseLiveClassRepository({SupabaseClient? client})
      : _injectedClient = client;

  SupabaseClient get _client => _injectedClient ?? AppSupabase.client;

  bool get _hasClient => _injectedClient != null || AppSupabase.isInitialized;

  /// Fetches all live classes for courses assigned to or taught by this instructor
  Future<List<LiveClassModel>> getLiveClasses(String instructorId) async {
    if (!_hasClient) return const [];
    try {
      final rows = await _client
          .from('live_classes')
          .select('*')
          .eq('instructor_id', instructorId)
          .order('scheduled_at', ascending: false);

      return rows.map((r) => LiveClassModel.fromJson(r)).toList();
    } catch (e) {
      developer.log('Error fetching live classes: $e');
      rethrow;
    }
  }

  /// Fetches all recorded videos belonging to [courseId] from course_recorded_videos,
  /// completed live_classes with recordings, and module video lessons (deduplicated by URL).
  Future<List<CourseRecordedVideo>> getCourseRecordedVideos(
    String courseId,
  ) async {
    if (!_hasClient || courseId.isEmpty) return const [];
    final results = <CourseRecordedVideo>[];
    final seenUrls = <String>{};

    try {
      final rows = await _client
          .from('course_recorded_videos')
          .select('*')
          .eq('course_id', courseId)
          .order('created_at', ascending: false);
      for (final r in rows) {
        final v = CourseRecordedVideo.fromJson(Map<String, dynamic>.from(r));
        if (v.videoUrl.isNotEmpty && seenUrls.add(v.videoUrl)) {
          results.add(v);
        }
      }
    } catch (e) {
      developer.log('course_recorded_videos query skipped: $e');
    }

    try {
      final liveRows = await _client
          .from('live_classes')
          .select('*')
          .eq('course_id', courseId)
          .not('recording_url', 'is', null)
          .order('scheduled_at', ascending: false);
      for (final r in liveRows) {
        final url = r['recording_url']?.toString().trim() ?? '';
        if (url.isNotEmpty && seenUrls.add(url)) {
          results.add(
            CourseRecordedVideo(
              id: 'live_${r['id']}',
              courseId: courseId,
              liveClassId: r['id']?.toString(),
              title: r['title']?.toString() ?? 'Recorded Live Session',
              videoUrl: url,
              durationMinutes: (r['duration_minutes'] as num?)?.toInt() ?? 0,
              uploaderName: r['instructor_name']?.toString() ?? 'Faculty Member',
              createdAt: r['scheduled_at'] != null
                  ? DateTime.tryParse(r['scheduled_at'].toString()) ??
                      DateTime.now()
                  : DateTime.now(),
            ),
          );
        }
      }
    } catch (_) {}

    try {
      final modules = await _client
          .from('course_modules')
          .select('id')
          .eq('course_id', courseId);
      final modIds = modules
          .map((m) => m['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      if (modIds.isNotEmpty) {
        final lessonRows = await _client
            .from('course_lessons')
            .select('*')
            .inFilter('module_id', modIds)
            .eq('type', 'video')
            .order('created_at', ascending: false);
        for (final l in lessonRows) {
          final url = l['content_url']?.toString().trim() ?? '';
          if (url.isNotEmpty && seenUrls.add(url)) {
            results.add(
              CourseRecordedVideo(
                id: 'lesson_${l['id']}',
                courseId: courseId,
                moduleId: l['module_id']?.toString(),
                title: l['title']?.toString() ?? 'Recorded Lecture',
                videoUrl: url,
                durationMinutes: (l['duration_minutes'] as num?)?.toInt() ?? 0,
                createdAt: l['created_at'] != null
                    ? DateTime.tryParse(l['created_at'].toString()) ??
                        DateTime.now()
                    : DateTime.now(),
              ),
            );
          }
        }
      }
    } catch (_) {}

    results.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return results;
  }

  /// Fetches all recorded videos across multiple assigned [courseIds], sorted newest-first.
  Future<List<CourseRecordedVideo>> getCourseRecordedVideosForCourses(
    List<String> courseIds,
  ) async {
    if (!_hasClient || courseIds.isEmpty) return const [];
    final all = <CourseRecordedVideo>[];
    final seenUrls = <String>{};

    for (final cid in courseIds) {
      final items = await getCourseRecordedVideos(cid);
      for (final item in items) {
        final dedupKey = '${item.courseId}|${item.videoUrl}';
        if (seenUrls.add(dedupKey)) {
          all.add(item);
        }
      }
    }

    all.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return all;
  }

  /// Schedules a new live session with meeting link and notifies enrolled students
  Future<LiveClassModel> scheduleLiveClass(LiveClassModel session) async {
    try {
      final res = await _client
          .from('live_classes')
          .insert(session.toJson())
          .select()
          .single();
      final created = LiveClassModel.fromJson(res);

      try {
        await _client.rpc(
          'dispatch_course_notification',
          params: {
            'p_course_id': created.courseId,
            'p_title': 'New Live Class: ${created.title}',
            'p_message':
                '${created.instructorName} scheduled a live session for ${created.courseName}. Join using the class link.',
            'p_type': 'class',
            'p_priority': 'high',
            'p_action_url': created.meetingLink,
            'p_include_instructor': false,
          },
        );
      } catch (e) {
        developer.log('Notification dispatch skipped: $e');
      }

      return created;
    } catch (e) {
      developer.log('Error scheduling live class: $e');
      rethrow;
    }
  }

  /// Updates the live meeting link for an upcoming or active session
  Future<void> updateMeetingLink(String sessionId, String meetingLink) async {
    try {
      await _client
          .from('live_classes')
          .update({
            'meeting_link': meetingLink.trim(),
            'status': 'upcoming',
          })
          .eq('id', sessionId);
    } catch (e) {
      developer.log('Error updating meeting link: $e');
      rethrow;
    }
  }

  /// Publishes a recorded video under [courseId], optionally linking it to [sessionId]
  /// and/or adding an immutable video lesson under [targetModuleId], and notifies students.
  Future<void> uploadCourseRecordedVideo({
    required String courseId,
    required String title,
    required String recordingUrl,
    String? sessionId,
    String? targetModuleId,
    int durationMinutes = 60,
    String uploaderName = 'Faculty Member',
  }) async {
    final trimmedUrl = recordingUrl.trim();
    final trimmedTitle = title.trim().isNotEmpty ? title.trim() : 'Recorded Class Video';

    var savedAnywhere = false;

    // 1. Insert into course_recorded_videos so it appears under the course's Recorded Videos
    try {
      await _client.from('course_recorded_videos').insert({
        'course_id': courseId,
        if (targetModuleId != null && targetModuleId.isNotEmpty)
          'module_id': targetModuleId,
        if (sessionId != null && sessionId.isNotEmpty)
          'live_class_id': sessionId,
        'title': trimmedTitle,
        'video_url': trimmedUrl,
        'duration_minutes': durationMinutes,
        'uploaded_by': _client.auth.currentUser?.id,
        'uploader_name': uploaderName,
      });
      savedAnywhere = true;
    } catch (e) {
      developer.log('Error inserting into course_recorded_videos: $e');
      if (sessionId == null || sessionId.isEmpty) {
        rethrow;
      }
    }

    // 2. If attached to a live session, update live_classes record
    if (sessionId != null && sessionId.isNotEmpty) {
      try {
        await _client
            .from('live_classes')
            .update({
              'recording_url': trimmedUrl,
              'status': 'completed',
            })
            .eq('id', sessionId);
        savedAnywhere = true;
      } catch (e) {
        developer.log('Error updating live_classes recording_url: $e');
        if (!savedAnywhere) rethrow;
      }
    }

    // 3. If target module is selected, also add recorded lesson to curriculum
    if (targetModuleId != null && targetModuleId.isNotEmpty) {
      final newLesson = CourseLessonModel(
        id: '',
        moduleId: targetModuleId,
        title: 'Recorded: $trimmedTitle',
        durationMinutes: durationMinutes,
        type: 'video',
        contentUrl: trimmedUrl,
        createdAt: DateTime.now(),
      );
      await _client.from('course_lessons').insert(newLesson.toJson());
      savedAnywhere = true;
    }

    // 4. Notify enrolled students about published recording
    if (courseId.isNotEmpty) {
      try {
        await _client.rpc(
          'dispatch_course_notification',
          params: {
            'p_course_id': courseId,
            'p_title': 'Class Recording Available: $trimmedTitle',
            'p_message':
                'A recorded video ("$trimmedTitle") has been published under your course Recorded Videos.',
            'p_type': 'course',
            'p_priority': 'medium',
            'p_action_url': '/courses/$courseId',
            'p_include_instructor': false,
          },
        );
      } catch (_) {}
    }
  }

  /// Legacy session wrapper delegating to [uploadCourseRecordedVideo].
  Future<void> uploadSessionRecording({
    required String sessionId,
    required String recordingUrl,
    String? targetModuleId,
    String? sessionTitle,
    int? durationMinutes,
    String? courseId,
  }) async {
    var resolvedCourseId = courseId ?? '';
    var resolvedTitle = sessionTitle ?? '';
    if (resolvedCourseId.isEmpty) {
      final existing = await _client
          .from('live_classes')
          .select('course_id, title')
          .eq('id', sessionId)
          .maybeSingle();
      resolvedCourseId = existing?['course_id']?.toString() ?? '';
      if (resolvedTitle.isEmpty) {
        resolvedTitle = existing?['title']?.toString() ?? 'Live Session';
      }
    }

    await uploadCourseRecordedVideo(
      courseId: resolvedCourseId,
      title: resolvedTitle.isNotEmpty ? resolvedTitle : 'Live Session',
      recordingUrl: recordingUrl,
      sessionId: sessionId,
      targetModuleId: targetModuleId,
      durationMinutes: durationMinutes ?? 60,
    );
  }
}

import '../../auth/domain/models/student_profile.dart';
import '../../dashboard/domain/models/student_dashboard_data.dart';
import '../../notifications/presentation/providers/notifications_state.dart';
import '../../../core/network/supabase_client.dart';

class StudentAiReply {
  final String text;
  final String? actionLabel;
  final String? actionRoute;

  const StudentAiReply({
    required this.text,
    this.actionLabel,
    this.actionRoute,
  });
}

class StudentAiAssistantService {
  static Future<StudentAiReply> ask({
    required String question,
    required StudentProfile? student,
    required StudentDashboardData? dashboard,
    required NotificationsState notifications,
    List<Map<String, String>> history = const [],
  }) async {
    final normalized = question.trim().toLowerCase();

    // Build structured live context for optional Edge Function
    final enrolled = dashboard?.enrolledCourses ?? const [];
    final nextSession = dashboard?.nextScheduledSession;
    final liveContext = {
      'studentName': student?.fullName ?? 'Student',
      'preferredCategory': student?.preferredCategory ?? 'General',
      'enrolledCoursesCount': enrolled.length,
      'enrolledCourses': enrolled
          .take(8)
          .map(
            (c) => {
              'title': c.title,
              'format': c.format,
              'status': c.enrollmentStatus,
            },
          )
          .toList(),
      'hasNextSession': nextSession != null,
      'nextSession': nextSession == null
          ? null
          : {
              'title': nextSession.title,
              'course': nextSession.courseName,
              'scheduledAt': nextSession.scheduledAt.toIso8601String(),
              'hasLink': (nextSession.meetingLink ?? '').isNotEmpty,
            },
      'pendingAssignmentsCount': dashboard?.pendingAssignmentsCount ?? 0,
      'upcomingAssessmentsCount': dashboard?.upcomingAssessmentsCount ?? 0,
      'unreadNotifications': notifications.unreadCount,
    };

    // Attempt live generative AI Edge Function if deployed and configured
    if (AppSupabase.isInitialized) {
      try {
        final response = await AppSupabase.client.functions
            .invoke(
              'ai-role-assistant',
              body: {
                'role': 'student',
                'message': question,
                'history': history.take(6).toList(),
                'context': liveContext,
              },
            )
            .timeout(const Duration(seconds: 6));
        final data = response.data;
        if (response.status == 200 &&
            data is Map &&
            data['reply'] != null &&
            data['reply'].toString().trim().isNotEmpty) {
          return StudentAiReply(
            text: data['reply'].toString().trim(),
            actionLabel: data['actionLabel']?.toString(),
            actionRoute: data['actionRoute']?.toString(),
          );
        }
      } catch (_) {
        // Fallback seamlessly to local role-aware assistant engine
      }
    }

    return _buildLocalReply(
      normalized: normalized,
      student: student,
      dashboard: dashboard,
      notifications: notifications,
    );
  }

  static StudentAiReply _buildLocalReply({
    required String normalized,
    required StudentProfile? student,
    required StudentDashboardData? dashboard,
    required NotificationsState notifications,
  }) {
    final name = student?.fullName ?? 'Student';

    if (normalized.contains('class') ||
        normalized.contains('live') ||
        normalized.contains('schedule') ||
        normalized.contains('meeting') ||
        normalized.contains('link')) {
      final next = dashboard?.nextScheduledSession;
      if (next == null) {
        return const StudentAiReply(
          text:
              'You do not have any upcoming live classes scheduled right now. When your instructor or admin schedules one, you will see it on your Dashboard and receive a notification with the class link.',
          actionLabel: 'Go to Dashboard',
          actionRoute: '/',
        );
      }
      final linkInfo = (next.meetingLink != null && next.meetingLink!.isNotEmpty)
          ? 'A join class link is attached.'
          : 'The class link will appear on the session card before start time.';
      return StudentAiReply(
        text:
            'Your next scheduled live session is "${next.title}" for ${next.courseName} with ${next.instructorName}. $linkInfo Tap the class card on your Dashboard to copy/open the link.',
        actionLabel: 'View Upcoming Classes',
        actionRoute: '/',
      );
    }

    if (normalized.contains('course') ||
        normalized.contains('module') ||
        normalized.contains('lesson') ||
        normalized.contains('video') ||
        normalized.contains('recorded') ||
        normalized.contains('progress')) {
      final courses = dashboard?.enrolledCourses ?? const [];
      if (courses.isEmpty) {
        return const StudentAiReply(
          text:
              'You currently do not have active enrolled courses visible. Once the administrator enrolls you into a course, all modules, recorded videos, PDFs, and study materials will appear under My Courses.',
          actionLabel: 'Open My Courses',
          actionRoute: '/courses',
        );
      }
      final names = courses
          .take(3)
          .map((c) => '${c.title} (${c.format})')
          .join(', ');
      return StudentAiReply(
        text:
            'Hi $name, you are enrolled in ${courses.length} course(s): $names. Open any course to view its modules, watch recorded lectures, download PDFs, and mark lessons complete.',
        actionLabel: 'Open My Courses',
        actionRoute: '/courses',
      );
    }

    if (normalized.contains('assign') ||
        normalized.contains('submit') ||
        normalized.contains('homework') ||
        normalized.contains('project')) {
      return const StudentAiReply(
        text:
            'To complete an assignment: go to Assignments, select the task to read instructions and deadline, enter your written response or deliverable notes, and submit. You can revise your response until faculty evaluates it, then view your score in Results.',
        actionLabel: 'Open Assignments',
        actionRoute: '/assignments',
      );
    }

    if (normalized.contains('exam') ||
        normalized.contains('quiz') ||
        normalized.contains('assess') ||
        normalized.contains('result') ||
        normalized.contains('score') ||
        normalized.contains('grade')) {
      return const StudentAiReply(
        text:
            'Timed MCQ assessments and quizzes are available in the Assessments tab. Once submitted, your scores, pass status, and faculty evaluation feedback appear under Results & Transcripts.',
        actionLabel: 'Open Assessments',
        actionRoute: '/assessments',
      );
    }

    if (normalized.contains('fee') ||
        normalized.contains('pay') ||
        normalized.contains('invoice') ||
        normalized.contains('receipt') ||
        normalized.contains('tuition')) {
      return const StudentAiReply(
        text:
            'You can check pending tuition fee requests, make online payments via Razorpay, and download digital payment receipts inside the Payments & Invoices screen (accessible from Profile or Dashboard).',
        actionLabel: 'Open Payments',
        actionRoute: '/payments',
      );
    }

    if (normalized.contains('notif') ||
        normalized.contains('alert') ||
        normalized.contains('bulletin') ||
        normalized.contains('unread')) {
      final unread = notifications.unreadCount;
      return StudentAiReply(
        text: unread > 0
            ? 'You currently have $unread unread notification(s) including class schedule alerts and institutional updates. Open Notifications to review and mark them read.'
            : 'All your notifications are caught up (${notifications.notifications.length} total). New class schedules, fee alerts, and notices appear in Notifications in real time.',
        actionLabel: 'Open Notifications',
        actionRoute: '/notifications',
      );
    }

    if (normalized.contains('faq') || normalized.contains('help')) {
      return const StudentAiReply(
        text:
            'You can browse categorized answers to common questions about courses, live classes, assignments, assessments, and fee payments in the Student FAQ Center.',
        actionLabel: 'Open Student FAQ',
        actionRoute: '/faq',
      );
    }

    return StudentAiReply(
      text:
          'Hello $name! I am your IIECM Student AI Assistant.\n\nI can help you with:\n• Upcoming live classes & class links (${dashboard?.nextScheduledSession != null ? "1 next session scheduled" : "none upcoming"})\n• Enrolled courses & progress (${dashboard?.enrolledCourses.length ?? 0} active)\n• Assignments (${dashboard?.pendingAssignmentsCount ?? 0} pending), assessments & results\n• Tuition fee payments & invoices\n• Notifications (${notifications.unreadCount} unread)\n\nAsk a question or pick one of the quick prompts below!',
    );
  }
}

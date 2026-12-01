import '../../../core/network/supabase_client.dart';
import '../../auth/domain/models/instructor_user.dart';
import '../../categories/domain/models/assigned_category.dart';
import '../../live_classes/domain/models/live_class_model.dart';
import '../../notifications/presentation/providers/instructor_notifications_provider.dart';
import '../../students/domain/models/enrolled_student_model.dart';

class InstructorAiReply {
  final String text;
  final int? navigateTabIndex;

  const InstructorAiReply({
    required this.text,
    this.navigateTabIndex,
  });
}

class InstructorAiAssistantService {
  static Future<InstructorAiReply> ask({
    required String question,
    required InstructorUser? instructor,
    required List<AssignedCategory> categories,
    required List<LiveClassModel> liveClasses,
    required List<EnrolledStudentModel> students,
    required InstructorNotificationsState notifications,
    List<Map<String, String>> history = const [],
  }) async {
    final normalized = question.trim().toLowerCase();

    final liveContext = {
      'instructorName': instructor?.fullName ?? 'Instructor',
      'specialization': instructor?.specialization ?? '',
      'assignedCategoriesCount': categories.length,
      'assignedCategories': categories.map((c) => c.name).toList(),
      'liveClassesCount': liveClasses.length,
      'upcomingClasses': liveClasses
          .where((c) => c.isUpcoming)
          .take(5)
          .map(
            (c) => {
              'title': c.title,
              'course': c.courseName,
              'scheduledAt': c.scheduledAt.toIso8601String(),
              'hasLink': (c.meetingLink ?? '').isNotEmpty,
            },
          )
          .toList(),
      'enrolledStudentsCount': students.length,
      'unreadNotifications': notifications.unreadCount,
    };

    if (AppSupabase.isInitialized) {
      try {
        final response = await AppSupabase.client.functions
            .invoke(
              'ai-role-assistant',
              body: {
                'role': 'instructor',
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
          return InstructorAiReply(text: data['reply'].toString().trim());
        }
      } catch (_) {}
    }

    return _buildLocalReply(
      normalized: normalized,
      instructor: instructor,
      categories: categories,
      liveClasses: liveClasses,
      students: students,
      notifications: notifications,
    );
  }

  static InstructorAiReply _buildLocalReply({
    required String normalized,
    required InstructorUser? instructor,
    required List<AssignedCategory> categories,
    required List<LiveClassModel> liveClasses,
    required List<EnrolledStudentModel> students,
    required InstructorNotificationsState notifications,
  }) {
    final name = instructor?.fullName ?? 'Faculty';

    if (normalized.contains('categor') ||
        normalized.contains('access') ||
        normalized.contains('assign') && normalized.contains('me')) {
      if (categories.isEmpty) {
        return const InstructorAiReply(
          text:
              'You do not have any course categories assigned yet. Categories are strictly scoped by the Institution Admin; contact Admin to assign categories to your faculty profile.',
          navigateTabIndex: 1,
        );
      }
      final catNames = categories.map((c) => c.name).join(', ');
      return InstructorAiReply(
        text:
            'You are currently assigned to ${categories.length} category/categories: $catNames. Open the Curriculum tab to manage modules and lessons inside courses belonging to these categories.',
        navigateTabIndex: 1,
      );
    }

    if (normalized.contains('live') ||
        normalized.contains('class') ||
        normalized.contains('schedule') ||
        normalized.contains('link') ||
        normalized.contains('session')) {
      final upcoming = liveClasses.where((c) => c.isUpcoming).toList();
      final nextSummary = upcoming.isEmpty
          ? 'You have no upcoming live sessions scheduled.'
          : 'You have ${upcoming.length} upcoming live session(s). Next: "${upcoming.first.title}" (${upcoming.first.courseName}).';
      return InstructorAiReply(
        text:
            '$nextSummary\n\nWhen scheduling a live class, a valid Class Link * is mandatory and enrolled students are notified automatically. After the class finishes, use "Upload Recording" to publish the video into a course module.',
        navigateTabIndex: 2,
      );
    }

    if (normalized.contains('video') ||
        normalized.contains('edit') ||
        normalized.contains('immut') ||
        normalized.contains('delete') ||
        normalized.contains('upload') ||
        normalized.contains('media') ||
        normalized.contains('curriculum') ||
        normalized.contains('lesson')) {
      return const InstructorAiReply(
        text:
            'In the Curriculum tab, select a course inside your assigned categories to add Modules and Lessons. You can select videos, PDFs, images, or documents directly from your device.\n\nNote: Recorded video lessons are append-only/immutable once uploaded so student viewing history stays protected; non-video resources can be updated normally.',
        navigateTabIndex: 1,
      );
    }

    if (normalized.contains('student') ||
        normalized.contains('roster') ||
        normalized.contains('enroll')) {
      return InstructorAiReply(
        text:
            'There are currently ${students.length} enrolled student(s) across your assigned categories. Open the Students tab to search, inspect progress, and view contact details.',
        navigateTabIndex: 3,
      );
    }

    if (normalized.contains('notif') || normalized.contains('alert')) {
      return InstructorAiReply(
        text:
            'You have ${notifications.unreadCount} unread notification(s) (${notifications.items.length} total). Tap the bell icon in the top bar anytime to read schedule alerts and institutional broadcasts.',
      );
    }

    return InstructorAiReply(
      text:
          'Hello Dr. $name! I am your IIECM Faculty AI Assistant.\n\nLive summary:\n• Assigned Categories: ${categories.length}\n• Scheduled Live Classes: ${liveClasses.length}\n• Enrolled Students: ${students.length}\n• Unread Notifications: ${notifications.unreadCount}\n\nAsk me about curriculum uploads, scheduling live classes, category permissions, or student rosters.',
    );
  }
}

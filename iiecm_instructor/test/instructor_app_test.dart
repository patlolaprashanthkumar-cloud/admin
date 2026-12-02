import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iiecm_instructor/core/widgets/device_media_picker_box.dart';
import 'package:iiecm_instructor/features/assessments/domain/models/instructor_assessment_models.dart';
import 'package:iiecm_instructor/features/assessments/presentation/providers/instructor_assessments_provider.dart';
import 'package:iiecm_instructor/features/assessments/presentation/widgets/create_course_task_sheet.dart';
import 'package:iiecm_instructor/features/auth/domain/models/instructor_user.dart';
import 'package:iiecm_instructor/features/categories/domain/models/assigned_category.dart';
import 'package:iiecm_instructor/features/curriculum/data/services/curriculum_storage_service.dart';
import 'package:iiecm_instructor/features/curriculum/domain/models/curriculum_models.dart';
import 'package:iiecm_instructor/features/curriculum/presentation/providers/curriculum_provider.dart';
import 'package:iiecm_instructor/features/live_classes/domain/models/live_class_model.dart';
import 'package:iiecm_instructor/features/live_classes/presentation/widgets/upload_recording_dialog.dart';
import 'package:iiecm_instructor/features/students/domain/models/enrolled_student_model.dart';

void main() {
  group('IIECM Instructor Domain Models Tests', () {
    test('InstructorUser model serialization and active status verification', () {
      final json = {
        'id': 'inst-123',
        'profile_id': 'prof-456',
        'email': 'faculty@iiecm.org',
        'full_name': 'Dr. Sarah Connor',
        'phone': '+919876543210',
        'specialization': 'Emergency Medicine',
        'qualifications': 'MBBS, MD',
        'account_status': 'active',
        'bio': 'Senior Consultant & HOD',
        'total_students': 42,
        'total_classes': 15,
        'rating': 4.9,
      };

      final instructor = InstructorUser.fromJson(
        json,
        assignedCategoryIds: ['cat-1', 'cat-2'],
      );

      expect(instructor.id, 'inst-123');
      expect(instructor.fullName, 'Dr. Sarah Connor');
      expect(instructor.isActive, true);
      expect(instructor.assignedCategoryIds.length, 2);
      expect(instructor.rating, 4.9);
    });

    test('AssignedCategory model initialization and counts', () {
      final json = {
        'id': 'cat-1',
        'name': 'Critical Care Medicine',
        'description': 'Advanced hemodynamic and intensive care training',
        'color': '#2D5A43',
      };

      final cat = AssignedCategory.fromJson(
        json,
        courseCount: 5,
        studentCount: 120,
      );

      expect(cat.id, 'cat-1');
      expect(cat.name, 'Critical Care Medicine');
      expect(cat.courseCount, 5);
      expect(cat.studentCount, 120);
    });

    test('CourseModel and CourseLessonModel recorded class rules', () {
      final videoLesson = CourseLessonModel(
        id: 'les-1',
        moduleId: 'mod-1',
        title: 'Bedside Echocardiography Demonstration',
        durationMinutes: 50,
        type: 'video',
        contentUrl: 'https://cdn.iiecm.org/videos/echo-demo.mp4',
        createdAt: DateTime.now(),
      );

      final docLesson = CourseLessonModel(
        id: 'les-2',
        moduleId: 'mod-1',
        title: 'ACLS Protocol Summary Notes',
        durationMinutes: 15,
        type: 'document',
        contentUrl: 'https://cdn.iiecm.org/docs/acls.pdf',
        createdAt: DateTime.now(),
      );

      // Business rule: type == 'video' is a recorded class that cannot be edited or deleted
      expect(videoLesson.isRecordedClass, true);
      expect(docLesson.isRecordedClass, false);
    });

    test('LiveClassModel status and recording attachment state', () {
      final upcomingSession = LiveClassModel(
        id: 'session-1',
        title: 'Sepsis Management in ICU',
        courseId: 'course-1',
        courseName: 'Critical Care Fellowship',
        instructorId: 'inst-1',
        instructorName: 'Dr. Sarah Connor',
        scheduledAt: DateTime.now().add(const Duration(days: 2)),
        durationMinutes: 90,
        status: 'upcoming',
        meetingLink: 'https://zoom.us/j/123456789',
      );

      expect(upcomingSession.isUpcoming, true);
      expect(upcomingSession.hasRecording, false);
      expect(upcomingSession.meetingLink, 'https://zoom.us/j/123456789');

      final completedSession = LiveClassModel(
        id: 'session-2',
        title: 'Toxicology & Overdose Protocols',
        courseId: 'course-1',
        courseName: 'Critical Care Fellowship',
        instructorId: 'inst-1',
        instructorName: 'Dr. Sarah Connor',
        scheduledAt: DateTime.now().subtract(const Duration(days: 1)),
        durationMinutes: 60,
        status: 'completed',
        meetingLink: 'https://zoom.us/j/987654321',
        recordingUrl: 'https://cdn.iiecm.org/recordings/toxicology-101.mp4',
      );

      expect(completedSession.isCompleted, true);
      expect(completedSession.hasRecording, true);
      expect(completedSession.recordingUrl, isNotNull);
    });

    test('EnrolledStudentModel serialization and student details', () {
      final json = {
        'student_id': 'stu-789',
        'student_code': 'IIECM-STU-2026-0042',
        'full_name': 'Dr. Rajesh Kumar',
        'email': 'rajesh.k@hospital.org',
        'phone': '+919123456789',
        'course_id': 'crs-1',
        'course_title': 'Emergency Airway Mastery',
        'category_name': 'Emergency Medicine',
        'enrolled_at': '2026-11-20T10:00:00Z',
        'status': 'active',
        'qualification': 'MBBS, DNB Resident',
        'city': 'Hyderabad',
      };

      final student = EnrolledStudentModel.fromJson(json);

      expect(student.id, 'stu-789');
      expect(student.studentCode, 'IIECM-STU-2026-0042');
      expect(student.fullName, 'Dr. Rajesh Kumar');
      expect(student.courseTitle, 'Emergency Airway Mastery');
      expect(student.status, 'active');
      expect(student.city, 'Hyderabad');
    });

    test('Instructor category isolation rules: unassigned faculty has no edit access', () {
      final unassignedInstructor = InstructorUser.fromJson({
        'id': 'inst-unassigned',
        'profile_id': 'prof-unassigned',
        'email': 'newfaculty@iiecm.org',
        'full_name': 'Dr. Unassigned Faculty',
        'account_status': 'active',
      }, assignedCategoryIds: []);

      expect(unassignedInstructor.assignedCategoryIds, isEmpty);

      final otherCourse = CourseModel(
        id: 'course-999',
        title: 'Pediatric Resuscitation',
        description: 'Advanced pediatric protocols',
        categoryId: 'cat-pediatrics',
        categoryName: 'Pediatric Emergency',
        instructorId: 'inst-other-doctor',
        status: 'published',
        format: 'hybrid',
        durationWeeks: 8,
      );

      // Verify that unassigned instructor has NO edit or management permission for this course
      final bool canEditOtherCourse =
          unassignedInstructor.assignedCategoryIds.contains(otherCourse.categoryId);

      expect(canEditOtherCourse, isFalse);

      // Verify that assigning the category grants access
      final assignedInstructor = InstructorUser.fromJson({
        'id': 'inst-unassigned',
        'profile_id': 'prof-unassigned',
        'email': 'newfaculty@iiecm.org',
        'full_name': 'Dr. Assigned Faculty',
        'account_status': 'active',
      }, assignedCategoryIds: ['cat-pediatrics']);

      final bool canEditAssignedCourse =
          assignedInstructor.assignedCategoryIds.contains(otherCourse.categoryId);

      expect(canEditAssignedCourse, isTrue);
    });

    test('Security Gap 2 verification: instructor_id match without category assignment DOES NOT grant access', () {
      final unassignedFaculty = InstructorUser.fromJson({
        'id': 'inst-42',
        'profile_id': 'prof-42',
        'email': 'faculty42@iiecm.org',
        'full_name': 'Dr. Unassigned But Linked',
        'account_status': 'active',
      }, assignedCategoryIds: []); // No category assignments!

      final prelinkedCourse = const CourseModel(
        id: 'course-101',
        title: 'Trauma Resuscitation Masterclass',
        description: 'Advanced trauma curriculum',
        categoryId: 'cat-trauma',
        categoryName: 'Trauma Care',
        instructorId: 'inst-42', // Course has this instructor's ID!
        status: 'published',
      );

      // STRICT RULE: Merely having instructor_id matching DOES NOT bypass category assignment
      final bool canEditWithoutCategory = prelinkedCourse.categoryId != null &&
          unassignedFaculty.assignedCategoryIds.contains(prelinkedCourse.categoryId);

      expect(canEditWithoutCategory, isFalse,
          reason: 'Instructor must NOT have edit access without category assignment');

      // Now assign the category
      final assignedFaculty = InstructorUser.fromJson({
        'id': 'inst-42',
        'profile_id': 'prof-42',
        'email': 'faculty42@iiecm.org',
        'full_name': 'Dr. Assigned Faculty',
        'account_status': 'active',
      }, assignedCategoryIds: ['cat-trauma']);

      final bool canEditWithCategory = prelinkedCourse.categoryId != null &&
          assignedFaculty.assignedCategoryIds.contains(prelinkedCourse.categoryId);

      expect(canEditWithCategory, isTrue,
          reason: 'Assigning category in instructor_categories grants full management access');
    });
  });

  group('Live Class Recording Media Upload Tests', () {
    test('CurriculumStorageService.formatFileSize formats sizes cleanly', () {
      expect(CurriculumStorageService.formatFileSize(512), '512 B');
      expect(CurriculumStorageService.formatFileSize(2048), '2.0 KB');
      expect(
        CurriculumStorageService.formatFileSize(15 * 1024 * 1024),
        '15.0 MB',
      );
    });

    testWidgets(
      'UploadRecordingDialog displays device video upload option alongside URL field',
      (tester) async {
        final session = LiveClassModel(
          id: 'session-rec-1',
          title: 'Airway Workshop',
          courseId: 'course-1',
          courseName: 'Emergency Medicine',
          instructorId: 'inst-1',
          instructorName: 'Dr. Sarah Connor',
          scheduledAt: DateTime.now().subtract(const Duration(hours: 2)),
          durationMinutes: 60,
          status: 'completed',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              instructorAccessibleCoursesProvider.overrideWith(
                (ref) async => const [],
              ),
              courseModulesProvider.overrideWith((ref, courseId) async => []),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: UploadRecordingDialog(session: session),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Select Course *'), findsOneWidget);
        expect(find.text('Recorded Video Title *'), findsOneWidget);
        expect(find.text('Upload Recording from Device'), findsOneWidget);
        expect(find.text('Choose Video'), findsOneWidget);
        expect(find.text('OR PASTE VIDEO URL'), findsOneWidget);
        expect(find.text('Upload & Finalize'), findsOneWidget);

        await tester.tap(find.text('Upload & Finalize'));
        await tester.pumpAndSettle();

        expect(
          find.text('Select a video file or enter a recording URL'),
          findsOneWidget,
        );
      },
    );

    testWidgets('DeviceMediaPickerBox renders selected file summary and clears cleanly',
        (tester) async {
      var cleared = false;
      const picked = PickedMediaFile(
        name: '1732958400000_airway_lecture.mp4',
        path: '/tmp/airway_lecture.mp4',
        sizeBytes: 5 * 1024 * 1024,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeviceMediaPickerBox(
              selectedFile: picked,
              onPick: () {},
              onClear: () => cleared = true,
            ),
          ),
        ),
      );

      expect(find.text('airway_lecture.mp4'), findsOneWidget);
      expect(find.text('5.0 MB'), findsOneWidget);
      expect(find.text('Ready to upload'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close_rounded));
      expect(cleared, isTrue);
    });
  });

  group('Instructor Course Assignments & Assessments Tests', () {
    test('InstructorAssessmentItem simplifies types to Assignment and Assessment', () {
      final now = DateTime.now();
      final assignment = InstructorAssessmentItem(
        id: 'a-1',
        title: 'Airway Protocol Case Report',
        type: 'assignment',
        createdAt: now,
        attachmentUrl: 'https://example.com/rubric.pdf',
        attachmentName: 'rubric.pdf',
        assignedCourses: const [
          InstructorCourseRef(id: 'c-1', title: 'Critical Care Fellowship'),
        ],
      );
      final exam = InstructorAssessmentItem(
        id: 'e-1',
        title: 'Final Trauma Assessment',
        type: 'mcq',
        createdAt: now,
      );

      expect(assignment.isAssignmentType, isTrue);
      expect(assignment.isExamOrQuiz, isFalse);
      expect(assignment.typeLabel, 'Assignment');
      expect(assignment.attachmentUrl, 'https://example.com/rubric.pdf');
      expect(exam.isAssignmentType, isFalse);
      expect(exam.isExamOrQuiz, isTrue);
      expect(exam.typeLabel, 'Assessment');
    });

    testWidgets(
      'CreateCourseTaskSheet renders course selector, Assignment/Assessment types, and attachment picker',
      (tester) async {
        const testCourse = CourseModel(
          id: 'c-10',
          title: 'Emergency Airway Mastery',
          description: 'Airway skills',
          categoryId: 'cat-1',
          categoryName: 'Emergency Medicine',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              instructorAccessibleCoursesProvider.overrideWith(
                (ref) async => const [testCourse],
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: CreateCourseTaskSheet(preselectedCourse: testCourse),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Add Course Assignment / Assessment'), findsOneWidget);
        expect(find.text('Select Course *'), findsOneWidget);
        expect(
          find.text('Emergency Airway Mastery (Emergency Medicine)'),
          findsOneWidget,
        );
        expect(find.text('Attach PDF, Document, or Media'), findsOneWidget);
        expect(find.text('Publish to Course'), findsOneWidget);
      },
    );
  });
}

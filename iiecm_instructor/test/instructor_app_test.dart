import 'package:flutter_test/flutter_test.dart';
import 'package:iiecm_instructor/features/auth/domain/models/instructor_user.dart';
import 'package:iiecm_instructor/features/categories/domain/models/assigned_category.dart';
import 'package:iiecm_instructor/features/curriculum/domain/models/curriculum_models.dart';
import 'package:iiecm_instructor/features/live_classes/domain/models/live_class_model.dart';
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
}

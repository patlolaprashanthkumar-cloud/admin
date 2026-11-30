import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iiecm_instructor/features/auth/domain/models/instructor_user.dart';
import 'package:iiecm_instructor/features/auth/presentation/providers/auth_provider.dart';
import 'package:iiecm_instructor/features/curriculum/domain/models/curriculum_models.dart';
import 'package:iiecm_instructor/features/curriculum/presentation/providers/curriculum_provider.dart';
import 'package:iiecm_instructor/features/curriculum/presentation/screens/course_detail_screen.dart';
import 'package:iiecm_instructor/features/curriculum/presentation/widgets/add_lesson_sheet.dart';

class FakeAuthStateNotifier extends StateNotifier<AsyncValue<InstructorUser?>>
    implements AuthStateNotifier {
  FakeAuthStateNotifier(InstructorUser user) : super(AsyncValue.data(user));

  @override
  Future<void> checkCurrentUser() async {}

  @override
  Future<void> sendPasswordReset(String email) async {}

  @override
  Future<void> signIn(String email, String password) async {}

  @override
  Future<void> signOut() async {}
}

void main() {
  group('Curriculum Item Addition & Non-Deletion Tests', () {
    test('CourseLessonModel helper properties and type labels', () {
      final lesson = CourseLessonModel(
        id: 'l-1',
        moduleId: 'm-1',
        title: 'Cardiac Ultrasound',
        durationMinutes: 30,
        type: 'pdf',
        contentUrl: 'https://cdn.iiecm.org/syllabus/cardiac_us.pdf',
        createdAt: DateTime.now(),
      );

      expect(lesson.isPdf, isTrue);
      expect(lesson.isVideo, isFalse);
      expect(lesson.fileExtension, equals('pdf'));
      expect(lesson.fileName, equals('cardiac_us.pdf'));
      expect(lesson.cleanFileName, equals('cardiac_us.pdf'));
      expect(lesson.cleanDisplayTitle, equals('Cardiac Ultrasound'));
      expect(lesson.typeDisplayLabel, equals('PDF Document'));
    });

    test('CourseLessonModel cleans Supabase storage URLs and timestamped filenames in title', () {
      final supabaseUrlLesson = CourseLessonModel(
        id: 'l-2',
        moduleId: 'm-1',
        title: 'https://xyz.supabase.co/storage/v1/object/public/curriculum/1732958400000_mechanical_ventilation.pdf',
        contentUrl: 'https://xyz.supabase.co/storage/v1/object/public/curriculum/1732958400000_mechanical_ventilation.pdf',
        createdAt: DateTime.now(),
      );

      expect(supabaseUrlLesson.cleanDisplayTitle, equals('Mechanical Ventilation'));
      expect(supabaseUrlLesson.cleanFileName, equals('mechanical_ventilation.pdf'));
    });

    test('CourseModuleModel metrics calculation', () {
      final l1 = CourseLessonModel(
        id: '1',
        moduleId: 'm',
        title: 'V1',
        durationMinutes: 20,
        type: 'video',
        createdAt: DateTime.now(),
      );
      final l2 = CourseLessonModel(
        id: '2',
        moduleId: 'm',
        title: 'P1',
        durationMinutes: 15,
        type: 'pdf',
        createdAt: DateTime.now(),
      );

      final mod = CourseModuleModel(
        id: 'm',
        courseId: 'c',
        title: 'Module 1',
        lessons: [l1, l2],
      );

      expect(mod.totalDurationMinutes, equals(35));
      expect(mod.videoCount, equals(1));
      expect(mod.pdfCount, equals(1));
      expect(mod.imageCount, equals(0));
    });

    testWidgets('AddLessonSheet renders cleanly on mobile screen without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: AddLessonSheet(moduleId: 'mod-1'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Add Curriculum Item'), findsOneWidget);
      expect(find.text('Content Format'), findsOneWidget);
      expect(find.text('Item Specifications'), findsOneWidget);
      expect(find.text('Media & File Upload'), findsOneWidget);
      expect(find.text('Select File from Device'), findsOneWidget);
      expect(find.text('OR ENTER WEB LINK'), findsOneWidget);
      expect(find.text('Add to Module'), findsOneWidget);
      expect(find.textContaining('Supabase Link'), findsNothing);
    });

    testWidgets(
        'CourseDetailScreen displays Add Item button for assigned instructor and NO delete buttons',
        (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final testCourse = CourseModel(
        id: 'course-1',
        title: 'Critical Care Fellowship',
        description: 'Advanced intensive care curriculum',
        categoryId: 'cat-1',
        categoryName: 'Emergency & Critical Care',
      );

      final testModule = CourseModuleModel(
        id: 'mod-1',
        courseId: 'course-1',
        title: 'Module 1: Airway & Ventilation',
        orderIndex: 1,
      );

      final testLesson = CourseLessonModel(
        id: 'les-1',
        moduleId: 'mod-1',
        title: 'RSI Protocol Lecture',
        durationMinutes: 45,
        type: 'video',
        contentUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        createdAt: DateTime.now(),
      );

      final testInstructor = InstructorUser(
        id: 'inst-1',
        profileId: 'prof-1',
        email: 'faculty@iiecm.org',
        fullName: 'Dr. John Doe',
        phone: '+919876543210',
        specialization: 'Emergency Medicine',
        qualifications: 'MBBS, MD',
        accountStatus: 'active',
        assignedCategoryIds: const ['cat-1'],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authNotifierProvider.overrideWith(
              (ref) => FakeAuthStateNotifier(testInstructor),
            ),
            courseModulesProvider('course-1').overrideWith(
              (ref) => Future.value([testModule]),
            ),
            moduleLessonsProvider('mod-1').overrideWith(
              (ref) => Future.value([testLesson]),
            ),
          ],
          child: MaterialApp(
            home: CourseDetailScreen(course: testCourse),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify course title and module details
      expect(find.text('Critical Care Fellowship'), findsNWidgets(2)); // in AppBar and in Header Card
      expect(find.text('Module 1: Airway & Ventilation'), findsOneWidget);
      expect(find.text('RSI Protocol Lecture'), findsOneWidget);

      // Verify "Add Item" button is present on the module card
      expect(find.text('Add Item'), findsOneWidget);

      // Verify NO delete button is present anywhere in the UI
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Delete Item'), findsNothing);
      expect(find.text('Delete Module'), findsNothing);
      expect(find.byIcon(Icons.delete), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNothing);
      expect(find.byIcon(Icons.delete_forever), findsNothing);
    });
  });
}

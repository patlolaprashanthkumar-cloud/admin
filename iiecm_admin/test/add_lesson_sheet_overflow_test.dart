import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iiecm_admin/features/courses/domain/models/course_lesson.dart';
import 'package:iiecm_admin/features/courses/presentation/widgets/add_lesson_sheet.dart';

void main() {
  test('CourseLesson cleans Supabase URLs and timestamped filenames in title and filename', () {
    final lesson = CourseLesson(
      id: 'l-1',
      moduleId: 'm-1',
      title: 'https://xyz.supabase.co/storage/v1/object/public/curriculum/1732958400000_mechanical_ventilation.pdf',
      durationMinutes: 20,
      type: 'pdf',
      contentUrl: 'https://xyz.supabase.co/storage/v1/object/public/curriculum/1732958400000_mechanical_ventilation.pdf',
      createdAt: DateTime.now(),
    );

    expect(lesson.cleanDisplayTitle, equals('Mechanical Ventilation'));
    expect(lesson.cleanFileName, equals('mechanical_ventilation.pdf'));
  });

  testWidgets('AddLessonSheet renders without overflow on phone width and has device picker', (tester) async {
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
    expect(find.text('Select File from Device'), findsOneWidget);
    expect(find.text('OR ENTER WEB LINK'), findsOneWidget);
    expect(find.textContaining('Supabase Link'), findsNothing);
  });
}

import 'package:flutter_test/flutter_test.dart';

/// Simulated PostgreSQL course_enrollment record.
class MockCourseEnrollment {
  final String id;
  final String studentId;
  final String courseId;
  double? agreedFee;
  String feeCategory;
  String? waiverReason;
  String? waiverApprovedBy;
  DateTime? waiverApprovedAt;
  DateTime feeSnapshotAt;
  String? lastCorrectionToken;

  MockCourseEnrollment({
    required this.id,
    required this.studentId,
    required this.courseId,
    this.agreedFee,
    this.feeCategory = 'standard',
    this.waiverReason,
    this.waiverApprovedBy,
    this.waiverApprovedAt,
    DateTime? feeSnapshotAt,
    this.lastCorrectionToken,
  }) : feeSnapshotAt = feeSnapshotAt ?? DateTime.now();

  MockCourseEnrollment copy() => MockCourseEnrollment(
        id: id,
        studentId: studentId,
        courseId: courseId,
        agreedFee: agreedFee,
        feeCategory: feeCategory,
        waiverReason: waiverReason,
        waiverApprovedBy: waiverApprovedBy,
        waiverApprovedAt: waiverApprovedAt,
        feeSnapshotAt: feeSnapshotAt,
        lastCorrectionToken: lastCorrectionToken,
      );
}

/// Simulated PostgreSQL course record.
class MockCourse {
  final String id;
  final String title;
  final double fee;
  final bool isTuitionFree;
  final String status;

  MockCourse({
    required this.id,
    required this.title,
    required this.fee,
    required this.isTuitionFree,
    this.status = 'published',
  });
}

/// Simulated PostgreSQL course_enrollment_fee_corrections ledger row.
class MockFeeCorrectionToken {
  final String id;
  final String enrollmentId;
  final double? oldAgreedFee;
  final double newAgreedFee;
  final String? oldFeeCategory;
  final String newFeeCategory;
  final String? waiverReason;
  final String justification;
  final String approvedBy;
  final String correctionToken;
  bool isConsumed;
  DateTime? consumedAt;

  MockFeeCorrectionToken({
    required this.id,
    required this.enrollmentId,
    this.oldAgreedFee,
    required this.newAgreedFee,
    this.oldFeeCategory,
    required this.newFeeCategory,
    this.waiverReason,
    required this.justification,
    required this.approvedBy,
    required this.correctionToken,
    this.isConsumed = false,
    this.consumedAt,
  });
}

/// Exact emulation of the PostgreSQL trigger function:
/// public.trg_fn_course_enrollments_immutability()
/// from 20261126000001_create_course_fee_payment_system.sql
class CourseEnrollmentsImmutabilityTriggerSimulator {
  final Map<String, MockCourse> courses;
  final List<MockFeeCorrectionToken> correctionsLedger;

  CourseEnrollmentsImmutabilityTriggerSimulator({
    required this.courses,
    required this.correctionsLedger,
  });

  /// Executes the trigger BEFORE UPDATE on course_enrollments.
  /// Throws Exception matching PostgreSQL RAISE EXCEPTION if violation occurs.
  void executeTrigger({
    required MockCourseEnrollment oldRecord,
    required MockCourseEnrollment newRecord,
  }) {
    // 1. Relational identities are strictly immutable
    if (newRecord.courseId != oldRecord.courseId) {
      throw Exception('course_id is immutable on course_enrollments (id=${oldRecord.id})');
    }

    if (newRecord.studentId != oldRecord.studentId) {
      throw Exception('student_id is immutable on course_enrollments (id=${oldRecord.id})');
    }

    // 2. Financial metadata updates detection
    final isFinancialMetadataChanged = newRecord.agreedFee != oldRecord.agreedFee ||
        newRecord.feeCategory != oldRecord.feeCategory ||
        newRecord.waiverReason != oldRecord.waiverReason ||
        newRecord.waiverApprovedBy != oldRecord.waiverApprovedBy ||
        newRecord.waiverApprovedAt != oldRecord.waiverApprovedAt;

    if (isFinancialMetadataChanged) {
      bool isLegitimateTuitionFreeSnapshot = false;

      // Narrowly scoped exception: Permits ONLY the legitimate initial tuition-free snapshot
      // Requirements:
      // 1. OLD.agreed_fee IS NULL (never previously snapshotted)
      // 2. NEW.agreed_fee = 0.00
      // 3. NEW.fee_category = 'universal_free'
      // 4. No waiver or approval metadata modification (must remain strictly NULL)
      // 5. Associated catalog course must have is_tuition_free = TRUE
      if (oldRecord.agreedFee == null &&
          newRecord.agreedFee == 0.00 &&
          newRecord.feeCategory == 'universal_free' &&
          newRecord.waiverReason == null && oldRecord.waiverReason == null &&
          newRecord.waiverApprovedBy == null && oldRecord.waiverApprovedBy == null &&
          newRecord.waiverApprovedAt == null && oldRecord.waiverApprovedAt == null) {
        
        final course = courses[newRecord.courseId];
        if (course != null && course.isTuitionFree == true) {
          isLegitimateTuitionFreeSnapshot = true;
        }
      }

      // All other financial modifications strictly require a valid, unconsumed correction token
      if (!isLegitimateTuitionFreeSnapshot) {
        if (newRecord.lastCorrectionToken == null ||
            newRecord.lastCorrectionToken == oldRecord.lastCorrectionToken) {
          throw Exception(
              'Enrollment financial metadata is strictly immutable. Corrections must be executed via public.reconcile_enrollment_agreed_fee().');
        }

        // Verify that the correction token exists in the append-only audit ledger,
        // matches this exact update, and is unconsumed
        MockFeeCorrectionToken? matchedCorrection;
        for (final correction in correctionsLedger) {
          if (correction.correctionToken == newRecord.lastCorrectionToken &&
              correction.enrollmentId == newRecord.id &&
              correction.newAgreedFee == newRecord.agreedFee &&
              correction.newFeeCategory == newRecord.feeCategory &&
              !correction.isConsumed) {
            matchedCorrection = correction;
            break;
          }
        }

        if (matchedCorrection == null) {
          throw Exception(
              'Invalid, unauthorized, or already-consumed correction token on course_enrollment (id=${newRecord.id})');
        }

        // Atomically consume the token to enforce strict single-use semantics
        matchedCorrection.isConsumed = true;
        matchedCorrection.consumedAt = DateTime.now();
      }
    }
  }
}

void main() {
  group('IIECM Phase 1A.6 — Course Fee Immutability Trigger Verification Tests', () {
    late Map<String, MockCourse> courses;
    late List<MockFeeCorrectionToken> correctionsLedger;
    late CourseEnrollmentsImmutabilityTriggerSimulator simulator;

    setUp(() {
      courses = {
        'course-free-001': MockCourse(
          id: 'course-free-001',
          title: 'Basic Life Support (Tuition Free)',
          fee: 0.0,
          isTuitionFree: true,
        ),
        'course-paid-001': MockCourse(
          id: 'course-paid-001',
          title: 'Emergency Medicine Fellowship',
          fee: 50000.0,
          isTuitionFree: false,
        ),
      };

      correctionsLedger = [];
      simulator = CourseEnrollmentsImmutabilityTriggerSimulator(
        courses: courses,
        correctionsLedger: correctionsLedger,
      );
    });

    test('Scenario A: Legitimate tuition-free enrollment with NULL agreed_fee receives initial zero-fee snapshot successfully', () {
      final oldEnrollment = MockCourseEnrollment(
        id: 'enrollment-free-1',
        studentId: 'student-001',
        courseId: 'course-free-001',
        agreedFee: null, // Historical state prior to fee snapshotting
        feeCategory: 'standard',
      );

      final newEnrollment = oldEnrollment.copy()
        ..agreedFee = 0.00
        ..feeCategory = 'universal_free';

      // Must execute without throwing any exception
      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: newEnrollment,
        ),
        returnsNormally,
      );
    });

    test('Scenario B: Normal paid enrollment cannot change its agreed fee without a valid correction token', () {
      final oldEnrollment = MockCourseEnrollment(
        id: 'enrollment-paid-1',
        studentId: 'student-002',
        courseId: 'course-paid-001',
        agreedFee: 50000.00,
        feeCategory: 'standard',
      );

      // Attempt 1: Direct agreed_fee alteration without token
      final tamperedEnrollment = oldEnrollment.copy()..agreedFee = 35000.00;

      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: tamperedEnrollment,
        ),
        throwsA(
          predicate((e) =>
              e is Exception &&
              e.toString().contains('Enrollment financial metadata is strictly immutable')),
        ),
      );

      // Attempt 2: Direct fee_category alteration without token
      final tamperedCategory = oldEnrollment.copy()..feeCategory = 'scholarship_waiver';

      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: tamperedCategory,
        ),
        throwsA(
          predicate((e) =>
              e is Exception &&
              e.toString().contains('Enrollment financial metadata is strictly immutable')),
        ),
      );
    });

    test('Scenario C: Tuition-free enrollment cannot use the exception to change its fee to a nonzero amount', () {
      final oldEnrollment = MockCourseEnrollment(
        id: 'enrollment-free-2',
        studentId: 'student-003',
        courseId: 'course-free-001',
        agreedFee: null,
        feeCategory: 'standard',
      );

      // Attempt: Exploit initial snapshot to set a nonzero fee of 15,000.00
      final exploitedEnrollment = oldEnrollment.copy()
        ..agreedFee = 15000.00
        ..feeCategory = 'universal_free';

      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: exploitedEnrollment,
        ),
        throwsA(
          predicate((e) =>
              e is Exception &&
              e.toString().contains('Enrollment financial metadata is strictly immutable')),
        ),
      );
    });

    test('Scenario D: User cannot use the exception to modify waiver or approval metadata', () {
      final oldEnrollment = MockCourseEnrollment(
        id: 'enrollment-free-3',
        studentId: 'student-004',
        courseId: 'course-free-001',
        agreedFee: null,
        feeCategory: 'standard',
      );

      // Attempt 1: Inject waiver_reason
      final exploitedWaiverReason = oldEnrollment.copy()
        ..agreedFee = 0.00
        ..feeCategory = 'universal_free'
        ..waiverReason = 'Fraudulent institutional scholarship grant';

      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: exploitedWaiverReason,
        ),
        throwsA(
          predicate((e) =>
              e is Exception &&
              e.toString().contains('Enrollment financial metadata is strictly immutable')),
        ),
      );

      // Attempt 2: Inject waiver_approved_by
      final exploitedApprover = oldEnrollment.copy()
        ..agreedFee = 0.00
        ..feeCategory = 'universal_free'
        ..waiverApprovedBy = 'unauthorized-admin-id';

      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: exploitedApprover,
        ),
        throwsA(
          predicate((e) =>
              e is Exception &&
              e.toString().contains('Enrollment financial metadata is strictly immutable')),
        ),
      );
    });

    test('Scenario E: Valid correction token still permits the intended authorized correction', () {
      final oldEnrollment = MockCourseEnrollment(
        id: 'enrollment-paid-2',
        studentId: 'student-005',
        courseId: 'course-paid-001',
        agreedFee: 50000.00,
        feeCategory: 'standard',
      );

      const validTokenUuid = 'token-uuid-1111-2222-3333';

      // Insert authorized correction token into audit ledger
      final correction = MockFeeCorrectionToken(
        id: 'corr-001',
        enrollmentId: 'enrollment-paid-2',
        oldAgreedFee: 50000.00,
        newAgreedFee: 40000.00,
        oldFeeCategory: 'standard',
        newFeeCategory: 'standard',
        justification: 'Approved 20% institutional discount authorized by Super Admin',
        approvedBy: 'super-admin-uuid-1',
        correctionToken: validTokenUuid,
        isConsumed: false,
      );
      correctionsLedger.add(correction);

      final authorizedUpdate = oldEnrollment.copy()
        ..agreedFee = 40000.00
        ..feeCategory = 'standard'
        ..lastCorrectionToken = validTokenUuid;

      // Update must succeed
      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: authorizedUpdate,
        ),
        returnsNormally,
      );

      // Token must now be marked as consumed atomically
      expect(correction.isConsumed, isTrue);
      expect(correction.consumedAt, isNotNull);
    });

    test('Scenario F: Invalid, expired, or already-consumed token remains rejected', () {
      final oldEnrollment = MockCourseEnrollment(
        id: 'enrollment-paid-3',
        studentId: 'student-006',
        courseId: 'course-paid-001',
        agreedFee: 50000.00,
        feeCategory: 'standard',
      );

      const consumedTokenUuid = 'token-already-used-9999';

      // Pre-consumed token
      correctionsLedger.add(MockFeeCorrectionToken(
        id: 'corr-002',
        enrollmentId: 'enrollment-paid-3',
        oldAgreedFee: 50000.00,
        newAgreedFee: 45000.00,
        oldFeeCategory: 'standard',
        newFeeCategory: 'standard',
        justification: 'Prior discount',
        approvedBy: 'super-admin-uuid-1',
        correctionToken: consumedTokenUuid,
        isConsumed: true, // Already consumed
        consumedAt: DateTime.now().subtract(const Duration(hours: 1)),
      ));

      // Attempt 1: Replay already-consumed token
      final replayedTokenUpdate = oldEnrollment.copy()
        ..agreedFee = 45000.00
        ..feeCategory = 'standard'
        ..lastCorrectionToken = consumedTokenUuid;

      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: replayedTokenUpdate,
        ),
        throwsA(
          predicate((e) =>
              e is Exception &&
              e.toString().contains('Invalid, unauthorized, or already-consumed correction token')),
        ),
      );

      // Attempt 2: Fabricated non-existent token
      final fabricatedTokenUpdate = oldEnrollment.copy()
        ..agreedFee = 45000.00
        ..feeCategory = 'standard'
        ..lastCorrectionToken = 'fake-random-token-0000';

      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: fabricatedTokenUpdate,
        ),
        throwsA(
          predicate((e) =>
              e is Exception &&
              e.toString().contains('Invalid, unauthorized, or already-consumed correction token')),
        ),
      );

      // Attempt 3: Token matching another enrollment
      const foreignTokenUuid = 'token-belonging-to-other-enrollment';
      correctionsLedger.add(MockFeeCorrectionToken(
        id: 'corr-003',
        enrollmentId: 'other-enrollment-id',
        oldAgreedFee: 50000.00,
        newAgreedFee: 45000.00,
        oldFeeCategory: 'standard',
        newFeeCategory: 'standard',
        justification: 'Discount for someone else',
        approvedBy: 'super-admin-uuid-1',
        correctionToken: foreignTokenUuid,
        isConsumed: false,
      ));

      final crossTenantTokenUpdate = oldEnrollment.copy()
        ..agreedFee = 45000.00
        ..feeCategory = 'standard'
        ..lastCorrectionToken = foreignTokenUuid;

      expect(
        () => simulator.executeTrigger(
          oldRecord: oldEnrollment,
          newRecord: crossTenantTokenUpdate,
        ),
        throwsA(
          predicate((e) =>
              e is Exception &&
              e.toString().contains('Invalid, unauthorized, or already-consumed correction token')),
        ),
      );
    });
  });
}

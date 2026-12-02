class InstructorCourseRef {
  final String id;
  final String title;

  const InstructorCourseRef({required this.id, required this.title});

  factory InstructorCourseRef.fromJson(Map<String, dynamic> json) {
    return InstructorCourseRef(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Course',
    );
  }
}

class InstructorQuestionOption {
  final String id;
  final String text;
  final bool isCorrect;

  const InstructorQuestionOption({
    required this.id,
    required this.text,
    this.isCorrect = false,
  });

  factory InstructorQuestionOption.fromJson(Map<String, dynamic> json) {
    return InstructorQuestionOption(
      id: json['id']?.toString() ?? '',
      text: json['text']?.toString() ?? '',
      isCorrect: json['is_correct'] is bool
          ? json['is_correct'] as bool
          : (json['isCorrect'] is bool ? json['isCorrect'] as bool : false),
    );
  }

  Map<String, dynamic> toJson() {
    return {'id': id, 'text': text, 'is_correct': isCorrect};
  }
}

class InstructorQuestion {
  final String id;
  final String questionText;
  final List<InstructorQuestionOption> options;
  final int marks;
  final String type; // 'mcq', 'true_false', 'short_answer'
  final int orderIndex;
  final DateTime createdAt;

  const InstructorQuestion({
    required this.id,
    required this.questionText,
    this.options = const [],
    this.marks = 1,
    this.type = 'mcq',
    this.orderIndex = 1,
    required this.createdAt,
  });

  factory InstructorQuestion.fromJson(
    Map<String, dynamic> json, {
    int orderIndex = 1,
  }) {
    final optRaw = json['options'];
    final parsedOptions = optRaw is List
        ? optRaw
            .whereType<Map>()
            .map((o) => InstructorQuestionOption.fromJson(Map<String, dynamic>.from(o)))
            .toList()
        : <InstructorQuestionOption>[];

    return InstructorQuestion(
      id: json['id']?.toString() ?? '',
      questionText: json['question_text']?.toString() ?? '',
      options: parsedOptions,
      marks: (json['marks'] as num?)?.toInt() ?? 1,
      type: json['type']?.toString() ?? 'mcq',
      orderIndex: orderIndex,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'question_text': questionText,
      'options': options.map((o) => o.toJson()).toList(),
      'marks': marks,
      'type': type,
    };
  }
}

class InstructorAssessmentItem {
  final String id;
  final String title;
  final String description;
  final String type; // 'assignment', 'project', 'mcq', 'quiz', 'exam'
  final int totalMarks;
  final int passingMarks;
  final int durationMinutes;
  final String status; // 'draft', 'scheduled', 'active', 'completed'
  final DateTime? scheduledAt;
  final String createdBy;
  final DateTime createdAt;
  final String? attachmentUrl;
  final String? attachmentName;
  final List<InstructorCourseRef> assignedCourses;
  final int questionCount;
  final int submissionCount;

  const InstructorAssessmentItem({
    required this.id,
    required this.title,
    this.description = '',
    required this.type,
    this.totalMarks = 100,
    this.passingMarks = 40,
    this.durationMinutes = 60,
    this.status = 'active',
    this.scheduledAt,
    this.createdBy = 'Instructor',
    required this.createdAt,
    this.attachmentUrl,
    this.attachmentName,
    this.assignedCourses = const [],
    this.questionCount = 0,
    this.submissionCount = 0,
  });

  bool get isAssignmentType =>
      type == 'assignment' || type == 'project';
  bool get isExamOrQuiz =>
      type == 'mcq' || type == 'quiz' || type == 'exam';

  String get typeLabel => isAssignmentType ? 'Assignment' : 'Assessment';

  factory InstructorAssessmentItem.fromJson(
    Map<String, dynamic> json, {
    List<InstructorCourseRef> assignedCourses = const [],
    int questionCount = 0,
    int submissionCount = 0,
  }) {
    return InstructorAssessmentItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Untitled',
      description: json['description']?.toString() ?? '',
      type: json['type']?.toString() ?? 'assignment',
      totalMarks: (json['total_marks'] as num?)?.toInt() ?? 100,
      passingMarks: (json['passing_marks'] as num?)?.toInt() ?? 40,
      durationMinutes: (json['duration_minutes'] as num?)?.toInt() ?? 60,
      status: json['status']?.toString() ?? 'active',
      scheduledAt: json['scheduled_at'] != null
          ? DateTime.tryParse(json['scheduled_at'].toString())
          : null,
      createdBy: json['created_by']?.toString() ?? 'Instructor',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      attachmentUrl: json['attachment_url']?.toString(),
      attachmentName: json['attachment_name']?.toString(),
      assignedCourses: assignedCourses,
      questionCount: questionCount,
      submissionCount: submissionCount,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      'description': description,
      'type': type,
      'total_marks': totalMarks,
      'passing_marks': passingMarks,
      'duration_minutes': durationMinutes,
      'status': status,
      'created_by': createdBy,
      if (scheduledAt != null) 'scheduled_at': scheduledAt!.toIso8601String(),
      if (attachmentUrl != null && attachmentUrl!.isNotEmpty)
        'attachment_url': attachmentUrl,
      if (attachmentName != null && attachmentName!.isNotEmpty)
        'attachment_name': attachmentName,
    };
  }
}

class InstructorSubmissionItem {
  final String id;
  final String assessmentId;
  final String studentId;
  final String studentName;
  final double score;
  final double totalMarks;
  final double percentage;
  final bool passed;
  final DateTime completedAt;
  final String? submissionText;
  final String? feedback;

  const InstructorSubmissionItem({
    required this.id,
    required this.assessmentId,
    required this.studentId,
    required this.studentName,
    required this.score,
    required this.totalMarks,
    required this.percentage,
    required this.passed,
    required this.completedAt,
    this.submissionText,
    this.feedback,
  });

  bool get isGraded => score > 0 || (feedback != null && feedback!.isNotEmpty);

  factory InstructorSubmissionItem.fromJson(Map<String, dynamic> json) {
    String? subText;
    String? fbText;
    final answersRaw = json['answers'];
    if (answersRaw is Map) {
      subText = answersRaw['text']?.toString() ??
          answersRaw['response']?.toString() ??
          answersRaw['submission']?.toString();
      fbText = answersRaw['feedback']?.toString();
    }

    return InstructorSubmissionItem(
      id: json['id']?.toString() ?? '',
      assessmentId: json['assessment_id']?.toString() ?? '',
      studentId: json['student_id']?.toString() ?? '',
      studentName: json['student_name']?.toString() ?? 'Student',
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
      totalMarks: (json['total_marks'] as num?)?.toDouble() ?? 100.0,
      percentage: (json['percentage'] as num?)?.toDouble() ?? 0.0,
      passed: json['passed'] == true,
      completedAt: json['completed_at'] != null
          ? DateTime.tryParse(json['completed_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      submissionText: subText,
      feedback: fbText,
    );
  }
}

/// Model representing a Course Category assigned to the instructor
class AssignedCategory {
  final String id;
  final String name;
  final String description;
  final String color;
  final int courseCount;
  final int studentCount;

  const AssignedCategory({
    required this.id,
    required this.name,
    required this.description,
    this.color = '#0C2340',
    this.courseCount = 0,
    this.studentCount = 0,
  });

  factory AssignedCategory.fromJson(
    Map<String, dynamic> json, {
    int courseCount = 0,
    int studentCount = 0,
  }) {
    return AssignedCategory(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'General Category',
      description: json['description']?.toString() ?? '',
      color: json['color']?.toString() ?? '#0C2340',
      courseCount: courseCount,
      studentCount: studentCount,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'color': color,
    };
  }
}

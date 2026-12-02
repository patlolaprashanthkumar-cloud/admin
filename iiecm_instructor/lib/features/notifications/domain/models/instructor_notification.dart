enum InstructorNotificationFilter { all, unread, classes, system }

class InstructorNotification {
  final String id;
  final String? userId;
  final String title;
  final String message;
  final String type;
  final String priority;
  final bool read;
  final String? actionUrl;
  final DateTime createdAt;

  const InstructorNotification({
    required this.id,
    this.userId,
    required this.title,
    required this.message,
    required this.type,
    required this.priority,
    required this.read,
    this.actionUrl,
    required this.createdAt,
  });

  bool get isBroadcast => userId == null || userId!.isEmpty;

  bool get isFeeRelated {
    if (type.toLowerCase().trim() == 'payment') return true;
    final text = '$title $message ${actionUrl ?? ''}'.toLowerCase();
    return text.contains('fee') ||
        text.contains('payment') ||
        text.contains('invoice') ||
        text.contains('tuition') ||
        text.contains('receipt');
  }

  factory InstructorNotification.fromMap(Map<String, dynamic> map) {
    return InstructorNotification(
      id: map['id']?.toString() ?? '',
      userId: map['user_id']?.toString(),
      title: map['title']?.toString() ?? 'Notification',
      message: map['message']?.toString() ?? '',
      type: map['type']?.toString().toLowerCase() ?? 'system',
      priority: map['priority']?.toString().toLowerCase() ?? 'low',
      read: map['read'] == true,
      actionUrl: map['action_url']?.toString(),
      createdAt:
          DateTime.tryParse(map['created_at']?.toString() ?? '')?.toLocal() ??
          DateTime.now(),
    );
  }
}

class Reminder {
  static const String visibilityPrivate = 'private';
  static const String visibilityShared = 'shared';

  final String id;
  final int contactId;
  final String contactName;
  final String? contactPhone;
  final String? contactEmail;
  final String? contactAvatar;
  final List<String> contactLabels;

  final String title;
  final String description;
  final List<String> labels;
  final DateTime? reminderDate; // Opcional: null = sem alarme agendado
  final String visibility; // 'private' | 'shared'
  final int createdById;
  final String createdByName;
  final bool isCompleted;
  final DateTime? completedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  Reminder({
    required this.id,
    required this.contactId,
    required this.contactName,
    this.contactPhone,
    this.contactEmail,
    this.contactAvatar,
    this.contactLabels = const [],
    required this.title,
    this.description = '',
    this.labels = const [],
    this.reminderDate,
    this.visibility = visibilityPrivate,
    this.createdById = 0,
    this.createdByName = '',
    this.isCompleted = false,
    this.completedAt,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  bool get hasAlarm => reminderDate != null;
  bool get isShared => visibility == visibilityShared;
  bool get isPrivate => visibility != visibilityShared;
  bool get isOverdue => !isCompleted && reminderDate != null && reminderDate!.isBefore(DateTime.now());
  bool get isToday {
    if (reminderDate == null) return false;
    final now = DateTime.now();
    return reminderDate!.year == now.year &&
        reminderDate!.month == now.month &&
        reminderDate!.day == now.day;
  }

  /// Retorna todas as labels relevantes (labels do lembrete + labels do contato, excluindo a label técnica)
  List<String> get allLabels {
    final set = <String>{};
    for (final l in labels) {
      final clean = l.trim();
      if (clean.isNotEmpty && clean.toLowerCase() != 'cw-lembrete') set.add(clean);
    }
    for (final l in contactLabels) {
      final clean = l.trim();
      if (clean.isNotEmpty && clean.toLowerCase() != 'cw-lembrete') set.add(clean);
    }
    return set.toList();
  }

  bool isVisibleTo(int? currentUserId) {
    if (isShared) return true;
    if (createdById <= 0 || currentUserId == null || currentUserId <= 0) return true;
    return createdById == currentUserId;
  }

  bool canDeleteBy(int? currentUserId) {
    if (createdById <= 0 || currentUserId == null || currentUserId <= 0) return true;
    return createdById == currentUserId;
  }

  Reminder copyWith({
    String? id,
    int? contactId,
    String? contactName,
    String? contactPhone,
    String? contactEmail,
    String? contactAvatar,
    List<String>? contactLabels,
    String? title,
    String? description,
    List<String>? labels,
    DateTime? reminderDate,
    bool clearReminderDate = false,
    String? visibility,
    int? createdById,
    String? createdByName,
    bool? isCompleted,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Reminder(
      id: id ?? this.id,
      contactId: contactId ?? this.contactId,
      contactName: contactName ?? this.contactName,
      contactPhone: contactPhone ?? this.contactPhone,
      contactEmail: contactEmail ?? this.contactEmail,
      contactAvatar: contactAvatar ?? this.contactAvatar,
      contactLabels: contactLabels ?? this.contactLabels,
      title: title ?? this.title,
      description: description ?? this.description,
      labels: labels ?? this.labels,
      reminderDate: clearReminderDate ? null : (reminderDate ?? this.reminderDate),
      visibility: visibility ?? this.visibility,
      createdById: createdById ?? this.createdById,
      createdByName: createdByName ?? this.createdByName,
      isCompleted: isCompleted ?? this.isCompleted,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Desserializa do formato compacto salvo no Contato do Chatwoot
  factory Reminder.fromContactAttributeJson(
    Map<String, dynamic> json, {
    required int contactId,
    required String contactName,
    String? contactPhone,
    String? contactEmail,
    String? contactAvatar,
    List<String> contactLabels = const [],
  }) {
    final rawLabels = json['labels'];
    final parsedLabels = rawLabels is List
        ? rawLabels.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : <String>[];

    DateTime? parsedDate;
    final hasAlarmFlag = json['hasAlarm'];
    final rawDateStr = json['reminderDate']?.toString().trim();
    if (hasAlarmFlag != false && rawDateStr != null && rawDateStr.isNotEmpty) {
      parsedDate = DateTime.tryParse(rawDateStr)?.toLocal();
    }

    final parsedCompletedAt = json['completedAt'] != null
        ? DateTime.tryParse(json['completedAt'].toString())?.toLocal()
        : null;

    final parsedCreatedAt = json['createdAt'] != null
        ? DateTime.tryParse(json['createdAt'].toString())?.toLocal()
        : null;

    final parsedUpdatedAt = json['updatedAt'] != null
        ? DateTime.tryParse(json['updatedAt'].toString())?.toLocal()
        : null;

    final rawTitle = (json['title'] ?? json['note'] ?? '').toString().trim();
    final rawDesc = (json['description'] ?? json['notes'] ?? '').toString().trim();

    return Reminder(
      id: (json['id'] ?? '').toString(),
      contactId: contactId,
      contactName: contactName.isNotEmpty ? contactName : 'Cliente',
      contactPhone: contactPhone,
      contactEmail: contactEmail,
      contactAvatar: contactAvatar,
      contactLabels: contactLabels,
      title: rawTitle.isNotEmpty ? rawTitle : (rawDesc.isNotEmpty ? rawDesc : 'Lembrete'),
      description: rawTitle.isNotEmpty ? rawDesc : '',
      labels: parsedLabels,
      reminderDate: parsedDate,
      visibility: (json['visibility']?.toString() == visibilityShared)
          ? visibilityShared
          : visibilityPrivate,
      createdById: json['createdById'] is int
          ? json['createdById'] as int
          : int.tryParse(json['createdById']?.toString() ?? '0') ?? 0,
      createdByName: (json['createdByName'] ?? '').toString(),
      isCompleted: json['isCompleted'] == true,
      completedAt: parsedCompletedAt,
      createdAt: parsedCreatedAt,
      updatedAt: parsedUpdatedAt,
    );
  }

  /// Serializa no formato compacto para salvar dentro do contato no Chatwoot
  Map<String, dynamic> toContactAttributeJson() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'labels': labels,
      'hasAlarm': hasAlarm,
      'reminderDate': reminderDate?.toUtc().toIso8601String(),
      'visibility': visibility,
      'createdById': createdById,
      'createdByName': createdByName,
      'isCompleted': isCompleted,
      'completedAt': completedAt?.toUtc().toIso8601String(),
      'createdAt': createdAt.toUtc().toIso8601String(),
      'updatedAt': updatedAt.toUtc().toIso8601String(),
    };
  }

  /// Serializa completo para cache local
  factory Reminder.fromJson(Map<String, dynamic> json) {
    final rawContactLabels = json['contactLabels'];
    return Reminder.fromContactAttributeJson(
      json,
      contactId: json['contactId'] is int
          ? json['contactId'] as int
          : int.tryParse(json['contactId']?.toString() ?? '0') ?? 0,
      contactName: (json['contactName'] ?? 'Cliente').toString(),
      contactPhone: json['contactPhone'] as String?,
      contactEmail: json['contactEmail'] as String?,
      contactAvatar: json['contactAvatar'] as String?,
      contactLabels: rawContactLabels is List
          ? rawContactLabels.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      ...toContactAttributeJson(),
      'contactId': contactId,
      'contactName': contactName,
      'contactPhone': contactPhone,
      'contactEmail': contactEmail,
      'contactAvatar': contactAvatar,
      'contactLabels': contactLabels,
    };
  }
}

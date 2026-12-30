import 'contact.dart';

class Conversation {
  final int id;
  final int accountId;
  final int inboxId;
  final String status;
  final Contact contact;
  final int unreadCount;
  final String lastMessageContent;
  final DateTime lastActivityAt;
  final String? assigneeName;
  final int? assigneeId;
  final List<String> labels;
  final bool hasUnreadMentions;
  final String? inboxName;
  final List<String>? messageContents;
  final String? searchMatchSnippet;
  final String? searchMatchType; // 'contact' ou 'message'
  final int? searchMatchMessageId;
  final bool isApiSearchMatch;

  Conversation({
    required this.id,
    required this.accountId,
    required this.inboxId,
    required this.status,
    required this.contact,
    this.unreadCount = 0,
    this.lastMessageContent = '',
    required this.lastActivityAt,
    this.assigneeName,
    this.assigneeId,
    this.labels = const [],
    this.hasUnreadMentions = false,
    this.inboxName,
    this.messageContents,
    this.searchMatchSnippet,
    this.searchMatchType,
    this.searchMatchMessageId,
    this.isApiSearchMatch = false,
  });

  bool get isResolved => status == 'resolved';
  bool get isOpen => status == 'open';

  Conversation copyWith({
    String? status,
    String? lastMessageContent,
    DateTime? lastActivityAt,
    int? unreadCount,
    String? assigneeName,
    int? assigneeId,
    String? inboxName,
    List<String>? messageContents,
    String? searchMatchSnippet,
    String? searchMatchType,
    int? searchMatchMessageId,
    bool? isApiSearchMatch,
  }) {
    return Conversation(
      id: id,
      accountId: accountId,
      inboxId: inboxId,
      status: status ?? this.status,
      contact: contact,
      unreadCount: unreadCount ?? this.unreadCount,
      lastMessageContent: lastMessageContent ?? this.lastMessageContent,
      lastActivityAt: lastActivityAt ?? this.lastActivityAt,
      assigneeName: assigneeName ?? this.assigneeName,
      assigneeId: assigneeId ?? this.assigneeId,
      labels: labels,
      hasUnreadMentions: hasUnreadMentions,
      inboxName: inboxName ?? this.inboxName,
      messageContents: messageContents ?? this.messageContents,
      searchMatchSnippet: searchMatchSnippet ?? this.searchMatchSnippet,
      searchMatchType: searchMatchType ?? this.searchMatchType,
      searchMatchMessageId: searchMatchMessageId ?? this.searchMatchMessageId,
      isApiSearchMatch: isApiSearchMatch ?? this.isApiSearchMatch,
    );
  }

  factory Conversation.fromJson(Map<String, dynamic> json) {
    final meta = json['meta'] as Map<String, dynamic>? ?? {};
    final senderObj = meta['sender'] as Map<String, dynamic>? ?? {};
    final assigneeObj = meta['assignee'] as Map<String, dynamic>?;

    final contact = Contact.fromJson(senderObj);

    final lastNonActivity = json['last_non_activity_message'] as Map<String, dynamic>?;
    final lastMessageText = lastNonActivity?['content'] as String? ?? '';

    DateTime parsedDate;
    final timestamp = json['last_activity_at'];
    if (timestamp is int) {
      parsedDate = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
    } else {
      parsedDate = DateTime.tryParse(timestamp?.toString() ?? '') ?? DateTime.now();
    }

    final rawLabels = json['labels'] as List<dynamic>? ?? [];
    final labelsList = rawLabels.map((l) => l.toString()).toList();

    final inboxObj = json['inbox'] as Map<String, dynamic>?;
    final inboxName = inboxObj?['name'] as String?;

    // Extrai mensagens para busca profunda (se presentes no payload)
    final rawMessages = json['messages'];
    final List<String> msgContents = [];
    if (rawMessages is List) {
      for (final m in rawMessages) {
        if (m is Map && m['content'] != null) {
          msgContents.add(m['content'].toString());
        }
      }
    }

    return Conversation(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      accountId: json['account_id'] is int ? json['account_id'] : int.tryParse(json['account_id']?.toString() ?? '0') ?? 0,
      inboxId: json['inbox_id'] is int ? json['inbox_id'] : int.tryParse(json['inbox_id']?.toString() ?? '0') ?? 0,
      status: json['status'] as String? ?? 'open',
      contact: contact,
      unreadCount: json['unread_count'] is int ? json['unread_count'] : 0,
      lastMessageContent: lastMessageText,
      lastActivityAt: parsedDate,
      assigneeName: assigneeObj?['name'] as String?,
      assigneeId: assigneeObj?['id'] as int?,
      labels: labelsList,
      hasUnreadMentions: json['has_unread_mentions'] == true,
      inboxName: inboxName,
      messageContents: msgContents.isNotEmpty ? msgContents : null,
      searchMatchSnippet: json['search_match_snippet'] as String?,
      searchMatchType: json['search_match_type'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'account_id': accountId,
      'inbox_id': inboxId,
      'status': status,
      'meta': {
        'sender': contact.toJson(),
        'assignee': assigneeName != null ? {'id': assigneeId, 'name': assigneeName} : null,
      },
      'unread_count': unreadCount,
      'last_non_activity_message': {'content': lastMessageContent},
      'last_activity_at': lastActivityAt.millisecondsSinceEpoch ~/ 1000,
      'labels': labels,
      'has_unread_mentions': hasUnreadMentions,
      'inbox': inboxName != null ? {'name': inboxName} : null,
      'search_match_snippet': searchMatchSnippet,
      'search_match_type': searchMatchType,
    };
  }
}

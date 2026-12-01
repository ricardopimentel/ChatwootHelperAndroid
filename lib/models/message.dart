class Attachment {
  final int id;
  final String fileType;
  final String dataUrl;
  final String? thumbUrl;

  Attachment({
    required this.id,
    required this.fileType,
    required this.dataUrl,
    this.thumbUrl,
  });

  factory Attachment.fromJson(Map<String, dynamic> json) {
    return Attachment(
      id: json['id'] is int ? json['id'] as int : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      fileType: json['file_type']?.toString().toLowerCase() ?? 'file',
      dataUrl: json['data_url']?.toString() ?? '',
      thumbUrl: json['thumb_url']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'file_type': fileType,
    'data_url': dataUrl,
    'thumb_url': thumbUrl,
  };
}

class MessageReaction {
  final int? id;
  final String emoji;
  final String sender;

  MessageReaction({
    this.id,
    required this.emoji,
    required this.sender,
  });

  factory MessageReaction.fromJson(Map<String, dynamic> json) {
    return MessageReaction(
      id: json['id'] is int ? json['id'] as int : int.tryParse(json['id']?.toString() ?? ''),
      emoji: json['emoji']?.toString() ?? '',
      sender: json['sender']?.toString() ?? 'Contato',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'emoji': emoji,
    'sender': sender,
  };
}

class Message {
  final int id;
  final String content;
  final int messageType; // 0 = incoming, 1 = outgoing, 2 = activity, 3 = template
  final DateTime createdAt;
  final String status;
  final List<Attachment> attachments;
  final String? senderName;
  final int? senderId;
  final String? senderAvatar;
  final String? senderType; // 'user', 'contact', 'agent_bot'
  final bool isPrivate;
  final int? parentId;
  final Map<String, dynamic>? contentAttributes;
  final List<MessageReaction> reactions;

  Message({
    required this.id,
    required this.content,
    required this.messageType,
    required this.createdAt,
    this.status = 'sent',
    this.attachments = const [],
    this.senderName,
    this.senderId,
    this.senderAvatar,
    this.senderType,
    this.isPrivate = false,
    this.parentId,
    this.contentAttributes,
    this.reactions = const [],
  });

  bool get isIncoming => messageType == 0;
  bool get isOutgoing => messageType == 1;
  bool get isActivity => messageType == 2;
  bool get isTemplate => messageType == 3;
  bool get isBot => senderType == 'agent_bot' || senderType == 'bot' || (isTemplate && senderId == null);

  bool get isAudio => attachments.any((a) =>
      a.fileType == 'audio' ||
      a.dataUrl.toLowerCase().contains('.ogg') ||
      a.dataUrl.toLowerCase().contains('.mp3') ||
      a.dataUrl.toLowerCase().contains('.wav') ||
      a.dataUrl.toLowerCase().contains('.m4a'));

  bool get isVideo => attachments.any((a) =>
      a.fileType == 'video' ||
      a.dataUrl.toLowerCase().contains('.mp4') ||
      a.dataUrl.toLowerCase().contains('.mov') ||
      a.dataUrl.toLowerCase().contains('.mkv') ||
      a.dataUrl.toLowerCase().contains('.webm') ||
      a.dataUrl.toLowerCase().contains('.avi'));

  bool get isImage => attachments.any((a) =>
      a.fileType == 'image' ||
      a.dataUrl.toLowerCase().contains('.png') ||
      a.dataUrl.toLowerCase().contains('.jpg') ||
      a.dataUrl.toLowerCase().contains('.jpeg') ||
      a.dataUrl.toLowerCase().contains('.webp') ||
      a.dataUrl.toLowerCase().contains('.gif'));

  Message copyWith({
    int? id,
    String? content,
    int? messageType,
    DateTime? createdAt,
    String? status,
    List<Attachment>? attachments,
    String? senderName,
    int? senderId,
    String? senderAvatar,
    String? senderType,
    bool? isPrivate,
    int? parentId,
    Map<String, dynamic>? contentAttributes,
    List<MessageReaction>? reactions,
  }) {
    return Message(
      id: id ?? this.id,
      content: content ?? this.content,
      messageType: messageType ?? this.messageType,
      createdAt: createdAt ?? this.createdAt,
      status: status ?? this.status,
      attachments: attachments ?? this.attachments,
      senderName: senderName ?? this.senderName,
      senderId: senderId ?? this.senderId,
      senderAvatar: senderAvatar ?? this.senderAvatar,
      senderType: senderType ?? this.senderType,
      isPrivate: isPrivate ?? this.isPrivate,
      parentId: parentId ?? this.parentId,
      contentAttributes: contentAttributes ?? this.contentAttributes,
      reactions: reactions ?? this.reactions,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'content': content,
    'message_type': messageType,
    'created_at': createdAt.millisecondsSinceEpoch ~/ 1000,
    'status': status,
    'attachments': attachments.map((a) => a.toJson()).toList(),
    'sender': {
      'name': senderName,
      'id': senderId,
      'avatar_url': senderAvatar,
      'type': senderType,
    },
    'private': isPrivate,
    'parent_id': parentId,
    'content_attributes': contentAttributes,
    'reactions': reactions.map((r) => r.toJson()).toList(),
  };

  factory Message.fromJson(Map<String, dynamic> json) {
    // 1. Anexos seguros (inclusive se vierem dentro de content_attributes)
    final rawAttachments = json['attachments'] ??
        (json['content_attributes'] is Map ? (json['content_attributes'] as Map)['attachments'] : null);
    final List<Attachment> attachmentsList = [];
    if (rawAttachments is List) {
      for (final a in rawAttachments) {
        if (a is Map) {
          try {
            attachmentsList.add(Attachment.fromJson(Map<String, dynamic>.from(a)));
          } catch (_) {}
        }
      }
    }

    // 2. Data segura no fuso horário local do dispositivo
    DateTime parsedDate;
    final rawCreated = json['created_at'];
    if (rawCreated is int) {
      parsedDate = DateTime.fromMillisecondsSinceEpoch(rawCreated * 1000).toLocal();
    } else if (rawCreated is String) {
      parsedDate = (DateTime.tryParse(rawCreated) ?? DateTime.now()).toLocal();
    } else {
      parsedDate = DateTime.now();
    }

    // 3. Sender seguro
    Map<String, dynamic>? senderObj;
    if (json['sender'] is Map) {
      try {
        senderObj = Map<String, dynamic>.from(json['sender'] as Map);
      } catch (_) {}
    }

    // 4. Content Attributes seguros
    Map<String, dynamic>? contentAttrs;
    if (json['content_attributes'] is Map) {
      try {
        contentAttrs = Map<String, dynamic>.from(json['content_attributes'] as Map);
      } catch (_) {}
    }

    // 5. Parent ID seguro
    int? parsedParentId;
    if (json['parent_id'] != null) {
      parsedParentId = json['parent_id'] is int ? json['parent_id'] as int : int.tryParse(json['parent_id'].toString());
    } else if (contentAttrs != null && contentAttrs['in_reply_to'] != null) {
      parsedParentId = contentAttrs['in_reply_to'] is int
          ? contentAttrs['in_reply_to'] as int
          : int.tryParse(contentAttrs['in_reply_to'].toString());
    }

    // 6. Sender ID seguro
    int? senderId;
    if (senderObj != null && senderObj['id'] != null) {
      senderId = senderObj['id'] is int ? senderObj['id'] as int : int.tryParse(senderObj['id'].toString());
    }

    // 7. Reações salvas no cache
    final rawReactions = json['reactions'];
    final List<MessageReaction> reactionsList = [];
    if (rawReactions is List) {
      for (final r in rawReactions) {
        if (r is Map) {
          try {
            reactionsList.add(MessageReaction.fromJson(Map<String, dynamic>.from(r)));
          } catch (_) {}
        }
      }
    }

    return Message(
      id: json['id'] is int ? json['id'] as int : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      content: json['content']?.toString() ?? '',
      messageType: json['message_type'] is int ? json['message_type'] as int : int.tryParse(json['message_type']?.toString() ?? '0') ?? 0,
      createdAt: parsedDate,
      status: json['status']?.toString() ?? 'sent',
      attachments: attachmentsList,
      senderName: senderObj?['name']?.toString(),
      senderId: senderId,
      senderAvatar: senderObj?['avatar_url']?.toString() ?? senderObj?['thumbnail']?.toString(),
      senderType: senderObj?['type']?.toString(),
      isPrivate: json['private'] == true,
      parentId: parsedParentId,
      contentAttributes: contentAttrs,
      reactions: reactionsList,
    );
  }
}

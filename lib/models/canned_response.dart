class CannedResponse {
  final int id;
  final String shortCode;
  final String content;

  const CannedResponse({
    required this.id,
    required this.shortCode,
    required this.content,
  });

  factory CannedResponse.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    return CannedResponse(
      id: rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '0') ?? 0,
      shortCode: (json['short_code'] ?? json['shortCode'] ?? '').toString().trim(),
      content: (json['content'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'short_code': shortCode,
        'content': content,
      };

  CannedResponse copyWith({
    int? id,
    String? shortCode,
    String? content,
  }) {
    return CannedResponse(
      id: id ?? this.id,
      shortCode: shortCode ?? this.shortCode,
      content: content ?? this.content,
    );
  }

  /// Expande variáveis dinâmicas comuns do Chatwoot (`{{contact.name}}`, `{{contact.first_name}}`, `{{agent.name}}`).
  String resolveContent({
    String? contactName,
    String? agentName,
  }) {
    var result = content;
    final cleanContact = (contactName ?? '').trim();
    final firstName = cleanContact.isNotEmpty
        ? cleanContact.split(RegExp(r'\s+')).first
        : '';
    final cleanAgent = (agentName ?? '').trim();
    final agentFirst = cleanAgent.isNotEmpty
        ? cleanAgent.split(RegExp(r'\s+')).first
        : '';

    if (cleanContact.isNotEmpty) {
      result = result
          .replaceAll(RegExp(r'\{\{\s*contact\.name\s*\}\}', caseSensitive: false), cleanContact)
          .replaceAll(RegExp(r'\{\{\s*contact\.first_name\s*\}\}', caseSensitive: false), firstName);
    }
    if (cleanAgent.isNotEmpty) {
      result = result
          .replaceAll(RegExp(r'\{\{\s*agent\.name\s*\}\}', caseSensitive: false), cleanAgent)
          .replaceAll(RegExp(r'\{\{\s*agent\.first_name\s*\}\}', caseSensitive: false), agentFirst);
    }
    return result;
  }
}

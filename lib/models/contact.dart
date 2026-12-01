class Contact {
  final int id;
  final String name;
  final String? phoneNumber;
  final String? email;
  final String? thumbnail;
  final Map<String, dynamic> additionalAttributes;
  final Map<String, dynamic> customAttributes;
  final List<String> labels;

  Contact({
    required this.id,
    required this.name,
    this.phoneNumber,
    this.email,
    this.thumbnail,
    this.additionalAttributes = const {},
    this.customAttributes = const {},
    this.labels = const [],
  });

  factory Contact.fromJson(Map<String, dynamic> json) {
    final rawThumb = (json['thumbnail'] ?? json['avatar_url'] ?? json['avatar']) as String?;
    final cleanThumb = (rawThumb != null && rawThumb.trim().isNotEmpty && rawThumb.trim().startsWith('http'))
        ? rawThumb.trim()
        : null;

    final rawAdditional = json['additional_attributes'];
    final rawCustom = json['custom_attributes'];
    final rawLabels = json['labels'];

    return Contact(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      name: (json['name'] as String?)?.trim() ?? 'Cliente',
      phoneNumber: json['phone_number'] as String?,
      email: json['email'] as String?,
      thumbnail: cleanThumb,
      additionalAttributes: rawAdditional is Map ? Map<String, dynamic>.from(rawAdditional) : const {},
      customAttributes: rawCustom is Map ? Map<String, dynamic>.from(rawCustom) : const {},
      labels: rawLabels is List ? rawLabels.map((e) => e.toString()).where((e) => e.isNotEmpty).toList() : const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'phone_number': phoneNumber,
      'email': email,
      'thumbnail': thumbnail,
      'additional_attributes': additionalAttributes,
      'custom_attributes': customAttributes,
      'labels': labels,
    };
  }
}

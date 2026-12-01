import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/message.dart';

class MessagesCacheService {
  static dynamic _sanitizeForJson(dynamic value) {
    if (value == null || value is num || value is bool || value is String) return value;
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), _sanitizeForJson(v)));
    }
    if (value is Iterable) {
      return value.map(_sanitizeForJson).toList();
    }
    return value.toString();
  }

  static Future<File> _getCacheFile(int conversationId) async {
    final appDir = await getApplicationDocumentsDirectory();
    final cacheDir = Directory('${appDir.path}/chat_cache');
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    return File('${cacheDir.path}/conv_$conversationId.json');
  }

  /// Salva mensagens da conversa no cache offline local (dupla camada: Arquivo Local + SharedPreferences)
  static Future<void> saveMessages(int conversationId, List<Message> messages) async {
    // NUNCA sobrescreve cache com lista vazia em caso de desconexão offline
    if (messages.isEmpty) return;
    try {
      final jsonList = messages.map((m) => _sanitizeForJson(m.toJson())).toList();
      final encoded = jsonEncode(jsonList);

      // 1. Salva em Arquivo local primeiro (sem limite de armazenamento no SQLite/XML do SharedPreferences)
      try {
        final file = await _getCacheFile(conversationId);
        await file.writeAsString(encoded);
      } catch (_) {}

      // 2. Salva em SharedPreferences em bloco isolado
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('cache_msgs_$conversationId', encoded);
      } catch (_) {}
    } catch (_) {}
  }

  /// Recupera mensagens da conversa do cache offline local (estilo WhatsApp)
  static Future<List<Message>> getCachedMessages(int conversationId) async {
    // 1. Tenta recuperar do SharedPreferences (instantâneo)
    try {
      final prefs = await SharedPreferences.getInstance();
      final content = prefs.getString('cache_msgs_$conversationId');
      if (content != null && content.isNotEmpty) {
        final decoded = jsonDecode(content);
        if (decoded is List) {
          final msgs = decoded
              .whereType<Map>()
              .map((m) => Message.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          if (msgs.isNotEmpty) return msgs;
        }
      }
    } catch (_) {}

    // 2. Se não estiver no SharedPreferences, tenta arquivo local
    try {
      final file = await _getCacheFile(conversationId);
      if (await file.exists()) {
        final content = await file.readAsString();
        if (content.isNotEmpty) {
          final decoded = jsonDecode(content);
          if (decoded is List) {
            return decoded
                .whereType<Map>()
                .map((m) => Message.fromJson(Map<String, dynamic>.from(m)))
                .toList();
          }
        }
      }
    } catch (_) {}

    return [];
  }
}

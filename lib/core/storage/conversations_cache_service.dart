import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/conversation.dart';

class ConversationsCacheService {
  static const _keyConversations = 'chatwoot_cached_conversations';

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

  static Future<File> _getCacheFile() async {
    final appDir = await getApplicationDocumentsDirectory();
    final cacheDir = Directory('${appDir.path}/chat_cache');
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    return File('${cacheDir.path}/conversations.json');
  }

  /// Salva lista de conversas no cache persistente offline (dupla camada)
  static Future<void> saveConversations(List<Conversation> conversations) async {
    // NUNCA sobrescreve cache com lista vazia em caso de falha de rede offline
    if (conversations.isEmpty) return;
    try {
      final jsonList = conversations.map((c) => _sanitizeForJson(c.toJson())).toList();
      final encoded = jsonEncode(jsonList);

      // 1. Salva em Arquivo local (sem limite de tamanho)
      try {
        final file = await _getCacheFile();
        await file.writeAsString(encoded);
      } catch (_) {}

      // 2. Salva em SharedPreferences (acesso instantâneo)
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_keyConversations, encoded);
      } catch (_) {}
    } catch (_) {}
  }

  /// Recupera conversas do cache offline instantaneamente
  static Future<List<Conversation>> getCachedConversations() async {
    // 1. Tenta recuperar do SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final content = prefs.getString(_keyConversations);
      if (content != null && content.isNotEmpty) {
        final decoded = jsonDecode(content);
        if (decoded is List) {
          final list = decoded
              .whereType<Map>()
              .map((m) => Conversation.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          if (list.isNotEmpty) return list;
        }
      }
    } catch (_) {}

    // 2. Tenta recuperar do Arquivo local como fallback
    try {
      final file = await _getCacheFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        if (content.isNotEmpty) {
          final decoded = jsonDecode(content);
          if (decoded is List) {
            return decoded
                .whereType<Map>()
                .map((m) => Conversation.fromJson(Map<String, dynamic>.from(m)))
                .toList();
          }
        }
      }
    } catch (_) {}

    return [];
  }

  /// Busca uma conversa específica no cache local instantaneamente
  static Future<Conversation?> getConversationById(int id) async {
    try {
      final list = await getCachedConversations();
      for (final conv in list) {
        if (conv.id == id) return conv;
      }
    } catch (_) {}
    return null;
  }
}

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class StorageService {
  static const _secureStorage = FlutterSecureStorage();

  static const _keyUrl = 'chatwoot_url';
  static const _keyToken = 'chatwoot_token';
  static const _keyAccountId = 'chatwoot_account_id';
  static const _keyInboxId = 'chatwoot_inbox_id';
  static const _keyUserId = 'chatwoot_user_id';
  static const _keyUserName = 'chatwoot_user_name';
  static const _keyUserEmail = 'chatwoot_user_email';
  static const _keyUserAvatar = 'chatwoot_user_avatar';
  static const _keyGeminiKey = 'gemini_api_key';
  static const _keyAgentEmail = 'agent_email';
  static const _keyAutoTranscript = 'auto_transcript_email';
  static const _keyCountryCode = 'default_country_code';
  static const _keyAutoCompress = 'auto_compress_media';
  static const _keyLiquidGlassRefraction = 'liquid_glass_refraction_enabled';

  // Configurações Principais
  static Future<void> saveCredentials({
    required String url,
    required String token,
    int? accountId,
    int? inboxId,
    int? userId,
    String? userName,
    String? userEmail,
    String? userAvatar,
    String? geminiKey,
  }) async {
    // Sanitiza URL removendo barra final
    final cleanUrl = url.trim().endsWith('/') ? url.trim().substring(0, url.trim().length - 1) : url.trim();

    await _secureStorage.write(key: _keyToken, value: token.trim());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUrl, cleanUrl);
    await prefs.setString(_keyToken, token.trim());

    if (accountId != null) await prefs.setInt(_keyAccountId, accountId);
    if (inboxId != null) await prefs.setInt(_keyInboxId, inboxId);
    if (userId != null) await prefs.setInt(_keyUserId, userId);
    if (userName != null) await prefs.setString(_keyUserName, userName);
    if (userEmail != null) await prefs.setString(_keyUserEmail, userEmail);
    if (userAvatar != null) await prefs.setString(_keyUserAvatar, userAvatar);
    if (geminiKey != null) await _secureStorage.write(key: _keyGeminiKey, value: geminiKey.trim());
  }

  static Future<int?> getUserId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyUserId);
  }

  static Future<String?> getUserName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyUserName);
  }

  static Future<String?> getUserEmail() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyUserEmail);
  }

  static Future<String?> getUserAvatar() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyUserAvatar);
  }

  static Future<void> setUserAvatar(String avatarUrl) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUserAvatar, avatarUrl);
  }

  static Future<String?> getUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyUrl);
  }

  static Future<void> saveUrl(String url) async {
    final cleanUrl = url.trim().endsWith('/') ? url.trim().substring(0, url.trim().length - 1) : url.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUrl, cleanUrl);
  }

  static Future<String?> getToken() async {
    final token = await _secureStorage.read(key: _keyToken);
    if (token != null && token.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(_keyToken) != token) {
          await prefs.setString(_keyToken, token);
        }
      } catch (_) {}
    }
    return token;
  }

  static Future<int?> getAccountId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyAccountId);
  }

  static Future<int?> getInboxId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyInboxId);
  }

  static Future<String?> getGeminiKey() async {
    return await _secureStorage.read(key: _keyGeminiKey);
  }

  static Future<void> saveGeminiKey(String? key) async {
    if (key == null || key.trim().isEmpty) {
      await _secureStorage.delete(key: _keyGeminiKey);
    } else {
      await _secureStorage.write(key: _keyGeminiKey, value: key.trim());
    }
  }

  static Future<String> getCountryCode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyCountryCode) ?? '+55';
  }

  static Future<void> setCountryCode(String code) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyCountryCode, code.trim());
  }

  static Future<bool> isAutoCompress() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyAutoCompress) ?? true;
  }

  static Future<void> setAutoCompress(bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyAutoCompress, val);
  }

  static Future<bool> isLiquidGlassRefractionEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyLiquidGlassRefraction) ?? true;
  }

  static Future<void> setLiquidGlassRefractionEnabled(bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyLiquidGlassRefraction, val);
  }

  static Future<bool> isConfigured() async {
    final url = await getUrl();
    final token = await getToken();
    return url != null && url.isNotEmpty && token != null && token.isNotEmpty;
  }

  static Future<void> clearAll() async {
    await _secureStorage.deleteAll();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  }
}

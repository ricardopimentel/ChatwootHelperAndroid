import 'dart:convert';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../network/api_client.dart';
import '../storage/storage_service.dart';
import '../../models/reminder.dart';
import '../../services/chatwoot_service.dart';

class NotificationService {
  static const MethodChannel _channel = MethodChannel('com.chatwoot.helper/notifications');

  static const String _prefEnabled = 'pref_notif_enabled';
  static const String _prefSound = 'pref_notif_sound';
  static const String _prefVibrate = 'pref_notif_vibrate';
  static const String _prefOnlyMentions = 'pref_notif_only_mentions';
  static const String _prefFcmToken = 'pref_fcm_token';
  static const String _prefInboxFilterEnabled = 'pref_notif_inbox_filter_enabled';
  static const String _prefAllowedInboxIds = 'pref_notif_allowed_inbox_ids';
  static const String _prefInboxesMapJson = 'pref_inboxes_map_json';

  static void Function(int conversationId)? _onOpenConversationCallback;
  static void Function(int contactId)? _onOpenContactCallback;
  static void Function(int tabIndex)? _onOpenTabCallback;
  static void Function(String action)? _onMassSenderActionCallback;
  static bool _channelHandlerRegistered = false;
  static bool _syncing = false;
  static DateTime? _lastSyncTime;
  static int? _activeConversationId;

  static void _ensureMethodCallHandler() {
    if (_channelHandlerRegistered) return;
    _channelHandlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onOpenConversation') {
        final id = call.arguments;
        if (id is int && id > 0) {
          _onOpenConversationCallback?.call(id);
        }
      } else if (call.method == 'onOpenContact') {
        final cid = call.arguments;
        if (cid is int && cid > 0) {
          _onOpenContactCallback?.call(cid);
        }
      } else if (call.method == 'onOpenTab') {
        final tabIdx = call.arguments;
        if (tabIdx is int && tabIdx >= 0) {
          _onOpenTabCallback?.call(tabIdx);
        }
      } else if (call.method == 'onMassSenderAction') {
        final action = call.arguments?.toString();
        if (action != null && action.isNotEmpty) {
          _onMassSenderActionCallback?.call(action);
        }
      }
    });
  }

  /// Define a conversa que o usuário está visualizando no momento para suprimir notificações duplicadas
  static Future<void> setActiveConversation(int? conversationId) async {
    _activeConversationId = conversationId;
    try {
      await _channel.invokeMethod('setActiveConversationId', {
        'conversationId': conversationId ?? -1,
      });
    } catch (_) {}
  }

  static int? get activeConversationId => _activeConversationId;

  /// Obtém o ID da conversa se o app foi aberto ao tocar numa notificação
  static Future<int?> getInitialConversationId() async {
    try {
      final int? id = await _channel.invokeMethod<int>('getInitialConversationId');
      return id;
    } catch (_) {
      return null;
    }
  }

  /// Obtém o ID do contato se o app foi aberto ao tocar numa notificação de lembrete
  static Future<int?> getInitialContactId() async {
    try {
      final int? id = await _channel.invokeMethod<int>('getInitialContactId');
      return id;
    } catch (_) {
      return null;
    }
  }

  /// Escuta toques em notificações de conversa enquanto o app está aberto ou em segundo plano
  static void listenToOpenConversation(void Function(int conversationId) onOpen) {
    _onOpenConversationCallback = onOpen;
    _ensureMethodCallHandler();
  }

  /// Escuta toques em notificações de lembretes vinculados a contato
  static void listenToOpenContact(void Function(int contactId) onOpen) {
    _onOpenContactCallback = onOpen;
    _ensureMethodCallHandler();
  }

  /// Obtém índice da aba inicial caso o app tenha sido aberto por uma notificação viva (ex: Disparos)
  static Future<int?> getInitialTab() async {
    try {
      return await _channel.invokeMethod<int>('getInitialTab');
    } catch (_) {
      return null;
    }
  }

  /// Escuta abertura direta de aba vinda de notificação (ex: tocar na notificação viva de Disparo em Massa)
  static void listenToOpenTab(void Function(int tabIndex) onOpenTab) {
    _onOpenTabCallback = onOpenTab;
    _ensureMethodCallHandler();
  }

  /// Escuta botões Pausar/Retomar e Cancelar clicados diretamente na notificação viva de Disparo em Massa
  static void listenToMassSenderAction(void Function(String action)? onAction) {
    _onMassSenderActionCallback = onAction;
    if (onAction != null) _ensureMethodCallHandler();
  }

  /// Inicia ou atualiza o Foreground Service e a Notificação Viva de progresso do Disparo em Massa
  static Future<void> startOrUpdateMassSenderNotification({
    required int processed,
    required int total,
    required int successCount,
    required int errorCount,
    required String statusText,
    String? inboxName,
    bool isPaused = false,
  }) async {
    try {
      await _channel.invokeMethod('startOrUpdateMassSenderNotification', {
        'processed': processed,
        'total': total,
        'successCount': successCount,
        'errorCount': errorCount,
        'statusText': statusText,
        'inboxName': inboxName ?? '',
        'isPaused': isPaused,
      });
    } catch (_) {}
  }

  /// Encerra o Foreground Service e exibe a notificação final de conclusão/cancelamento do Disparo em Massa
  static Future<void> finishMassSenderNotification({
    required int successCount,
    required int errorCount,
    required int total,
    required bool cancelled,
    String? inboxName,
  }) async {
    try {
      await _channel.invokeMethod('finishMassSenderNotification', {
        'successCount': successCount,
        'errorCount': errorCount,
        'total': total,
        'cancelled': cancelled,
        'inboxName': inboxName ?? '',
      });
    } catch (_) {}
  }

  /// Sincroniza alarmes exatos nativos no Android para todos os lembretes pendentes futuros
  static Future<void> syncReminderAlarms(List<Reminder> reminders) async {
    try {
      final now = DateTime.now();
      final List<Map<String, dynamic>> payload = [];
      for (final r in reminders) {
        if (r.isCompleted) continue;
        final dt = r.reminderDate;
        if (dt == null || !dt.isAfter(now)) continue;

        final rc = (r.id.hashCode.abs() % 2000000000) + 1000;
        final body = r.description.isNotEmpty
            ? '${r.title}\n${r.description}'
            : r.title;

        payload.add({
          'requestCode': rc,
          'contactId': r.contactId,
          'title': 'Lembrete • ${r.contactName}',
          'body': body,
          'triggerAtMillis': dt.millisecondsSinceEpoch,
        });
      }

      await _channel.invokeMethod('syncReminderAlarms', {'alarms': payload});
    } catch (_) {}
  }

  /// Inicializa o serviço e solicita permissões no Android 13+
  static Future<void> initialize() async {
    try {
      // 1. Permissão de Notificação do Android 13+
      try {
        final status = await Permission.notification.status;
        if (!status.isGranted) {
          await Permission.notification.request();
        }
      } catch (_) {}

      // 2. Permissão do Firebase Messaging
      final messaging = FirebaseMessaging.instance;
      try {
        await messaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
      } catch (_) {}

      // 3. Ouvinte de mensagens recebidas em primeiro plano
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        handleRemoteMessage(message);
      });

      // 4. Sincronização e registro automático do Token FCM (sem necessidade de clique manual)
      autoSyncToken(force: true);

      messaging.onTokenRefresh.listen((newToken) async {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_prefFcmToken, newToken);
          await registerFcmTokenInChatwoot(newToken);
        } catch (_) {}
      });
    } catch (_) {}
  }

  /// Sincronização automática contínua do Token FCM com o Chatwoot
  static void autoSyncToken({bool force = false}) {
    if (_syncing && !force) return;
    if (!force && _lastSyncTime != null && DateTime.now().difference(_lastSyncTime!).inMinutes < 10) {
      return;
    }

    _syncing = true;
    Future.microtask(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        String? fcmToken = prefs.getString(_prefFcmToken);

        // Se já tiver um token salvo, registra imediatamente
        if (fcmToken != null && fcmToken.isNotEmpty) {
          final ok = await registerFcmTokenInChatwoot(fcmToken);
          if (ok) _lastSyncTime = DateTime.now();
        }

        // Tenta obter o token atualizado do Firebase com retentativas
        for (int i = 0; i < 3; i++) {
          try {
            final freshToken = await FirebaseMessaging.instance.getToken().timeout(
              const Duration(seconds: 10),
              onTimeout: () => null,
            );
            if (freshToken != null && freshToken.isNotEmpty) {
              await prefs.setString(_prefFcmToken, freshToken);
              final ok = await registerFcmTokenInChatwoot(freshToken);
              if (ok) {
                _lastSyncTime = DateTime.now();
                break;
              }
            }
          } catch (_) {}
          await Future.delayed(Duration(seconds: 3 * (i + 1)));
        }
      } catch (_) {
      } finally {
        _syncing = false;
      }
    });
  }

  /// Registra o Token FCM do celular na API do Chatwoot
  static Future<bool> registerFcmTokenInChatwoot(String fcmToken) async {
    try {
      final url = await StorageService.getUrl();
      final token = await StorageService.getToken();
      if (url == null || token == null || url.isEmpty || token.isEmpty) return false;

      final dio = await ApiClient.getInstance();
      final response = await dio.post(
        '/api/v1/notification_subscriptions',
        data: {
          'subscription_type': 'fcm',
          'subscription_attributes': {
            'deviceName': 'Android Device',
            'devicePlatform': 'android',
            'device_name': 'Android App',
            'device_platform': 'android',
            'push_token': fcmToken,
          },
        },
      );
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      return false;
    }
  }

  /// Trata mensagens recebidas pelo Firebase (Foreground ou Background)
  static Future<void> handleRemoteMessage(RemoteMessage message) async {
    try {
      final enabled = await isEnabled();
      if (!enabled) return;

      String title = message.notification?.title ?? '';
      String body = message.notification?.body ?? '';
      int? conversationId;
      int? inboxId;
      String? inboxName;
      String? avatarUrl;

      final data = message.data;
      if (data.isNotEmpty) {
        if (title.isEmpty && data['title'] != null) {
          title = data['title'].toString();
        }
        if (body.isEmpty) {
          body = data['body']?.toString() ?? data['content']?.toString() ?? '';
        }
        if (data['conversation_id'] != null) {
          conversationId = int.tryParse(data['conversation_id'].toString());
        } else if (data['id'] != null) {
          conversationId = int.tryParse(data['id'].toString());
        }
        if (data['inbox_id'] != null) {
          inboxId = int.tryParse(data['inbox_id'].toString());
        }
        if (data['inbox_name'] != null) {
          inboxName = data['inbox_name'].toString();
        }
        if (data['notification'] != null) {
          try {
            final notifObj = jsonDecode(data['notification'].toString());
            if (notifObj is Map) {
              conversationId ??= int.tryParse(notifObj['conversation_id']?.toString() ?? '');
              inboxId ??= int.tryParse(notifObj['inbox_id']?.toString() ?? '');
              final actor = notifObj['primary_actor'];
              if (actor is Map) {
                conversationId ??= int.tryParse((actor['conversation_id'] ?? actor['id'])?.toString() ?? '');
                inboxId ??= int.tryParse(actor['inbox_id']?.toString() ?? '');
              }
            }
          } catch (_) {}
        }

        avatarUrl = data['avatar_url']?.toString() ?? data['thumbnail']?.toString();
      }

      if (_activeConversationId != null && _activeConversationId == conversationId) {
        // Conversa aberta na tela: ignora notificação da barra de status
        return;
      }

      // Resolve inboxId/inboxName consultando a conversa caso não tenha vindo no push
      if ((inboxId == null || inboxId <= 0) && conversationId != null && conversationId > 0) {
        try {
          final accountId = await StorageService.getAccountId();
          if (accountId != null && accountId > 0) {
            final conv = await ChatwootService.getConversationById(
              accountId: accountId,
              conversationId: conversationId,
            );
            if (conv != null) {
              inboxId = conv.inboxId;
              if (conv.inboxName != null && conv.inboxName!.isNotEmpty) {
                inboxName = conv.inboxName;
              }
            }
          }
        } catch (_) {}
      }

      // Aplica filtro por Caixas de Entrada selecionadas nos Ajustes
      final allowed = await isInboxAllowed(inboxId);
      if (!allowed) return;

      // Resolve o rótulo da caixa de entrada pelo cache salvo
      if ((inboxName == null || inboxName.isEmpty) && inboxId != null && inboxId > 0) {
        final inboxesMap = await getInboxesMap();
        inboxName = inboxesMap[inboxId];
      }

      if (title.isEmpty) title = 'Chatwoot Helper';
      if (body.isEmpty) body = 'Nova mensagem recebida';

      final onlyMentions = await isOnlyMentions();
      if (onlyMentions) {
        final isMention = body.contains('@') || (data['notification_type'] == 'conversation_mention');
        if (!isMention) return;
      }

      await showNotification(
        id: conversationId ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title: title,
        body: body,
        conversationId: conversationId,
        inboxName: inboxName,
        avatarUrl: avatarUrl,
      );
    } catch (_) {}
  }

  // Configurações
  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefEnabled) ?? true;
  }

  static Future<void> setEnabled(bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefEnabled, val);
  }

  static Future<bool> isSoundEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefSound) ?? true;
  }

  static Future<void> setSoundEnabled(bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefSound, val);
  }

  static Future<bool> isVibrateEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefVibrate) ?? true;
  }

  static Future<void> setVibrateEnabled(bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefVibrate, val);
  }

  static Future<bool> isOnlyMentions() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefOnlyMentions) ?? false;
  }

  static Future<void> setOnlyMentions(bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefOnlyMentions, val);
  }

  static Future<String?> getFcmToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefFcmToken);
  }

  /// Verifica se o filtro por caixas de entrada está ativo
  static Future<bool> isInboxFilterEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefInboxFilterEnabled) ?? false;
  }

  /// Retorna o conjunto de IDs de caixas de entrada permitidas para notificações
  static Future<Set<int>> getAllowedInboxIds() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefAllowedInboxIds);
    if (raw == null || raw.isEmpty) return <int>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => int.tryParse(e.toString()) ?? -1)
            .where((id) => id > 0)
            .toSet();
      }
    } catch (_) {}
    return <int>{};
  }

  /// Salva a configuração do filtro de caixas de entrada (compartilhada com o Android nativo)
  static Future<void> setInboxNotificationFilter({
    required bool enabled,
    required Set<int> inboxIds,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefInboxFilterEnabled, enabled);
    await prefs.setString(_prefAllowedInboxIds, jsonEncode(inboxIds.toList()));
  }

  /// Salva o mapa de ID -> Nome das caixas de entrada para exibição rápida nas notificações (Dart + Android nativo)
  static Future<void> saveInboxesMap(Map<int, String> inboxesMap) async {
    if (inboxesMap.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final stringKeyMap = <String, String>{};
    inboxesMap.forEach((k, v) {
      if (k > 0 && v.trim().isNotEmpty) {
        stringKeyMap[k.toString()] = v.trim();
      }
    });
    if (stringKeyMap.isNotEmpty) {
      await prefs.setString(_prefInboxesMapJson, jsonEncode(stringKeyMap));
    }
  }

  /// Recupera o mapa salvo de ID -> Nome das caixas de entrada
  static Future<Map<int, String>> getInboxesMap() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefInboxesMapJson);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final result = <int, String>{};
        decoded.forEach((k, v) {
          final id = int.tryParse(k.toString());
          final name = v?.toString().trim() ?? '';
          if (id != null && id > 0 && name.isNotEmpty) {
            result[id] = name;
          }
        });
        return result;
      }
    } catch (_) {}
    return {};
  }

  /// Verifica se uma caixa de entrada está autorizada a disparar notificações
  static Future<bool> isInboxAllowed(int? inboxId) async {
    final filterEnabled = await isInboxFilterEnabled();
    if (!filterEnabled) return true;
    final allowed = await getAllowedInboxIds();
    if (allowed.isEmpty) return false;
    if (inboxId == null || inboxId <= 0) return false;
    return allowed.contains(inboxId);
  }

  /// Exibe notificação nativa no Android
  static Future<void> showNotification({
    required int id,
    required String title,
    required String body,
    int? conversationId,
    String? inboxName,
    String? avatarUrl,
    bool force = false,
  }) async {
    if (!force) {
      final enabled = await isEnabled();
      if (!enabled) return;
    }

    final sound = await isSoundEnabled();
    final vibrate = await isVibrateEnabled();

    try {
      await _channel.invokeMethod('showNotification', {
        'id': id,
        'title': title,
        'body': body,
        'conversationId': conversationId,
        'inboxName': inboxName,
        'avatarUrl': avatarUrl,
        'sound': sound,
        'vibrate': vibrate,
      });
    } catch (_) {}
  }

  static Future<void> cancel(int id) async {
    try {
      await _channel.invokeMethod('cancelNotification', {'id': id});
    } catch (_) {}
  }

  static Future<void> cancelAll() async {
    try {
      await _channel.invokeMethod('cancelAll');
    } catch (_) {}
  }

  /// Verifica se o app já tem permissão para ignorar otimização de bateria (tempo real sem atraso)
  static Future<bool> isBatteryOptimizationIgnored() async {
    try {
      final bool? isIgnored = await _channel.invokeMethod<bool>('isBatteryOptimizationIgnored');
      return isIgnored ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Solicita ao usuário a isenção de economia de bateria (para notificações instantâneas como no WhatsApp)
  static Future<bool> requestIgnoreBatteryOptimizations() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Abre a tela de informações do aplicativo nas configurações do Android (para marcar Bateria -> Irrestrito no Samsung)
  static Future<bool> openAppSettings() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>('openAppSettings');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }
}

import 'dart:convert';
import 'dart:io';
import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/services/notification_service.dart';
import '../core/storage/storage_service.dart';
import '../models/reminder.dart';
import 'chatwoot_service.dart';

class ReminderService {
  static const String reminderIndexLabel = 'cw-lembrete';
  static const String reminderAttrKey = 'cw_reminders';
  static const String _keyCache = 'chatwoot_reminders_v2_cache';

  static final ValueNotifier<List<Reminder>> remindersNotifier = ValueNotifier<List<Reminder>>([]);
  static final ValueNotifier<List<String>> accountLabelsNotifier = ValueNotifier<List<String>>([]);

  static bool _isSyncing = false;
  static DateTime? _lastSyncAt;

  /// Carrega instantaneamente os lembretes em cache local (filtrados pela visibilidade do usuário atual)
  static Future<List<Reminder>> getCachedReminders() async {
    final prefs = await SharedPreferences.getInstance();
    final currentUserId = await StorageService.getUserId();
    final rawJson = prefs.getString(_keyCache);
    if (rawJson == null || rawJson.isEmpty) {
      remindersNotifier.value = [];
      return [];
    }

    try {
      final list = jsonDecode(rawJson) as List<dynamic>;
      final reminders = list
          .whereType<Map>()
          .map((item) => Reminder.fromJson(Map<String, dynamic>.from(item)))
          .where((r) => r.isVisibleTo(currentUserId))
          .toList();
      _sortReminders(reminders);
      remindersNotifier.value = reminders;
      return reminders;
    } catch (_) {
      return [];
    }
  }

  /// Compatibilidade: retorna cache e sincroniza em seguida se solicitado
  static Future<List<Reminder>> getReminders({bool forceRemote = false}) async {
    if (!forceRemote && remindersNotifier.value.isNotEmpty) {
      return remindersNotifier.value;
    }
    final cached = await getCachedReminders();
    if (forceRemote || _lastSyncAt == null) {
      return await syncReminders();
    }
    return cached;
  }

  /// Sincroniza todos os lembretes diretamente dos contatos do Chatwoot (sem precisar de login Google)
  static Future<List<Reminder>> syncReminders({bool silent = false}) async {
    if (_isSyncing && silent) return remindersNotifier.value;
    _isSyncing = true;

    try {
      final accountId = await StorageService.getAccountId();
      final currentUserId = await StorageService.getUserId();
      if (accountId == null || accountId <= 0) {
        return await getCachedReminders();
      }

      // Carrega labels da conta em paralelo para filtros e autocompletar
      ChatwootService.getAccountLabels(accountId).then((rawLabels) {
        final titles = rawLabels
            .map((l) => (l['title'] ?? l['name'] ?? '').toString().trim())
            .where((t) => t.isNotEmpty && t.toLowerCase() != reminderIndexLabel)
            .toSet()
            .toList()
          ..sort();
        accountLabelsNotifier.value = titles;
      }).catchError((_) {});

      // Busca apenas os contatos que possuem a label índice 'cw-lembrete'
      final contacts = await ChatwootService.fetchContactsWithLabel(
        accountId: accountId,
        label: reminderIndexLabel,
      );

      final List<Reminder> visibleReminders = [];

      for (final contactMap in contacts) {
        final contactId = contactMap['id'] is int
            ? contactMap['id'] as int
            : int.tryParse(contactMap['id']?.toString() ?? '0') ?? 0;
        if (contactId <= 0) continue;

        final contactName = (contactMap['name'] as String?)?.trim() ?? 'Cliente';
        final contactPhone = contactMap['phone_number'] as String?;
        final contactEmail = contactMap['email'] as String?;
        final rawThumb = (contactMap['thumbnail'] ?? contactMap['avatar_url']) as String?;
        final contactAvatar = (rawThumb != null && rawThumb.startsWith('http')) ? rawThumb : null;

        final rawContactLabels = contactMap['labels'] ?? contactMap['label_list'];
        final contactLabels = rawContactLabels is List
            ? rawContactLabels
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty && e.toLowerCase() != reminderIndexLabel)
                .toList()
            : <String>[];

        final rawList = _extractRawRemindersFromContactMap(contactMap);
        for (final item in rawList) {
          final rem = Reminder.fromContactAttributeJson(
            item,
            contactId: contactId,
            contactName: contactName,
            contactPhone: contactPhone,
            contactEmail: contactEmail,
            contactAvatar: contactAvatar,
            contactLabels: contactLabels,
          );
          if (rem.id.isNotEmpty && rem.isVisibleTo(currentUserId)) {
            visibleReminders.add(rem);
          }
        }
      }

      _sortReminders(visibleReminders);
      await _persistCache(visibleReminders);
      remindersNotifier.value = visibleReminders;
      _lastSyncAt = DateTime.now();

      // Sincroniza alarmes nativos no Android apenas para lembretes com alarme futuro
      await NotificationService.syncReminderAlarms(visibleReminders);

      return visibleReminders;
    } catch (_) {
      return remindersNotifier.value.isNotEmpty
          ? remindersNotifier.value
          : await getCachedReminders();
    } finally {
      _isSyncing = false;
    }
  }

  /// Extrai a lista bruta de lembretes de um mapa de contato (checa custom_attributes e additional_attributes)
  static List<Map<String, dynamic>> _extractRawRemindersFromContactMap(Map<String, dynamic> contactMap) {
    final custom = contactMap['custom_attributes'];
    if (custom is Map && custom.containsKey(reminderAttrKey)) {
      final list = _decodeRemindersValue(custom[reminderAttrKey]);
      if (list.isNotEmpty) return list;
    }
    final additional = contactMap['additional_attributes'];
    if (additional is Map && additional.containsKey(reminderAttrKey)) {
      final list = _decodeRemindersValue(additional[reminderAttrKey]);
      if (list.isNotEmpty) return list;
    }
    return [];
  }

  static List<Map<String, dynamic>> _decodeRemindersValue(dynamic rawValue) {
    if (rawValue == null) return [];
    try {
      dynamic decoded = rawValue;
      if (rawValue is String) {
        final trimmed = rawValue.trim();
        if (trimmed.isEmpty) return [];
        decoded = jsonDecode(trimmed);
      }
      if (decoded is List) {
        return decoded.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      }
    } catch (_) {}
    return [];
  }

  /// Retorna os lembretes visíveis de um contato específico
  static Future<List<Reminder>> getRemindersForContact(int contactId, {bool forceRemote = false}) async {
    if (contactId <= 0) return [];
    if (!forceRemote) {
      final fromMem = remindersNotifier.value.where((r) => r.contactId == contactId).toList();
      if (fromMem.isNotEmpty) return fromMem;
    }

    final accountId = await StorageService.getAccountId();
    final currentUserId = await StorageService.getUserId();
    if (accountId == null || accountId <= 0) {
      return remindersNotifier.value.where((r) => r.contactId == contactId).toList();
    }

    final contactMap = await ChatwootService.getContactById(accountId: accountId, contactId: contactId);
    if (contactMap == null) {
      return remindersNotifier.value.where((r) => r.contactId == contactId).toList();
    }

    final contactName = (contactMap['name'] as String?)?.trim() ?? 'Cliente';
    final contactPhone = contactMap['phone_number'] as String?;
    final contactEmail = contactMap['email'] as String?;
    final rawThumb = (contactMap['thumbnail'] ?? contactMap['avatar_url']) as String?;
    final contactAvatar = (rawThumb != null && rawThumb.startsWith('http')) ? rawThumb : null;
    final contactLabels = await ChatwootService.getContactLabels(accountId: accountId, contactId: contactId);
    final cleanContactLabels = contactLabels.where((l) => l.toLowerCase() != reminderIndexLabel).toList();

    final rawList = _extractRawRemindersFromContactMap(contactMap);
    final list = rawList
        .map((m) => Reminder.fromContactAttributeJson(
              m,
              contactId: contactId,
              contactName: contactName,
              contactPhone: contactPhone,
              contactEmail: contactEmail,
              contactAvatar: contactAvatar,
              contactLabels: cleanContactLabels,
            ))
        .where((r) => r.id.isNotEmpty && r.isVisibleTo(currentUserId))
        .toList();

    _sortReminders(list);
    return list;
  }

  /// Salva (cria ou atualiza) um lembrete diretamente no contato do Chatwoot com Read-Modify-Write seguro
  static Future<bool> saveReminder(Reminder reminder) async {
    final accountId = await StorageService.getAccountId();
    final currentUserId = await StorageService.getUserId() ?? 0;
    final currentUserName = await StorageService.getUserName() ?? 'Agente';

    if (accountId == null || accountId <= 0 || reminder.contactId <= 0) {
      return false;
    }

    final finalReminder = reminder.copyWith(
      createdById: reminder.createdById > 0 ? reminder.createdById : currentUserId,
      createdByName: reminder.createdByName.isNotEmpty ? reminder.createdByName : currentUserName,
      updatedAt: DateTime.now(),
    );

    // 1. Read-Modify-Write no contato preservando todos os atributos e lembretes privados de outros agentes
    final contactMap = await ChatwootService.getContactById(
      accountId: accountId,
      contactId: finalReminder.contactId,
    );
    if (contactMap == null) return false;

    final existingAdditional = contactMap['additional_attributes'] is Map
        ? Map<String, dynamic>.from(contactMap['additional_attributes'] as Map)
        : <String, dynamic>{};
    final existingCustom = contactMap['custom_attributes'] is Map
        ? Map<String, dynamic>.from(contactMap['custom_attributes'] as Map)
        : <String, dynamic>{};

    final rawList = _extractRawRemindersFromContactMap(contactMap);
    final idx = rawList.indexWhere((m) => m['id']?.toString() == finalReminder.id);
    if (idx >= 0) {
      rawList[idx] = finalReminder.toContactAttributeJson();
    } else {
      rawList.add(finalReminder.toContactAttributeJson());
    }

    final encoded = jsonEncode(rawList);
    existingCustom[reminderAttrKey] = encoded;
    existingAdditional[reminderAttrKey] = encoded;

    // Grava em custom_attributes e additional_attributes garantindo persistência em todas as versões do Chatwoot
    final updated = await ChatwootService.updateContactAttributes(
      accountId: accountId,
      contactId: finalReminder.contactId,
      customAttributes: existingCustom,
      additionalAttributes: existingAdditional,
    );
    if (!updated) return false;

    // 2. Garante que a label índice exista na conta e seja aplicada ao contato (preservando labels existentes)
    await ChatwootService.ensureAccountLabelExists(
      accountId: accountId,
      title: reminderIndexLabel,
    );
    final existingLabels = await ChatwootService.getContactLabels(
      accountId: accountId,
      contactId: finalReminder.contactId,
    );
    final hasIndexLabel = existingLabels.any((l) => l.toLowerCase() == reminderIndexLabel);
    if (!hasIndexLabel) {
      await ChatwootService.updateContactLabels(
        accountId: accountId,
        contactId: finalReminder.contactId,
        labels: [...existingLabels, reminderIndexLabel],
      );
    }

    // 3. Atualiza imediatamente o cache em memória e local + alarmes nativos
    final currentList = List<Reminder>.from(remindersNotifier.value);
    final enriched = finalReminder.copyWith(
      contactName: (contactMap['name'] as String?)?.trim().isNotEmpty == true
          ? (contactMap['name'] as String).trim()
          : finalReminder.contactName,
      contactPhone: (contactMap['phone_number'] as String?) ?? finalReminder.contactPhone,
      contactEmail: (contactMap['email'] as String?) ?? finalReminder.contactEmail,
      contactLabels: existingLabels.where((l) => l.toLowerCase() != reminderIndexLabel).toList(),
    );

    final localIdx = currentList.indexWhere((r) => r.id == enriched.id);
    if (localIdx >= 0) {
      currentList[localIdx] = enriched;
    } else {
      currentList.add(enriched);
    }
    _sortReminders(currentList);
    remindersNotifier.value = currentList;
    await _persistCache(currentList);
    await NotificationService.syncReminderAlarms(currentList);

    return true;
  }

  /// Alterna o status concluído/pendente de um lembrete
  static Future<bool> toggleReminder(Reminder reminder) async {
    final nextCompleted = !reminder.isCompleted;
    final updated = reminder.copyWith(
      isCompleted: nextCompleted,
      completedAt: nextCompleted ? DateTime.now() : null,
      clearCompletedAt: !nextCompleted,
      updatedAt: DateTime.now(),
    );
    return await saveReminder(updated);
  }

  /// Exclui um lembrete do contato (e remove a label índice caso não restem lembretes no contato)
  static Future<bool> deleteReminder(Reminder reminder) async {
    final accountId = await StorageService.getAccountId();
    if (accountId == null || accountId <= 0 || reminder.contactId <= 0) {
      return false;
    }

    final contactMap = await ChatwootService.getContactById(
      accountId: accountId,
      contactId: reminder.contactId,
    );
    if (contactMap == null) return false;

    final existingAdditional = contactMap['additional_attributes'] is Map
        ? Map<String, dynamic>.from(contactMap['additional_attributes'] as Map)
        : <String, dynamic>{};
    final existingCustom = contactMap['custom_attributes'] is Map
        ? Map<String, dynamic>.from(contactMap['custom_attributes'] as Map)
        : <String, dynamic>{};

    final rawList = _extractRawRemindersFromContactMap(contactMap);
    rawList.removeWhere((m) => m['id']?.toString() == reminder.id);

    final nextVal = rawList.isEmpty ? '' : jsonEncode(rawList);
    existingCustom[reminderAttrKey] = nextVal;
    existingAdditional[reminderAttrKey] = nextVal;

    final updated = await ChatwootService.updateContactAttributes(
      accountId: accountId,
      contactId: reminder.contactId,
      customAttributes: existingCustom,
      additionalAttributes: existingAdditional,
    );
    if (!updated) return false;

    // Se o contato não possui mais nenhum lembrete (de nenhum agente), remove a label técnica
    if (rawList.isEmpty) {
      final existingLabels = await ChatwootService.getContactLabels(
        accountId: accountId,
        contactId: reminder.contactId,
      );
      final cleaned = existingLabels.where((l) => l.toLowerCase() != reminderIndexLabel).toList();
      if (cleaned.length != existingLabels.length) {
        await ChatwootService.updateContactLabels(
          accountId: accountId,
          contactId: reminder.contactId,
          labels: cleaned,
        );
      }
    }

    // Atualiza cache + alarmes
    final currentList = List<Reminder>.from(remindersNotifier.value)
      ..removeWhere((r) => r.id == reminder.id);
    remindersNotifier.value = currentList;
    await _persistCache(currentList);
    await NotificationService.syncReminderAlarms(currentList);

    return true;
  }

  /// Verifica se um contato possui lembretes pendentes ativos (para badges na lista de conversas)
  static List<Reminder> getPendingRemindersForContactSync(int contactId) {
    if (contactId <= 0) return const [];
    return remindersNotifier.value
        .where((r) => r.contactId == contactId && !r.isCompleted)
        .toList();
  }

  /// Exporta uma lista específica (ex: filtrada) para arquivo CSV compatível com Excel (UTF-8 BOM)
  static Future<File> exportFilteredToCsvFile(List<Reminder> reminders) async {
    final dateFmt = DateFormat('dd/MM/yyyy HH:mm');
    final rows = <List<dynamic>>[
      [
        'ID Contato',
        'Nome',
        'Telefone',
        'Email',
        'Título',
        'Descrição',
        'Labels',
        'Alarme',
        'Visibilidade',
        'Criado Por',
        'Status',
      ]
    ];

    for (final r in reminders) {
      rows.add([
        r.contactId,
        r.contactName,
        r.contactPhone ?? '',
        r.contactEmail ?? '',
        r.title,
        r.description,
        r.allLabels.join(', '),
        r.reminderDate != null ? dateFmt.format(r.reminderDate!) : 'Sem alarme',
        r.isShared ? 'Compartilhado (Equipe)' : 'Individual',
        r.createdByName,
        r.isCompleted ? 'Concluído' : (r.isOverdue ? 'Atrasado' : 'Pendente'),
      ]);
    }

    final csvContent = '\uFEFF${const ListToCsvConverter().convert(rows)}';
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final fileName = 'lembretes_chatwoot_$stamp.csv';

    Directory? targetDir;
    try {
      final dlDir = Directory('/storage/emulated/0/Download');
      if (await dlDir.exists()) {
        targetDir = dlDir;
      }
    } catch (_) {}

    targetDir ??= await getApplicationDocumentsDirectory();
    final file = File('${targetDir.path}/$fileName');
    await file.writeAsString(csvContent, encoding: utf8);
    return file;
  }

  static void _sortReminders(List<Reminder> list) {
    list.sort((a, b) {
      if (a.isCompleted != b.isCompleted) {
        return a.isCompleted ? 1 : -1;
      }
      if (a.reminderDate != null && b.reminderDate != null) {
        return a.reminderDate!.compareTo(b.reminderDate!);
      }
      if (a.reminderDate != null) return -1;
      if (b.reminderDate != null) return 1;
      return b.updatedAt.compareTo(a.updatedAt);
    });
  }

  static Future<void> _persistCache(List<Reminder> reminders) async {
    final prefs = await SharedPreferences.getInstance();
    final list = reminders.map((r) => r.toJson()).toList();
    await prefs.setString(_keyCache, jsonEncode(list));
  }
}

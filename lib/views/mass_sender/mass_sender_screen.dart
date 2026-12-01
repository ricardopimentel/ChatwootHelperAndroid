import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';
import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/services/mass_sender_bridge.dart';
import '../../core/services/notification_service.dart';
import '../../core/storage/storage_service.dart';
import '../../services/chatwoot_service.dart';

enum _QueueItemStatus { pending, processing, sent, error }

class _BulkQueueItem {
  final int? contactId;
  final String name;
  final String phone;
  final String? reminderTitle;
  final String? reminderDescription;
  _QueueItemStatus status;
  String? errorMessage;

  _BulkQueueItem({
    this.contactId,
    required this.name,
    required this.phone,
    this.reminderTitle,
    this.reminderDescription,
    this.status = _QueueItemStatus.pending,
    this.errorMessage,
  });
}

class _BulkLogEntry {
  final String time;
  final String message;
  final String type; // 'info', 'success', 'error', 'warning'

  const _BulkLogEntry({
    required this.time,
    required this.message,
    this.type = 'info',
  });
}

class MassSenderScreen extends StatefulWidget {
  const MassSenderScreen({super.key});

  @override
  State<MassSenderScreen> createState() => _MassSenderScreenState();
}

class _MassSenderScreenState extends State<MassSenderScreen> {
  final _templateController = TextEditingController(
    text: '{saudacao}, {nome}! Tudo bem? Entramos em contato a respeito do seu atendimento.',
  );
  final _scrollController = ScrollController();

  String? _selectedSourceLabel;
  bool _fromReminders = false;
  List<_BulkQueueItem> _queue = [];

  List<Map<String, dynamic>> _inboxes = [];
  int? _selectedInboxId;
  bool _isLoadingInboxes = true;
  String _defaultCountryCode = '+55';

  // Anexo opcional
  File? _attachmentFile;
  String? _attachmentName;

  // Configurações Anti-Bloqueio (Meta / WhatsApp) e Segundo Plano
  double _minDelay = 15;
  double _maxDelay = 30;
  int _batchSize = 10;
  int _batchPauseSeconds = 60;
  bool _runInBackground = true;
  int _activeRunTotal = 0;

  // Estado de Execução
  bool _isSending = false;
  bool _isPaused = false;
  bool _cancelRequested = false;
  bool _hasFinishedRun = false;
  int _processedCount = 0;
  int _successCount = 0;
  int _errorCount = 0;
  String _timerBadgeText = 'Aguardando...';
  final List<_BulkLogEntry> _logs = [];

  @override
  void initState() {
    super.initState();
    _templateController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadInitialData();
    _consumeBridgeTargets();
    MassSenderBridge.pendingTargetsNotifier.addListener(_consumeBridgeTargets);
    NotificationService.listenToMassSenderAction(_handleNotificationAction);
  }

  String? get _selectedInboxName {
    if (_selectedInboxId == null) return null;
    for (final ibx in _inboxes) {
      final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id']?.toString() ?? '');
      if (id == _selectedInboxId) return ibx['name']?.toString();
    }
    return null;
  }

  void _handleNotificationAction(String action) {
    if (!mounted || !_isSending) return;
    if (action == 'toggle_pause') {
      setState(() => _isPaused = !_isPaused);
      _addLog(_isPaused ? '⏸️ Pausado pela notificação.' : '▶️ Retomado pela notificação.', type: 'warning');
      if (_runInBackground) {
        NotificationService.startOrUpdateMassSenderNotification(
          processed: _processedCount,
          total: _activeRunTotal > 0 ? _activeRunTotal : _queue.length,
          successCount: _successCount,
          errorCount: _errorCount,
          statusText: _isPaused ? 'Disparo pausado — toque em Retomar para continuar' : 'Retomando envios...',
          inboxName: _selectedInboxName,
          isPaused: _isPaused,
        );
      }
    } else if (action == 'cancel') {
      setState(() {
        _cancelRequested = true;
        _isPaused = false;
        _timerBadgeText = 'Cancelando...';
      });
      _addLog('🛑 Cancelamento solicitado pela notificação.', type: 'warning');
    }
  }

  Future<void> _loadInitialData() async {
    _defaultCountryCode = await StorageService.getCountryCode();
    await _loadInboxes();
  }

  void _consumeBridgeTargets() {
    final pending = MassSenderBridge.pendingTargetsNotifier.value;
    if (pending != null && pending.isNotEmpty) {
      final label = MassSenderBridge.pendingSourceLabelNotifier.value ?? 'Lembretes Filtrados';
      if (mounted) {
        setState(() {
          _queue = pending
              .map((t) => _BulkQueueItem(
                    contactId: t.contactId,
                    name: t.name,
                    phone: _normalizePhone(t.phone),
                    reminderTitle: t.reminderTitle,
                    reminderDescription: t.reminderDescription,
                  ))
              .toList();
          _selectedSourceLabel = label;
          _fromReminders = true;
          _resetRunStats();
        });
      }
      MassSenderBridge.clearPending();
    }
  }

  void _resetRunStats() {
    _processedCount = 0;
    _successCount = 0;
    _errorCount = 0;
    _hasFinishedRun = false;
    _isPaused = false;
    _cancelRequested = false;
    _timerBadgeText = 'Aguardando...';
    _logs.clear();
  }

  Future<void> _loadInboxes() async {
    final accountId = await StorageService.getAccountId();
    final savedInbox = await StorageService.getInboxId();
    if (accountId == null || accountId <= 0) {
      if (mounted) setState(() => _isLoadingInboxes = false);
      return;
    }

    if (mounted) setState(() => _isLoadingInboxes = true);
    final list = await ChatwootService.getInboxes(accountId);
    if (!mounted) return;
    setState(() {
      _inboxes = list;
      _isLoadingInboxes = false;
      if (list.isNotEmpty) {
        final hasSaved = savedInbox != null && list.any((i) => i['id'] == savedInbox);
        _selectedInboxId ??= hasSaved ? savedInbox : (list.first['id'] as int?);
      }
    });
  }

  @override
  void dispose() {
    NotificationService.listenToMassSenderAction(null);
    MassSenderBridge.pendingTargetsNotifier.removeListener(_consumeBridgeTargets);
    _templateController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String _normalizePhone(String rawPhone) {
    final cleanCountry = _defaultCountryCode.replaceAll(RegExp(r'\D'), '');
    return ChatwootService.formatPhoneE164(
      rawPhone,
      defaultCountryCode: cleanCountry.isNotEmpty ? cleanCountry : '55',
    );
  }

  String _getDynamicGreeting() {
    final hour = DateTime.now().hour;
    if (hour >= 5 && hour < 12) return 'Bom dia';
    if (hour >= 12 && hour < 18) return 'Boa tarde';
    return 'Boa noite';
  }

  /// Parser CSV robusto compatível com Excel PT-BR (`;`), Google Sheets (`,`), BOM UTF-8 e com ou sem cabeçalho
  Future<void> _pickCsvFile() async {
    try {
      // Usa FileType.any para evitar bloqueio de MIME type .csv no seletor do Android/Samsung/Drive
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
      );

      if (result == null || result.files.single.path == null) return;

      final picked = result.files.single;
      final fileName = picked.name;
      final lower = fileName.toLowerCase();
      if (!lower.endsWith('.csv') && !lower.endsWith('.txt')) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Selecione um arquivo no formato .CSV ou .TXT'),
            backgroundColor: AppColors.danger,
          ),
        );
        return;
      }

      final file = File(picked.path!);
      final bytes = await file.readAsBytes();
      String content;
      try {
        content = utf8.decode(bytes);
      } catch (_) {
        content = latin1.decode(bytes);
      }

      // Remove BOM UTF-8 se presente
      if (content.startsWith('\uFEFF')) {
        content = content.substring(1);
      }

      final nonEmptyLines = content
          .split(RegExp(r'\r\n|\n|\r'))
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();

      if (nonEmptyLines.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('O arquivo CSV está vazio.'), backgroundColor: AppColors.danger),
        );
        return;
      }

      // Detecta delimitador automaticamente (ponto-e-vírgula do Excel PT-BR vs vírgula padrão)
      final firstLine = nonEmptyLines.first;
      final semiCount = ';'.allMatches(firstLine).length;
      final commaCount = ','.allMatches(firstLine).length;
      final delimiter = semiCount >= commaCount && semiCount > 0 ? ';' : ',';

      final rows = CsvToListConverter(
        fieldDelimiter: delimiter,
        shouldParseNumbers: false,
        eol: '\n',
      ).convert(nonEmptyLines.join('\n'));

      if (rows.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível ler linhas válidas do CSV.'), backgroundColor: AppColors.danger),
        );
        return;
      }

      final firstRowLower = rows.first.map((c) => c.toString().trim().toLowerCase()).toList();
      int nameIdx = firstRowLower.indexWhere((h) => h.contains('nome') || h.contains('name') || h.contains('contato') || h.contains('cliente'));
      int phoneIdx = firstRowLower.indexWhere((h) =>
          h.contains('telef') || h.contains('fone') || h.contains('phone') || h.contains('cel') || h.contains('whats') || h.contains('num') || h.contains('tel'));
      int titleIdx = firstRowLower.indexWhere((h) => h.contains('título') || h.contains('titulo') || h.contains('lembrete'));
      int descIdx = firstRowLower.indexWhere((h) => h.contains('descri') || h.contains('nota') || h.contains('obs'));

      // Verifica se a 1ª linha é cabeçalho ou já é um contato
      final hasHeader = nameIdx >= 0 || phoneIdx >= 0;
      if (!hasHeader) {
        // Se não tem cabeçalho explícito, detecta qual coluna parece telefone (>= 8 dígitos)
        if (rows.first.length >= 2) {
          final col0Digits = rows.first[0].toString().replaceAll(RegExp(r'\D'), '').length;
          final col1Digits = rows.first[1].toString().replaceAll(RegExp(r'\D'), '').length;
          if (col0Digits >= 8 && col1Digits < 8) {
            phoneIdx = 0;
            nameIdx = 1;
          } else {
            nameIdx = 0;
            phoneIdx = 1;
          }
        } else {
          nameIdx = -1;
          phoneIdx = 0;
        }
      } else {
        if (nameIdx == -1) nameIdx = phoneIdx == 0 && rows.first.length > 1 ? 1 : 0;
        if (phoneIdx == -1) phoneIdx = rows.first.length > 1 ? 1 : 0;
      }

      final startRow = hasHeader ? 1 : 0;
      final parsed = <_BulkQueueItem>[];
      final seenPhones = <String>{};
      int duplicatesSkipped = 0;
      int invalidSkipped = 0;

      for (int i = startRow; i < rows.length; i++) {
        final row = rows[i];
        if (row.isEmpty) continue;

        final rawName = (nameIdx >= 0 && nameIdx < row.length) ? row[nameIdx].toString().trim() : '';
        final rawPhone = (phoneIdx >= 0 && phoneIdx < row.length) ? row[phoneIdx].toString().trim() : '';
        final rTitle = (titleIdx >= 0 && titleIdx < row.length) ? row[titleIdx].toString().trim() : null;
        final rDesc = (descIdx >= 0 && descIdx < row.length) ? row[descIdx].toString().trim() : null;

        final digits = rawPhone.replaceAll(RegExp(r'\D'), '');
        if (digits.length < 8) {
          invalidSkipped++;
          continue;
        }

        final normalized = _normalizePhone(rawPhone);
        final normDigits = normalized.replaceAll(RegExp(r'\D'), '');
        if (!seenPhones.add(normDigits)) {
          duplicatesSkipped++;
          continue;
        }

        parsed.add(_BulkQueueItem(
          name: rawName.isNotEmpty ? rawName : 'Cliente ${parsed.length + 1}',
          phone: normalized,
          reminderTitle: (rTitle != null && rTitle.isNotEmpty) ? rTitle : null,
          reminderDescription: (rDesc != null && rDesc.isNotEmpty) ? rDesc : null,
        ));
      }

      if (parsed.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Nenhum número de telefone válido encontrado no CSV. Use colunas Nome e Telefone.'),
            backgroundColor: AppColors.danger,
          ),
        );
        return;
      }

      setState(() {
        _selectedSourceLabel = fileName;
        _fromReminders = false;
        _queue = parsed;
        _resetRunStats();
      });

      if (!mounted) return;
      final extras = <String>[];
      if (duplicatesSkipped > 0) extras.add('$duplicatesSkipped duplicados ignorados');
      if (invalidSkipped > 0) extras.add('$invalidSkipped inválidos');
      final suffix = extras.isNotEmpty ? ' (${extras.join(', ')})' : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${parsed.length} contatos carregados do CSV$suffix!'),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao ler arquivo CSV: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _exportSampleCsv() async {
    try {
      const sample = '\uFEFFNome;Telefone\nJoão Silva;63999990001\nMaria Souza;+5563999990002\n';
      Directory? dir;
      try {
        final dl = Directory('/storage/emulated/0/Download');
        if (await dl.exists()) dir = dl;
      } catch (_) {}
      dir ??= await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/modelo_disparo_chatwoot.csv');
      await file.writeAsString(sample, encoding: utf8);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Modelo CSV salvo em:\n${file.path}'),
          backgroundColor: const Color(0xFF255784),
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao gerar modelo: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _pickAttachment() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.any);
      if (result != null && result.files.single.path != null) {
        setState(() {
          _attachmentFile = File(result.files.single.path!);
          _attachmentName = result.files.single.name;
        });
      }
    } catch (_) {}
  }

  Future<void> _showAddManualContactDialog() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: Colors.white.withOpacity(0.18)),
        ),
        title: const Text('Adicionar Contato à Fila', style: TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
              decoration: const InputDecoration(hintText: 'Nome do contato'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
              decoration: const InputDecoration(hintText: 'Telefone com DDD (ex: 63999990000)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF255784), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Adicionar'),
          ),
        ],
      ),
    );

    if (ok == true) {
      final rawPhone = phoneCtrl.text.trim();
      final digits = rawPhone.replaceAll(RegExp(r'\D'), '');
      if (digits.length < 8) return;
      final normalized = _normalizePhone(rawPhone);
      setState(() {
        _queue.add(_BulkQueueItem(
          name: nameCtrl.text.trim().isNotEmpty ? nameCtrl.text.trim() : 'Cliente',
          phone: normalized,
        ));
        _selectedSourceLabel ??= 'Lista Manual';
      });
    }
  }

  void _insertVariable(String token) {
    final text = _templateController.text;
    final sel = _templateController.selection;
    final insertAt = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final updated = text.substring(0, insertAt) + token + text.substring(insertAt);
    _templateController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: insertAt + token.length),
    );
  }

  String _renderTemplate(_BulkQueueItem item) {
    final greeting = _getDynamicGreeting();
    final firstName = item.name.trim().split(RegExp(r'\s+')).first;
    return _templateController.text
        .replaceAll('{saudacao}', greeting)
        .replaceAll('{nome}', firstName.isNotEmpty ? firstName : item.name)
        .replaceAll('{nome_completo}', item.name)
        .replaceAll('{telefone}', item.phone)
        .replaceAll('{lembrete}', item.reminderTitle ?? '')
        .replaceAll('{descricao}', item.reminderDescription ?? '')
        .trim();
  }

  void _addLog(String message, {String type = 'info'}) {
    final nowStr = DateFormat('HH:mm:ss').format(DateTime.now());
    if (!mounted) return;
    setState(() {
      _logs.insert(0, _BulkLogEntry(time: nowStr, message: message, type: type));
      if (_logs.length > 100) _logs.removeLast();
    });
  }

  Future<void> _startSending({bool onlyFailed = false}) async {
    if (_isSending) return;
    if (_queue.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Importe um arquivo CSV ou adicione contatos primeiro.'), backgroundColor: AppColors.danger),
      );
      return;
    }
    if (_selectedInboxId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selecione uma Caixa de Entrada para o disparo.'), backgroundColor: AppColors.danger),
      );
      return;
    }
    if (_templateController.text.trim().isEmpty && _attachmentFile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Digite uma mensagem ou anexe um arquivo.'), backgroundColor: AppColors.danger),
      );
      return;
    }

    final accountId = await StorageService.getAccountId();
    if (accountId == null || accountId <= 0) return;

    // Reseta status dos itens que serão enviados
    for (final item in _queue) {
      if (!onlyFailed || item.status == _QueueItemStatus.error) {
        item.status = _QueueItemStatus.pending;
        item.errorMessage = null;
      }
    }

    final indicesToRun = <int>[];
    for (int i = 0; i < _queue.length; i++) {
      if (_queue[i].status == _QueueItemStatus.pending) {
        indicesToRun.add(i);
      }
    }
    if (indicesToRun.isEmpty) return;

    setState(() {
      _isSending = true;
      _isPaused = false;
      _cancelRequested = false;
      _hasFinishedRun = false;
      _processedCount = 0;
      _successCount = 0;
      _errorCount = 0;
      _activeRunTotal = indicesToRun.length;
      _timerBadgeText = 'Iniciando...';
      _logs.clear();
    });

    final inboxName = _selectedInboxName;
    final rng = Random();
    final inboxId = _selectedInboxId!;
    final total = indicesToRun.length;

    Future<void> pushLive(String statusText) async {
      if (!_runInBackground) return;
      await NotificationService.startOrUpdateMassSenderNotification(
        processed: _processedCount,
        total: total,
        successCount: _successCount,
        errorCount: _errorCount,
        statusText: statusText,
        inboxName: inboxName,
        isPaused: _isPaused,
      );
    }

    _addLog('Iniciando fila com $total contatos...', type: 'info');
    await pushLive('Preparando disparo de $total mensagens...');

    for (int step = 0; step < total; step++) {
      if (!mounted || _cancelRequested) break;

      // Suporte a Pausa / Retomar
      while (_isPaused && !_cancelRequested && mounted) {
        if (_timerBadgeText != 'Pausado ⏸️') {
          setState(() => _timerBadgeText = 'Pausado ⏸️');
          await pushLive('Disparo pausado — toque em Retomar');
        }
        await Future.delayed(const Duration(milliseconds: 400));
      }
      if (!mounted || _cancelRequested) break;

      final qIdx = indicesToRun[step];
      final item = _queue[qIdx];

      setState(() {
        item.status = _QueueItemStatus.processing;
        _timerBadgeText = 'Enviando ${step + 1}/$total';
      });
      _addLog('[${step + 1}/$total] Enviando para ${item.name} (${item.phone})...', type: 'info');
      await pushLive('Enviando para ${item.name}...');

      final msg = _renderTemplate(item);
      final res = await ChatwootService.sendMassMessageToContact(
        accountId: accountId,
        inboxId: inboxId,
        contactId: item.contactId,
        name: item.name,
        phone: item.phone,
        message: msg,
        attachment: _attachmentFile,
        defaultCountryCode: _defaultCountryCode,
      );

      if (!mounted) return;
      final ok = res['success'] == true;
      setState(() {
        _processedCount = step + 1;
        if (ok) {
          item.status = _QueueItemStatus.sent;
          _successCount++;
        } else {
          item.status = _QueueItemStatus.error;
          item.errorMessage = res['error']?.toString() ?? 'Falha no envio';
          _errorCount++;
        }
      });

      if (ok) {
        _addLog('✓ Enviado com sucesso para ${item.name}', type: 'success');
      } else {
        _addLog('✕ Falha para ${item.name}: ${item.errorMessage}', type: 'error');
      }

      // Delay anti-bloqueio entre mensagens (e pausa de lote a cada N mensagens)
      if (step < total - 1 && !_cancelRequested) {
        final nextName = _queue[indicesToRun[step + 1]].name;
        final isBatchBreak = _batchSize > 0 && ((step + 1) % _batchSize == 0);
        int waitSec;
        String waitLabel;

        if (isBatchBreak) {
          waitSec = _batchPauseSeconds;
          waitLabel = 'Pausa de lote';
          _addLog('🛡️ Pausa de segurança de ${waitSec}s após $_batchSize envios...', type: 'warning');
        } else {
          final minS = _minDelay.round();
          final maxS = _maxDelay.round().clamp(minS, 180);
          waitSec = minS + (maxS > minS ? rng.nextInt(maxS - minS + 1) : 0);
          waitLabel = 'Próximo em';
        }

        for (int s = waitSec; s > 0; s--) {
          if (!mounted || _cancelRequested) break;
          while (_isPaused && !_cancelRequested && mounted) {
            if (_timerBadgeText != 'Pausado ⏸️') {
              setState(() => _timerBadgeText = 'Pausado ⏸️');
              await pushLive('Disparo pausado — toque em Retomar');
            }
            await Future.delayed(const Duration(milliseconds: 400));
          }
          if (!mounted || _cancelRequested) break;
          setState(() => _timerBadgeText = '$waitLabel ${s}s');
          await pushLive(isBatchBreak
              ? 'Pausa de segurança: ${s}s • Próximo: $nextName'
              : 'Próximo: $nextName em ${s}s');
          await Future.delayed(const Duration(seconds: 1));
        }
      }
    }

    if (!mounted) return;
    final wasCancelled = _cancelRequested;
    setState(() {
      _isSending = false;
      _isPaused = false;
      _cancelRequested = false;
      _hasFinishedRun = true;
      _timerBadgeText = wasCancelled ? 'Cancelado' : 'Concluído ✓';
    });

    if (_runInBackground) {
      await NotificationService.finishMassSenderNotification(
        successCount: _successCount,
        errorCount: _errorCount,
        total: total,
        cancelled: wasCancelled,
        inboxName: inboxName,
      );
    }

    final summary = wasCancelled
        ? 'Disparo cancelado ($_successCount enviados, $_errorCount falhas).'
        : 'Disparo finalizado! $_successCount enviados, $_errorCount falhas.';
    _addLog(summary, type: wasCancelled ? 'warning' : 'success');

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(summary),
        backgroundColor: wasCancelled ? AppColors.warning : const Color(0xFF10B981),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final total = _queue.length;
    final progress = total > 0 ? (_processedCount / total).clamp(0.0, 1.0) : 0.0;
    final previewItem = _queue.isNotEmpty
        ? _queue.first
        : _BulkQueueItem(name: 'João Silva', phone: '+5563999990001');
    final previewMessage = _templateController.text.trim().isNotEmpty
        ? _renderTemplate(previewItem)
        : 'Digite a mensagem acima para visualizar a prévia...';

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          SingleChildScrollView(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(16, topPadding + 68, 16, 125),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Aviso quando envio está em andamento
                if (_isSending)
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: (_runInBackground ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B)).withOpacity(0.14),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: (_runInBackground ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B)).withOpacity(0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _runInBackground ? Icons.notifications_active_rounded : Icons.warning_amber_rounded,
                          color: _runInBackground ? const Color(0xFF38BDF8) : const Color(0xFFFBBF24),
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _runInBackground
                                ? 'Disparo ativo em segundo plano! Você pode minimizar o app e acompanhar a barra de progresso viva pela notificação.'
                                : 'Disparo em andamento! Mantenha o app aberto até concluir os envios.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: _runInBackground ? const Color(0xFFBAE6FD) : const Color(0xFFFDE68A),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // 1. Caixa de Entrada para Envio
                const Text(
                  'Canal / Caixa de Entrada',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131D31).withOpacity(0.68),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white.withOpacity(0.14)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.inbox_outlined, color: Color(0xFF38BDF8), size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _isLoadingInboxes
                            ? const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Text('Carregando caixas...', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5)),
                              )
                            : DropdownButtonHideUnderline(
                                child: DropdownButton<int>(
                                  value: _selectedInboxId,
                                  isExpanded: true,
                                  dropdownColor: const Color(0xFF131D31),
                                  style: const TextStyle(color: Colors.white, fontSize: 13),
                                  hint: const Text('Selecione uma caixa de entrada', style: TextStyle(color: Color(0xFF94A3B8))),
                                  items: _inboxes.map((inbox) {
                                    final id = inbox['id'] is int ? inbox['id'] as int : int.tryParse(inbox['id']?.toString() ?? '0') ?? 0;
                                    final name = (inbox['name'] ?? 'Caixa #$id').toString();
                                    return DropdownMenuItem<int>(
                                      value: id,
                                      child: Text(name, overflow: TextOverflow.ellipsis),
                                    );
                                  }).toList(),
                                  onChanged: _isSending ? null : (val) => setState(() => _selectedInboxId = val),
                                ),
                              ),
                      ),
                      if (!_isSending)
                        IconButton(
                          icon: const Icon(Icons.refresh_rounded, color: Color(0xFF94A3B8), size: 18),
                          tooltip: 'Recarregar caixas',
                          onPressed: _loadInboxes,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 2. Importação de CSV / Origem dos Contatos
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Arquivo CSV de Contatos',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                    ),
                    if (!_isSending)
                      Row(
                        children: [
                          GestureDetector(
                            onTap: _exportSampleCsv,
                            child: const Text(
                              'Baixar modelo',
                              style: TextStyle(fontSize: 11.5, color: Color(0xFF38BDF8), fontWeight: FontWeight.w600),
                            ),
                          ),
                          const Text('  •  ', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                          GestureDetector(
                            onTap: _showAddManualContactDialog,
                            child: const Text(
                              '+ Manual',
                              style: TextStyle(fontSize: 11.5, color: Color(0xFF34D399), fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                InkWell(
                  onTap: _isSending ? null : _pickCsvFile,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
                    decoration: BoxDecoration(
                      gradient: _queue.isNotEmpty
                          ? LinearGradient(
                              colors: [
                                const Color(0xFF255784).withOpacity(0.38),
                                const Color(0xFF131D31).withOpacity(0.75),
                              ],
                            )
                          : null,
                      color: _queue.isNotEmpty ? null : const Color(0xFF131D31).withOpacity(0.65),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: _queue.isNotEmpty
                            ? const Color(0xFF38BDF8).withOpacity(0.55)
                            : Colors.white.withOpacity(0.14),
                      ),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          _fromReminders
                              ? Icons.bookmark_added_rounded
                              : (_queue.isNotEmpty ? Icons.table_chart_rounded : Icons.upload_file_rounded),
                          size: 32,
                          color: const Color(0xFF38BDF8),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _selectedSourceLabel ?? 'Toque para selecionar o arquivo .CSV',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _queue.isNotEmpty
                              ? '${_queue.length} ${_queue.length == 1 ? 'contato pronto' : 'contatos prontos'} na fila'
                              : 'Colunas: Nome e Telefone (separados por vírgula ou ponto-e-vírgula)',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                        ),
                        if (_queue.isNotEmpty && !_isSending) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _pickCsvFile,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: BorderSide(color: Colors.white.withOpacity(0.24)),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  minimumSize: const Size(0, 30),
                                ),
                                icon: const Icon(Icons.upload_file_rounded, size: 14),
                                label: const Text('Trocar CSV', style: TextStyle(fontSize: 11)),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => setState(() {
                                  _queue = [];
                                  _selectedSourceLabel = null;
                                  _fromReminders = false;
                                  _resetRunStats();
                                }),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFF87171),
                                  side: BorderSide(color: const Color(0xFFF87171).withOpacity(0.45)),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  minimumSize: const Size(0, 30),
                                ),
                                icon: const Icon(Icons.clear_rounded, size: 14),
                                label: const Text('Limpar fila', style: TextStyle(fontSize: 11)),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // 3. Texto da Mensagem + Variáveis + Anexo Opcional
                const Text(
                  'Texto da Mensagem',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _templateController,
                  maxLines: 4,
                  enabled: !_isSending,
                  style: const TextStyle(fontSize: 13, color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Ex: {saudacao}, {nome}! Temos uma novidade...',
                    hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                    filled: true,
                    fillColor: const Color(0xFF131D31).withOpacity(0.68),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.white.withOpacity(0.14)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.white.withOpacity(0.14)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _buildVarChip('{saudacao}', 'Bom dia / Boa tarde / Boa noite dinâmico'),
                    _buildVarChip('{nome}', 'Primeiro nome'),
                    _buildVarChip('{nome_completo}', 'Nome completo'),
                    _buildVarChip('{telefone}', 'Número de telefone'),
                    if (_fromReminders) ...[
                      _buildVarChip('{lembrete}', 'Título do lembrete'),
                      _buildVarChip('{descricao}', 'Descrição do lembrete'),
                    ],
                  ],
                ),
                const SizedBox(height: 10),

                // Anexo opcional
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _isSending ? null : _pickAttachment,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: Colors.white.withOpacity(0.22)),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.attach_file_rounded, size: 16, color: Color(0xFF38BDF8)),
                      label: Text(
                        _attachmentName != null ? 'Trocar anexo' : 'Anexar arquivo (opcional)',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (_attachmentName != null) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF255784).withOpacity(0.35),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.insert_drive_file_outlined, size: 14, color: Color(0xFF38BDF8)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _attachmentName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11, color: Colors.white),
                                ),
                              ),
                              if (!_isSending)
                                GestureDetector(
                                  onTap: () => setState(() {
                                    _attachmentFile = null;
                                    _attachmentName = null;
                                  }),
                                  child: const Icon(Icons.close_rounded, size: 15, color: Colors.white70),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),

                // 4. Pré-visualização ao vivo do primeiro envio
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A).withOpacity(0.75),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.28)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.visibility_outlined, size: 14, color: Color(0xFF38BDF8)),
                          const SizedBox(width: 6),
                          Text(
                            'Pré-visualização (${previewItem.name})',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF38BDF8)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        previewMessage,
                        style: const TextStyle(fontSize: 12.5, color: Color(0xFFE2E8F0), height: 1.35),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 5. Proteção Anti-Bloqueio (Meta / WhatsApp)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF255784).withOpacity(0.18),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.30)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.shield_outlined, size: 16, color: Color(0xFF38BDF8)),
                          SizedBox(width: 6),
                          Text(
                            'Proteção Anti-Bloqueio (WhatsApp / Meta)',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Delay entre mensagens:', style: TextStyle(fontSize: 11.5, color: Color(0xFFCBD5E1))),
                          Text(
                            '${_minDelay.toInt()}s a ${_maxDelay.toInt()}s',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF38BDF8)),
                          ),
                        ],
                      ),
                      RangeSlider(
                        values: RangeValues(_minDelay, _maxDelay),
                        min: 5,
                        max: 90,
                        divisions: 17,
                        activeColor: const Color(0xFF3A75A4),
                        inactiveColor: Colors.white.withOpacity(0.15),
                        onChanged: _isSending
                            ? null
                            : (values) => setState(() {
                                  _minDelay = values.start;
                                  _maxDelay = values.end;
                                }),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Pausa a cada $_batchSize envios:', style: const TextStyle(fontSize: 11.5, color: Color(0xFFCBD5E1))),
                          Row(
                            children: [
                              _buildStepperBtn(Icons.remove, _isSending || _batchPauseSeconds <= 10
                                  ? null
                                  : () => setState(() => _batchPauseSeconds = (_batchPauseSeconds - 10).clamp(10, 300))),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                child: Text(
                                  '${_batchPauseSeconds}s',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF38BDF8)),
                                ),
                              ),
                              _buildStepperBtn(Icons.add, _isSending || _batchPauseSeconds >= 300
                                  ? null
                                  : () => setState(() => _batchPauseSeconds = (_batchPauseSeconds + 10).clamp(10, 300))),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // 5.1 Opção: Executar em Segundo Plano com Notificação Viva
                Container(
                  decoration: BoxDecoration(
                    color: _runInBackground
                        ? const Color(0xFF255784).withOpacity(0.28)
                        : const Color(0xFF131D31).withOpacity(0.65),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: _runInBackground
                          ? const Color(0xFF38BDF8).withOpacity(0.50)
                          : Colors.white.withOpacity(0.14),
                    ),
                  ),
                  child: SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    secondary: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF255784).withOpacity(0.45),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.bolt_rounded, color: Color(0xFF38BDF8), size: 19),
                    ),
                    title: const Text(
                      'Rodar em Segundo Plano',
                      style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text(
                      'Exibe notificação viva com barra de progresso e controles mesmo com o app minimizado',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                    ),
                    value: _runInBackground,
                    activeColor: const Color(0xFF3A75A4),
                    activeTrackColor: const Color(0xFF255784),
                    onChanged: _isSending ? null : (val) => setState(() => _runInBackground = val),
                  ),
                ),
                const SizedBox(height: 16),

                // 6. Painel de Progresso e Logs em Tempo Real
                if (_isSending || _hasFinishedRun || _logs.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF131D31).withOpacity(0.80),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.35)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Progresso: $_processedCount / $total',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFF255784).withOpacity(0.55),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                _timerBadgeText,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF7DD3FC)),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 8,
                            backgroundColor: Colors.white.withOpacity(0.12),
                            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Text('✓ Enviados: $_successCount', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF34D399))),
                            const SizedBox(width: 14),
                            Text('✕ Falhas: $_errorCount', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFFF87171))),
                          ],
                        ),
                        if (_logs.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Container(
                            height: 110,
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.30),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: ListView.builder(
                              itemCount: _logs.length,
                              itemBuilder: (_, i) {
                                final entry = _logs[i];
                                Color c = const Color(0xFFCBD5E1);
                                if (entry.type == 'success') c = const Color(0xFF34D399);
                                if (entry.type == 'error') c = const Color(0xFFF87171);
                                if (entry.type == 'warning') c = const Color(0xFFFBBF24);
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 3),
                                  child: Text(
                                    '[${entry.time}] ${entry.message}',
                                    style: TextStyle(fontSize: 10.5, color: c, fontFamily: 'monospace'),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // 7. Botões de Controle (Iniciar / Pausar / Retomar / Cancelar / Reenviar Falhas)
                if (!_isSending) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.rocket_launch_rounded, size: 19),
                      label: Text(
                        'Iniciar Envio em Massa ($total ${total == 1 ? 'contato' : 'contatos'})',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF255784),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: _queue.isEmpty ? null : () => _startSending(onlyFailed: false),
                    ),
                  ),
                  if (_hasFinishedRun && _errorCount > 0) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      height: 42,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.replay_rounded, size: 17),
                        label: Text('Reenviar apenas falhas ($_errorCount)', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFFBBF24),
                          side: const BorderSide(color: Color(0xFFFBBF24)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: () => _startSending(onlyFailed: true),
                      ),
                    ),
                  ],
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 46,
                          child: ElevatedButton.icon(
                            icon: Icon(_isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 19),
                            label: Text(_isPaused ? 'Retomar' : 'Pausar', style: const TextStyle(fontWeight: FontWeight.w700)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _isPaused ? const Color(0xFF10B981) : const Color(0xFF255784),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            onPressed: () {
                              setState(() => _isPaused = !_isPaused);
                              _addLog(_isPaused ? '⏸️ Fila pausada pelo usuário.' : '▶️ Fila retomada.', type: 'warning');
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SizedBox(
                          height: 46,
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.stop_rounded, size: 19),
                            label: const Text('Cancelar', style: TextStyle(fontWeight: FontWeight.w700)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.danger,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            onPressed: () {
                              setState(() {
                                _cancelRequested = true;
                                _isPaused = false;
                                _timerBadgeText = 'Cancelando...';
                              });
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ],

                // 8. Tabela / Fila de Contatos com Status Individual
                if (_queue.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Fila de Contatos (${_queue.length})',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFFCBD5E1)),
                      ),
                      Text(
                        '$_successCount ✓  •  $_errorCount ✕',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF131D31).withOpacity(0.60),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withOpacity(0.10)),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _queue.length,
                      separatorBuilder: (_, __) => Divider(height: 1, color: Colors.white.withOpacity(0.08)),
                      itemBuilder: (_, idx) {
                        final item = _queue[idx];
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                          leading: CircleAvatar(
                            radius: 13,
                            backgroundColor: const Color(0xFF255784).withOpacity(0.55),
                            child: Text(
                              '${idx + 1}',
                              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white),
                            ),
                          ),
                          title: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            item.errorMessage != null
                                ? '${item.phone} • ${item.errorMessage}'
                                : item.phone,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: item.status == _QueueItemStatus.error ? const Color(0xFFF87171) : const Color(0xFF94A3B8),
                              fontSize: 11,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildStatusBadge(item.status),
                              if (!_isSending)
                                IconButton(
                                  icon: const Icon(Icons.close_rounded, size: 15, color: Color(0xFF94A3B8)),
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.only(left: 6),
                                  onPressed: () => setState(() => _queue.removeAt(idx)),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Cabeçalho Glassmorphic Translúcido Flutuante
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  padding: EdgeInsets.only(top: topPadding + 8, bottom: 12),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white.withOpacity(0.14),
                        Colors.white.withOpacity(0.04),
                      ],
                    ),
                    border: Border(
                      bottom: BorderSide(color: Colors.white.withOpacity(0.18), width: 0.8),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.18),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Text(
                      'Disparos',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(_QueueItemStatus status) {
    switch (status) {
      case _QueueItemStatus.sent:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xFF10B981).withOpacity(0.18),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Text('Enviado ✓', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF34D399))),
        );
      case _QueueItemStatus.error:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xFFEF4444).withOpacity(0.18),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Text('Erro ✕', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFFF87171))),
        );
      case _QueueItemStatus.processing:
        return const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
        );
      case _QueueItemStatus.pending:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.08),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Text('Pendente', style: TextStyle(fontSize: 10, color: Color(0xFF94A3B8))),
        );
    }
  }

  Widget _buildStepperBtn(IconData icon, VoidCallback? onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: onTap != null ? Colors.white.withOpacity(0.12) : Colors.white.withOpacity(0.04),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white.withOpacity(0.18)),
        ),
        child: Icon(icon, size: 16, color: onTap != null ? Colors.white : Colors.white30),
      ),
    );
  }

  Widget _buildVarChip(String token, String tooltip) {
    return GestureDetector(
      onTap: _isSending ? null : () => _insertVariable(token),
      child: Tooltip(
        message: tooltip,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFF255784).withOpacity(0.45),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.45)),
          ),
          child: Text(
            token,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF7DD3FC)),
          ),
        ),
      ),
    );
  }
}

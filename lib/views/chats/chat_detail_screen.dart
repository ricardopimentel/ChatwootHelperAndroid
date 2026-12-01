import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_colors.dart';
import '../../core/storage/storage_service.dart';
import '../../core/storage/messages_cache_service.dart';
import '../../core/storage/conversations_cache_service.dart';
import '../../core/utils/media_compress_service.dart';
import '../../models/contact.dart';
import '../../models/conversation.dart';
import '../../models/message.dart';
import '../../services/chatwoot_service.dart';
import '../../services/gemini_service.dart';
import '../../services/reminder_service.dart';
import '../../models/reminder.dart';
import '../../widgets/audio_player_widget.dart';
import '../../widgets/media_viewer_dialog.dart';
import '../../widgets/reminder_editor_sheet.dart';
import '../../widgets/video_player_widget.dart';
import 'image_editor_screen.dart';
import '../../core/services/share_intent_service.dart';
import '../../core/services/audio_feedback_service.dart';
import '../../core/services/notification_service.dart';

/// Controlador que formata e estiliza visualmente menções @Nome e formatação WhatsApp (*negrito*, _itálico_, ~tachado~, `código`) em tempo real na barra de digitação
class FormattedMentionTextEditingController extends TextEditingController {
  final bool Function() isPrivateMode;
  final List<Map<String, dynamic>> Function() getMentionedAgents;
  final List<Map<String, dynamic>> Function() getInboxAgents;

  // Regex combinada para formatação estilo WhatsApp (preservando 100% dos caracteres para não deslocar o cursor)
  static final RegExp _waFormatRegex = RegExp(
    r'(```[\s\S]+?```)|(`[^`\n]+`)|(\*(?!\s)[^*\n]+?(?<!\s)\*)|(_(?!\s)[^_\n]+?(?<!\s)_)|(~(?!\s)[^~\n]+?(?<!\s)~)',
  );

  FormattedMentionTextEditingController({
    required this.isPrivateMode,
    required this.getMentionedAgents,
    required this.getInboxAgents,
  });

  @override
  set value(TextEditingValue newValue) {
    // Se por acaso colar ou receber Markdown bruto [@Nome](mention://user/id/Nome), limpa e registra
    final mentionRegex = RegExp(r'\[@?([^\]]+)\]\(mention://user/(\d+)/[^\)]+\)');
    if (mentionRegex.hasMatch(newValue.text)) {
      final agents = getMentionedAgents();
      for (final m in mentionRegex.allMatches(newValue.text)) {
        final name = m.group(1);
        final id = int.tryParse(m.group(2) ?? '');
        if (name != null && id != null && !agents.any((a) => a['id'] == id)) {
          agents.add({'id': id, 'name': name});
        }
      }
      final cleanText = newValue.text.replaceAllMapped(mentionRegex, (m) => '@${m.group(1)}');
      super.value = newValue.copyWith(
        text: cleanText,
        selection: TextSelection.collapsed(offset: cleanText.length),
      );
      return;
    }
    super.value = newValue;
  }

  List<InlineSpan> _buildWhatsAppFormattedSpans(String input, TextStyle baseStyle, {int depth = 0}) {
    if (input.isEmpty) return const [];
    if (depth > 3) return [TextSpan(text: input, style: baseStyle)];

    final matches = _waFormatRegex.allMatches(input);
    if (matches.isEmpty) {
      return [TextSpan(text: input, style: baseStyle)];
    }

    final markerColor = (baseStyle.color ?? Colors.white).withOpacity(0.40);
    final markerStyle = baseStyle.copyWith(
      color: markerColor,
      fontWeight: FontWeight.w400,
      fontStyle: FontStyle.normal,
      decoration: TextDecoration.none,
    );

    final spans = <InlineSpan>[];
    int lastEnd = 0;

    for (final match in matches) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: input.substring(lastEnd, match.start), style: baseStyle));
      }

      final full = match.group(0)!;
      if (match.group(1) != null && full.length >= 6) {
        // ```bloco de código```
        final inner = full.substring(3, full.length - 3);
        final codeStyle = baseStyle.copyWith(
          fontFamily: 'monospace',
          backgroundColor: Colors.white.withOpacity(0.10),
        );
        spans.add(TextSpan(text: '```', style: markerStyle));
        spans.add(TextSpan(text: inner, style: codeStyle));
        spans.add(TextSpan(text: '```', style: markerStyle));
      } else if (match.group(2) != null && full.length >= 2) {
        // `código inline`
        final inner = full.substring(1, full.length - 1);
        final codeStyle = baseStyle.copyWith(
          fontFamily: 'monospace',
          backgroundColor: Colors.white.withOpacity(0.10),
        );
        spans.add(TextSpan(text: '`', style: markerStyle));
        spans.add(TextSpan(text: inner, style: codeStyle));
        spans.add(TextSpan(text: '`', style: markerStyle));
      } else if (match.group(3) != null && full.length >= 2) {
        // *negrito*
        final inner = full.substring(1, full.length - 1);
        final boldStyle = baseStyle.copyWith(fontWeight: FontWeight.w700);
        spans.add(TextSpan(text: '*', style: markerStyle));
        spans.addAll(_buildWhatsAppFormattedSpans(inner, boldStyle, depth: depth + 1));
        spans.add(TextSpan(text: '*', style: markerStyle));
      } else if (match.group(4) != null && full.length >= 2) {
        // _itálico_
        final inner = full.substring(1, full.length - 1);
        final italicStyle = baseStyle.copyWith(fontStyle: FontStyle.italic);
        spans.add(TextSpan(text: '_', style: markerStyle));
        spans.addAll(_buildWhatsAppFormattedSpans(inner, italicStyle, depth: depth + 1));
        spans.add(TextSpan(text: '_', style: markerStyle));
      } else if (match.group(5) != null && full.length >= 2) {
        // ~tachado~
        final inner = full.substring(1, full.length - 1);
        final strikeStyle = baseStyle.copyWith(
          decoration: TextDecoration.lineThrough,
          decorationColor: baseStyle.color ?? Colors.white,
        );
        spans.add(TextSpan(text: '~', style: markerStyle));
        spans.addAll(_buildWhatsAppFormattedSpans(inner, strikeStyle, depth: depth + 1));
        spans.add(TextSpan(text: '~', style: markerStyle));
      } else {
        spans.add(TextSpan(text: full, style: baseStyle));
      }

      lastEnd = match.end;
    }

    if (lastEnd < input.length) {
      spans.add(TextSpan(text: input.substring(lastEnd), style: baseStyle));
    }

    return spans;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final textVal = text;
    final baseStyle = style ?? const TextStyle();
    if (textVal.isEmpty) {
      return TextSpan(text: '', style: baseStyle);
    }

    final allAgents = [...getMentionedAgents(), ...getInboxAgents()];
    final isPrivate = isPrivateMode();

    final Set<String> uniqueNames = {};
    for (final a in allAgents) {
      final n = a['name']?.toString().trim();
      if (n != null && n.isNotEmpty) uniqueNames.add(n);
    }
    final List<String> agentNames = uniqueNames.toList();
    agentNames.sort((a, b) => b.length.compareTo(a.length));

    String pattern;
    if (agentNames.isNotEmpty) {
      final escapedNames = agentNames.map((n) => RegExp.escape(n)).join('|');
      pattern = '(@(?:$escapedNames))';
    } else {
      pattern = '(@[a-zA-Z0-9_\\u00C0-\\u00FF]+)';
    }

    final regex = RegExp(pattern);
    final matches = regex.allMatches(textVal);

    if (matches.isEmpty) {
      return TextSpan(
        children: _buildWhatsAppFormattedSpans(textVal, baseStyle),
        style: baseStyle,
      );
    }

    final spans = <InlineSpan>[];
    int lastEnd = 0;

    final mentionColor = isPrivate ? const Color(0xFFE9D5FF) : const Color(0xFF38BDF8);
    final mentionBg = isPrivate
        ? const Color(0xFF6B21A8).withOpacity(0.40)
        : const Color(0xFF0284C7).withOpacity(0.35);

    for (final match in matches) {
      if (match.start > lastEnd) {
        spans.addAll(_buildWhatsAppFormattedSpans(textVal.substring(lastEnd, match.start), baseStyle));
      }

      spans.add(
        TextSpan(
          text: match.group(0),
          style: baseStyle.copyWith(
            color: mentionColor,
            fontWeight: FontWeight.bold,
            backgroundColor: mentionBg,
          ),
        ),
      );

      lastEnd = match.end;
    }

    if (lastEnd < textVal.length) {
      spans.addAll(_buildWhatsAppFormattedSpans(textVal.substring(lastEnd), baseStyle));
    }

    return TextSpan(children: spans, style: baseStyle);
  }
}

class ChatDetailScreen extends StatefulWidget {
  final Conversation conversation;
  final List<SharedMediaItem>? initialSharedMedia;
  final int? targetMessageId;

  const ChatDetailScreen({
    super.key,
    required this.conversation,
    this.initialSharedMedia,
    this.targetMessageId,
  });

  @override
  State<ChatDetailScreen> createState() => _ChatDetailScreenState();
}

class _ChatDetailScreenState extends State<ChatDetailScreen> {
  late final FormattedMentionTextEditingController _messageController;
  final _scrollController = ScrollController();
  final _messageFocusNode = FocusNode();
  final List<Map<String, dynamic>> _activeMentionedAgents = [];

  List<Message> _messages = [];
  late String _currentContactName;
  bool _isLoading = true;
  bool _isLoadingOlder = false;
  bool _hasMoreOlder = true;
  bool _isSending = false;
  bool _isPrivateMode = false;
  bool _showActionToolbar = false;
  bool _showEmojiPicker = false;
  int _activeEmojiCategory = 0;
  late String _currentStatus;
  String? _currentAssigneeName;
  int? _currentAssigneeId;
  int? _currentUserId;
  String? _currentUserAvatar;
  String? _playingAudioUrl;

  // Interações estilo WhatsApp / Telegram
  final Set<int> _selectedMessageIds = {};
  Message? get _selectedMessage {
    if (_selectedMessageIds.isEmpty) return null;
    for (final m in _messages) {
      if (m.id == _selectedMessageIds.first) return m;
    }
    return null;
  }
  set _selectedMessage(Message? msg) {
    _selectedMessageIds.clear();
    if (msg != null) _selectedMessageIds.add(msg.id);
  }
  List<Message> get _selectedMessagesList =>
      _messages.where((m) => _selectedMessageIds.contains(m.id)).toList();

  void _toggleMessageSelection(Message msg) {
    HapticFeedback.lightImpact();
    setState(() {
      if (_selectedMessageIds.contains(msg.id)) {
        _selectedMessageIds.remove(msg.id);
      } else {
        _selectedMessageIds.add(msg.id);
      }
    });
  }

  Message? _replyingToMessage;
  Message? _editingMessage;
  int? _highlightedMessageId;

  // Gravação de Áudio OGG/Opus compatível com WhatsApp
  final AudioRecorder _audioRecorder = AudioRecorder();
  bool _isRecordingAudio = false;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;
  String? _recordedAudioPath;

  final List<PlatformFile> _pendingAttachments = [];
  Timer? _pollingTimer;

  // Autocomplete de Menção de Agentes (@) em mensagens privadas / chat
  List<Map<String, dynamic>> _inboxAgents = [];
  bool _showMentionPicker = false;
  String _mentionQuery = '';
  int _mentionMatchStart = 0;
  int _mentionMatchEnd = 0;

  @override
  void initState() {
    super.initState();
    NotificationService.setActiveConversation(widget.conversation.id);
    _currentContactName = widget.conversation.contact.name;
    if (widget.targetMessageId != null) {
      _highlightedMessageId = widget.targetMessageId;
    }
    _messageController = FormattedMentionTextEditingController(
      isPrivateMode: () => _isPrivateMode,
      getMentionedAgents: () => _activeMentionedAgents,
      getInboxAgents: () => _inboxAgents,
    );
    _currentStatus = widget.conversation.status;
    _currentAssigneeName = widget.conversation.assigneeName;
    _currentAssigneeId = widget.conversation.assigneeId;

    if (widget.initialSharedMedia != null && widget.initialSharedMedia!.isNotEmpty) {
      for (final item in widget.initialSharedMedia!) {
        if (item.path != null && File(item.path!).existsSync()) {
          final f = File(item.path!);
          _pendingAttachments.add(
            PlatformFile(
              path: item.path,
              name: item.name ?? item.path!.split(Platform.pathSeparator).last,
              size: f.lengthSync(),
            ),
          );
        }
        if (item.text != null && item.text!.trim().isNotEmpty) {
          _messageController.text = item.text!.trim();
        }
      }
    }

    _loadCurrentUser();
    _loadMessages();
    _startPolling();
    _markAsRead();
    _loadInboxAgents();
    _messageController.addListener(_checkMentionTrigger);
  }

  Future<void> _loadInboxAgents() async {
    try {
      final agents = await ChatwootService.getInboxAgents(
        accountId: widget.conversation.accountId,
        inboxId: widget.conversation.inboxId,
      );
      if (mounted) setState(() => _inboxAgents = agents);
    } catch (_) {}
  }

  void _checkMentionTrigger() {
    final text = _messageController.text;
    final selection = _messageController.selection;
    if (!selection.isValid || selection.baseOffset < 0 || selection.baseOffset > text.length) {
      if (_showMentionPicker) setState(() => _showMentionPicker = false);
      return;
    }

    // Sincroniza os agentes marcados: se o usuário apagou o @Nome, remove da lista ativa
    _activeMentionedAgents.removeWhere((agent) => !text.contains('@${agent['name']}'));

    final textBeforeCursor = text.substring(0, selection.baseOffset);
    final match = RegExp(r'@([a-zA-Z0-9_\u00C0-\u00FF]*)$').firstMatch(textBeforeCursor);

    if (match != null) {
      final query = match.group(1)!.toLowerCase();
      final hasMatches = _inboxAgents.any((a) {
        final name = (a['name']?.toString() ?? '').toLowerCase();
        final email = (a['email']?.toString() ?? '').toLowerCase();
        return name.contains(query) || email.contains(query);
      });

      if (hasMatches) {
        setState(() {
          _mentionQuery = query;
          _mentionMatchStart = match.start;
          _mentionMatchEnd = selection.baseOffset;
          _showMentionPicker = true;
        });
        return;
      }
    }

    if (_showMentionPicker) {
      setState(() => _showMentionPicker = false);
    }
  }

  void _insertAgentMention(Map<String, dynamic> agent) {
    final agentName = agent['name']?.toString() ?? 'Atendente';
    final cleanMention = '@$agentName ';

    final text = _messageController.text;
    final newText = text.replaceRange(_mentionMatchStart, _mentionMatchEnd, cleanMention);
    _messageController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: _mentionMatchStart + cleanMention.length),
    );

    if (!_activeMentionedAgents.any((a) => a['id'] == agent['id'])) {
      _activeMentionedAgents.add(agent);
    }

    setState(() => _showMentionPicker = false);
    _messageFocusNode.requestFocus();
  }

  void _markAsRead() {
    ChatwootService.markConversationAsRead(
      accountId: widget.conversation.accountId,
      conversationId: widget.conversation.id,
    );
  }

  @override
  void dispose() {
    NotificationService.setActiveConversation(null);
    _messageController.removeListener(_checkMentionTrigger);
    _pollingTimer?.cancel();
    _recordingTimer?.cancel();
    _audioRecorder.dispose();
    _messageController.dispose();
    _messageFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadCurrentUser() async {
    final uid = await StorageService.getUserId();
    final avatar = await StorageService.getUserAvatar();
    if (mounted) {
      setState(() {
        _currentUserId = uid;
        _currentUserAvatar = avatar;
      });
    }
  }

  bool _hasInitialScrolled = false;

  bool _isUserNearBottom() {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    return (pos.maxScrollExtent - pos.pixels) < 180.0;
  }

  Future<void> _loadMessages() async {
    // 1. Carrega imediatamente do cache offline para abertura instantânea (estilo WhatsApp)
    final cached = await MessagesCacheService.getCachedMessages(widget.conversation.id);
    if (cached.isNotEmpty && mounted) {
      setState(() {
        _messages = cached;
        _isLoading = false;
      });
      _scrollToBottom(force: true, animate: false);
      _hasInitialScrolled = true;
    } else {
      if (mounted) setState(() => _isLoading = true);
    }

    // 2. Busca mensagens do servidor Chatwoot
    try {
      final msgs = await ChatwootService.getMessages(
        accountId: widget.conversation.accountId,
        conversationId: widget.conversation.id,
      );

      if (mounted && msgs.isNotEmpty) {
        // Se já tínhamos mensagens carregadas (ex: histórico offline/anterior), faz merge seguro por ID
        final Map<int, Message> currentMap = {for (final m in _messages) m.id: m};
        for (final m in msgs) {
          currentMap[m.id] = m;
        }
        final merged = currentMap.values.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));

        final shouldScroll = !_hasInitialScrolled || _isUserNearBottom();
        setState(() {
          _messages = merged;
          _isLoading = false;
        });

        if (widget.targetMessageId != null) {
          _hasInitialScrolled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Future.delayed(const Duration(milliseconds: 350), () {
              if (mounted) _scrollToMessage(widget.targetMessageId!);
            });
          });
        } else if (shouldScroll) {
          _scrollToBottom(force: true, animate: false);
          _hasInitialScrolled = true;
        }

        // 3. Salva no cache local para persistência offline
        MessagesCacheService.saveMessages(widget.conversation.id, merged);
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _startPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(const Duration(seconds: 3), (_) => _pollMessages());
  }

  Future<void> _pollMessages() async {
    if (!mounted || _isSending) return;
    try {
      final freshMsgs = await ChatwootService.getMessages(
        accountId: widget.conversation.accountId,
        conversationId: widget.conversation.id,
      );
      if (!mounted || freshMsgs.isEmpty) return;

      // Mescla mensagens preservando o histórico mais antigo já carregado na memória
      final Map<int, Message> currentMap = {for (final m in _messages) m.id: m};
      bool hasChange = false;
      bool hasNewIncoming = false;
      for (final m in freshMsgs) {
        if (!currentMap.containsKey(m.id)) {
          hasChange = true;
          currentMap[m.id] = m;
          if (_messages.isNotEmpty && m.isIncoming) {
            hasNewIncoming = true;
          }
        } else {
          final existing = currentMap[m.id]!;
          if (existing.reactions.length != m.reactions.length ||
              existing.content != m.content ||
              existing.status != m.status) {
            hasChange = true;
            currentMap[m.id] = m;
          }
        }
      }

      if (hasChange) {
        final merged = currentMap.values.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        final wasNearBottom = _isUserNearBottom();

        setState(() {
          _messages = merged;
        });
        MessagesCacheService.saveMessages(widget.conversation.id, merged);

        // Som de mensagem recebida se o usuário estiver com o chat aberto
        if (hasNewIncoming) {
          AudioFeedbackService.playReceiveSound();
        }

        // Só desce a rolagem automaticamente se o usuário JÁ estiver no fim da conversa
        if (wasNearBottom) {
          _scrollToBottom(animate: true);
        }
      }
    } catch (_) {}
  }

  void _scrollToBottom({bool animate = true, bool force = false}) {
    if (!force && _hasInitialScrolled && !_isUserNearBottom()) return;

    void scroll() {
      if (_scrollController.hasClients) {
        final max = _scrollController.position.maxScrollExtent;
        if (animate) {
          _scrollController.animateTo(
            max,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        } else {
          _scrollController.jumpTo(max);
        }
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      scroll();
      // Verificações secundárias com delay para quando imagens e mídias terminarem o cálculo de layout/altura na tela
      Future.delayed(const Duration(milliseconds: 120), () {
        if (mounted) scroll();
      });
      Future.delayed(const Duration(milliseconds: 320), () {
        if (mounted) scroll();
      });
    });
  }

  Future<void> _loadOlderMessages() async {
    if (_isLoadingOlder || !_hasMoreOlder || _messages.isEmpty) return;
    setState(() => _isLoadingOlder = true);
    final firstId = _messages.first.id;
    try {
      final olderMsgs = await ChatwootService.getMessages(
        accountId: widget.conversation.accountId,
        conversationId: widget.conversation.id,
        before: firstId,
      );

      if (mounted) {
        if (olderMsgs.isEmpty) {
          setState(() {
            _hasMoreOlder = false;
            _isLoadingOlder = false;
          });
        } else {
          final existingIds = _messages.map((m) => m.id).toSet();
          final uniqueOlder = olderMsgs.where((m) => !existingIds.contains(m.id)).toList();
          if (uniqueOlder.isEmpty) {
            setState(() {
              _hasMoreOlder = false;
              _isLoadingOlder = false;
            });
          } else {
            setState(() {
              _messages = [...uniqueOlder, ..._messages];
              _isLoadingOlder = false;
            });
            MessagesCacheService.saveMessages(widget.conversation.id, _messages);
          }
        }
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingOlder = false);
    }
  }

  void _scrollToMessage(int id) {
    final index = _messages.indexWhere((m) => m.id == id);
    if (index != -1 && _scrollController.hasClients) {
      final target = (index / _messages.length) * _scrollController.position.maxScrollExtent;
      _scrollController.animateTo(
        target.clamp(0.0, _scrollController.position.maxScrollExtent),
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
      );
      setState(() => _highlightedMessageId = id);
      Future.delayed(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _highlightedMessageId = null);
      });
    } else if (index == -1 && _hasMoreOlder && !_isLoadingOlder) {
      _loadOlderMessages().then((_) {
        if (mounted) _scrollToMessage(id);
      });
    }
  }

  Message? _findMessageById(int id) {
    for (final m in _messages) {
      if (m.id == id) return m;
    }
    return null;
  }

  String _getInitials(String name) {
    try {
      final clean = name.trim();
      if (clean.isEmpty) return '?';
      final parts = clean.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
      if (parts.isEmpty) return '?';
      if (parts.length == 1) {
        return parts[0].characters.first.toUpperCase();
      }
      return '${parts[0].characters.first}${parts[1].characters.first}'.toUpperCase();
    } catch (_) {
      return '?';
    }
  }

  static const List<String> _mesesPtBr = [
    'Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho',
    'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'
  ];

  String _formatChatDateSeparator(DateTime date) {
    try {
      final localDate = date.toLocal();
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final yesterday = today.subtract(const Duration(days: 1));
      final msgDate = DateTime(localDate.year, localDate.month, localDate.day);

      if (msgDate == today) {
        return 'Hoje';
      } else if (msgDate == yesterday) {
        return 'Ontem';
      }

      final dia = localDate.day;
      final mes = _mesesPtBr[localDate.month - 1];
      if (now.year == localDate.year) {
        return '$dia de $mes';
      } else {
        return '$dia de $mes de ${localDate.year}';
      }
    } catch (_) {
      try {
        return DateFormat("d 'de' MMMM", 'pt_BR').format(date);
      } catch (_) {
        return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
      }
    }
  }

  bool _isDifferentDay(DateTime date1, DateTime date2) {
    final d1 = date1.toLocal();
    final d2 = date2.toLocal();
    return d1.year != d2.year || d1.month != d2.month || d1.day != d2.day;
  }

  Future<void> _pickFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.any,
      );

      if (result != null && result.files.isNotEmpty) {
        // Se selecionou apenas 1 arquivo e for imagem, abre o Editor de Imagem antes de enviar
        if (result.files.length == 1) {
          final file = result.files.first;
          final ext = (file.extension ?? p.extension(file.path ?? '')).replaceAll('.', '').toLowerCase();
          final isImage = ['jpg', 'jpeg', 'png', 'webp', 'bmp'].contains(ext);
          if (isImage && file.path != null && mounted) {
            final editResult = await Navigator.push<ImageEditorResult>(
              context,
              MaterialPageRoute(
                builder: (_) => ImageEditorScreen(imageFile: File(file.path!)),
              ),
            );
            if (editResult != null) {
              final newPlatformFile = PlatformFile(
                path: editResult.file.path,
                name: p.basename(editResult.file.path),
                size: await editResult.file.length(),
              );
              setState(() {
                _pendingAttachments.add(newPlatformFile);
                if (editResult.caption.isNotEmpty) {
                  _messageController.text = editResult.caption;
                }
              });
              await _handleSendMessage();
              return;
            } else {
              // Cancelou a edição
              return;
            }
          }
        }

        setState(() {
          _pendingAttachments.addAll(result.files);
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao selecionar arquivo: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _openImageEditorForPending(int index) async {
    final file = _pendingAttachments[index];
    if (file.path == null) return;
    final editResult = await Navigator.push<ImageEditorResult>(
      context,
      MaterialPageRoute(
        builder: (_) => ImageEditorScreen(
          imageFile: File(file.path!),
          initialCaption: _messageController.text,
        ),
      ),
    );
    if (editResult != null && mounted) {
      final newPlatformFile = PlatformFile(
        path: editResult.file.path,
        name: p.basename(editResult.file.path),
        size: await editResult.file.length(),
      );
      setState(() {
        _pendingAttachments[index] = newPlatformFile;
        if (editResult.caption.isNotEmpty) {
          _messageController.text = editResult.caption;
        }
      });
    }
  }

  void _removeAttachment(int index) {
    setState(() {
      _pendingAttachments.removeAt(index);
    });
  }

  void _wrapTextFormatting(String prefix, String suffix) {
    final text = _messageController.text;
    final selection = _messageController.selection;

    if (selection.start < 0 || selection.end < 0) {
      _messageController.text = '$text$prefix$suffix';
      _messageController.selection = TextSelection.collapsed(offset: _messageController.text.length - suffix.length);
      return;
    }

    final selectedText = text.substring(selection.start, selection.end);
    final newText = text.replaceRange(selection.start, selection.end, '$prefix$selectedText$suffix');
    _messageController.text = newText;
    _messageController.selection = TextSelection(
      baseOffset: selection.start + prefix.length,
      extentOffset: selection.start + prefix.length + selectedText.length,
    );
  }

  Future<void> _handleSendMessage() async {
    final rawText = _messageController.text.trim();
    if ((rawText.isEmpty && _pendingAttachments.isEmpty) || _isSending) return;

    final attachmentsToSend = List<PlatformFile>.from(_pendingAttachments);
    final replyId = _replyingToMessage?.id;
    final editId = _editingMessage?.id;

    // Converte menções limpas @Nome em Markdown oficial do Chatwoot antes de enviar
    String text = rawText;
    for (final agent in _activeMentionedAgents) {
      final name = agent['name']?.toString() ?? '';
      final id = agent['id']?.toString() ?? '';
      if (name.isNotEmpty && id.isNotEmpty && text.contains('@$name')) {
        final chatwootTag = '[@$name](mention://user/$id/${Uri.encodeComponent(name)})';
        text = text.replaceAll('@$name', chatwootTag);
      }
    }
    _activeMentionedAgents.clear();

    _messageController.clear();
    setState(() {
      _isSending = true;
      _pendingAttachments.clear();
      _showActionToolbar = false;
      _replyingToMessage = null;
      _editingMessage = null;
    });

    Message? sentMsg;
    if (editId != null) {
      sentMsg = await ChatwootService.editMessage(
        accountId: widget.conversation.accountId,
        conversationId: widget.conversation.id,
        messageId: editId,
        newContent: text,
      );
      if (sentMsg != null) {
        setState(() {
          _messages.removeWhere((m) => m.id == editId);
        });
      }
    } else {
      // Aplica compactação de imagens e vídeos no envio (estilo WhatsApp)
      List<PlatformFile>? finalAttachments;
      if (attachmentsToSend.isNotEmpty) {
        final List<PlatformFile> compressedList = [];
        for (final att in attachmentsToSend) {
          if (att.path != null && att.path!.isNotEmpty) {
            final original = File(att.path!);
            final ext = p.extension(original.path).toLowerCase();
            if (['.jpg', '.jpeg', '.png', '.webp'].contains(ext)) {
              final comp = await MediaCompressService.compressImage(original);
              compressedList.add(PlatformFile(
                path: comp.path,
                name: p.basename(comp.path),
                size: await comp.length(),
              ));
            } else if (['.mp4', '.mov', '.mkv', '.avi', '.webm'].contains(ext)) {
              final comp = await MediaCompressService.compressVideo(original);
              compressedList.add(PlatformFile(
                path: comp.path,
                name: p.basename(comp.path),
                size: await comp.length(),
              ));
            } else {
              compressedList.add(att);
            }
          } else {
            compressedList.add(att);
          }
        }
        finalAttachments = compressedList;
      }

      sentMsg = await ChatwootService.sendMessage(
        accountId: widget.conversation.accountId,
        conversationId: widget.conversation.id,
        content: text,
        isPrivate: _isPrivateMode,
        replyToMessageId: replyId,
        attachments: finalAttachments,
      );
    }

    setState(() => _isSending = false);

    if (sentMsg != null) {
      AudioFeedbackService.playSendSound();
      if (widget.conversation.status != 'open') {
        try {
          ChatwootService.toggleConversationStatus(
            accountId: widget.conversation.accountId,
            conversationId: widget.conversation.id,
            newStatus: 'open',
          );
        } catch (_) {}
      }
      setState(() {
        _messages.add(sentMsg!);
      });
      _scrollToBottom(animate: true, force: true);
    } else {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Erro ao enviar mensagem.'), backgroundColor: AppColors.danger),
      );
    }
  }

  // Gravação de Áudio OGG/Opus compatível com WhatsApp
  Future<void> _startAudioRecording() async {
    try {
      if (await _audioRecorder.hasPermission()) {
        final tempDir = await getTemporaryDirectory();
        final isOpusSupported = await _audioRecorder.isEncoderSupported(AudioEncoder.opus);
        final encoder = isOpusSupported ? AudioEncoder.opus : AudioEncoder.aacLc;
        final extension = isOpusSupported ? 'ogg' : 'm4a';
        final path = '${tempDir.path}/voice_note_${DateTime.now().millisecondsSinceEpoch}.$extension';

        await _audioRecorder.start(
          RecordConfig(
            encoder: encoder,
            bitRate: 64000,
            sampleRate: 48000,
            numChannels: 1,
          ),
          path: path,
        );

        setState(() {
          _isRecordingAudio = true;
          _recordingSeconds = 0;
          _recordedAudioPath = path;
          _showActionToolbar = false;
          _showEmojiPicker = false;
        });

        _recordingTimer?.cancel();
        _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() => _recordingSeconds++);
        });
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Permissão de microfone necessária.'), backgroundColor: AppColors.danger),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao iniciar gravação: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _cancelAudioRecording() async {
    _recordingTimer?.cancel();
    try {
      await _audioRecorder.stop();
      if (_recordedAudioPath != null) {
        final file = File(_recordedAudioPath!);
        if (await file.exists()) await file.delete();
      }
    } catch (_) {}
    setState(() {
      _isRecordingAudio = false;
      _recordingSeconds = 0;
      _recordedAudioPath = null;
    });
  }

  Future<void> _stopAndSendAudioRecording() async {
    _recordingTimer?.cancel();
    try {
      final path = await _audioRecorder.stop();
      setState(() => _isRecordingAudio = false);

      if (path != null && path.isNotEmpty) {
        final file = File(path);
        if (await file.exists()) {
          setState(() => _isSending = true);
          final sentMsg = await ChatwootService.sendMessage(
            accountId: widget.conversation.accountId,
            conversationId: widget.conversation.id,
            content: '',
            isPrivate: _isPrivateMode,
            replyToMessageId: _replyingToMessage?.id,
            attachmentFile: file,
          );
          setState(() {
            _isSending = false;
            _replyingToMessage = null;
          });
          if (sentMsg != null) {
            AudioFeedbackService.playSendSound();
            setState(() => _messages.add(sentMsg));
            _scrollToBottom();
          }
        }
      }
    } catch (e) {
      setState(() {
        _isRecordingAudio = false;
        _isSending = false;
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao enviar áudio: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  // Interações WhatsApp
  Future<void> _reactToMessage(Message msg, String emoji) async {
    HapticFeedback.lightImpact();
    setState(() {
      _selectedMessage = null;
      final senderName = 'Você';
      final updatedReactions = List<MessageReaction>.from(msg.reactions);
      final idx = updatedReactions.indexWhere((r) => r.sender == senderName && r.emoji == emoji);
      if (idx == -1) {
        updatedReactions.add(MessageReaction(emoji: emoji, sender: senderName));
      }
      final msgIdx = _messages.indexWhere((m) => m.id == msg.id);
      if (msgIdx != -1) {
        _messages[msgIdx] = msg.copyWith(reactions: updatedReactions);
      }
    });

    await ChatwootService.sendReaction(
      accountId: widget.conversation.accountId,
      conversationId: widget.conversation.id,
      messageId: msg.id,
      emoji: emoji,
    );
  }

  void _startReply(Message msg) {
    HapticFeedback.mediumImpact();
    setState(() {
      _replyingToMessage = msg;
      _editingMessage = null;
      _selectedMessage = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _messageFocusNode.requestFocus();
    });
    _scrollToBottom();
  }

  void _startEdit(Message msg) {
    HapticFeedback.selectionClick();
    final mentionRegex = RegExp(r'\[@?([^\]]+)\]\(mention://user/(\d+)/[^\)]+\)');
    for (final m in mentionRegex.allMatches(msg.content)) {
      final name = m.group(1);
      final id = int.tryParse(m.group(2) ?? '');
      if (name != null && id != null) {
        if (!_activeMentionedAgents.any((a) => a['id'] == id)) {
          _activeMentionedAgents.add({'id': id, 'name': name});
        }
      }
    }
    final cleanContent = msg.content.replaceAllMapped(
      mentionRegex,
      (m) => '@${m.group(1)}',
    );
    setState(() {
      _editingMessage = msg;
      _replyingToMessage = null;
      _selectedMessage = null;
      _messageController.text = cleanContent;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _messageFocusNode.requestFocus();
    });
  }

  void _copyMessage(Message msg) {
    final cleanContent = msg.content.replaceAllMapped(
      RegExp(r'\[@?([^\]]+)\]\(mention://[^\)]+\)'),
      (m) => '@${m.group(1)}',
    );
    Clipboard.setData(ClipboardData(text: cleanContent));
    setState(() => _selectedMessage = null);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Mensagem copiada para a área de transferência!'),
        backgroundColor: Color(0xFF2563EB),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _confirmDeleteMessage(Message msg) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A).withOpacity(0.90),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withOpacity(0.18)),
        ),
        title: const Text('Excluir mensagem?', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
        content: const Text(
          'Deseja apagar esta mensagem permanentemente?',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              setState(() => _selectedMessage = null);
              final ok = await ChatwootService.deleteMessage(
                accountId: widget.conversation.accountId,
                conversationId: widget.conversation.id,
                messageId: msg.id,
              );
              if (ok) {
                setState(() {
                  _messages.removeWhere((m) => m.id == msg.id);
                });
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Mensagem excluída!'), backgroundColor: Color(0xFF10B981)),
                );
              }
            },
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteMultipleMessages(List<Message> msgs) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A).withOpacity(0.90),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withOpacity(0.18)),
        ),
        title: Text('Excluir ${msgs.length} mensagens?', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
        content: const Text(
          'Deseja apagar permanentemente todas as mensagens selecionadas?',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final idsToDelete = msgs.map((m) => m.id).toList();
              setState(() => _selectedMessageIds.clear());
              for (final id in idsToDelete) {
                await ChatwootService.deleteMessage(
                  accountId: widget.conversation.accountId,
                  conversationId: widget.conversation.id,
                  messageId: id,
                );
              }
              setState(() {
                _messages.removeWhere((m) => idsToDelete.contains(m.id));
              });
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('${idsToDelete.length} mensagens excluídas!'),
                  backgroundColor: const Color(0xFF10B981),
                ),
              );
            },
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
  }

  void _openForwardDialog(Message msg) {
    _openForwardDialogWithContent(msg.content);
  }

  void _openForwardDialogWithContent(String content) {
    setState(() => _selectedMessageIds.clear());
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => _ForwardMessageModal(
        accountId: widget.conversation.accountId,
        currentConversationId: widget.conversation.id,
        messageContent: content,
      ),
    );
  }

  void _openAssignAgentDialog() {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _AssignAgentDialog(
        accountId: widget.conversation.accountId,
        inboxId: widget.conversation.inboxId,
        conversationId: widget.conversation.id,
        currentAssigneeId: _currentAssigneeId,
        onAssigned: (agentId, agentName) {
          setState(() {
            _currentAssigneeId = agentId;
            _currentAssigneeName = agentName;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(agentName != null ? 'Conversa atribuída a $agentName!' : 'Conversa desatribuída!'),
              backgroundColor: const Color(0xFF8B5CF6),
            ),
          );
        },
      ),
    );
  }

  void _openOptionsMenu() {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Mais opções',
      barrierColor: Colors.black.withOpacity(0.30),
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (ctx, anim1, anim2) {
        final topPad = MediaQuery.of(context).padding.top;
        return Stack(
          children: [
            Positioned(
              top: topPad + 48,
              right: 12,
              child: FadeTransition(
                opacity: anim1,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.80, end: 1.0).animate(
                    CurvedAnimation(
                      parent: anim1,
                      curve: Curves.easeOutBack,
                    ),
                  ),
                  alignment: Alignment.topRight,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: Container(
                        width: 230,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Colors.white.withOpacity(0.18),
                              const Color(0xFF0F172A).withOpacity(0.45),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.25),
                              blurRadius: 20,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Material(
                          color: Colors.transparent,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildTelegramMenuItem(
                                icon: Icons.alarm_add_rounded,
                                label: 'Lembretes do Contato',
                                onTap: () {
                                  Navigator.pop(ctx);
                                  ContactRemindersSheet.show(context, widget.conversation.contact);
                                },
                              ),
                              _buildTelegramMenuItem(
                                icon: Icons.person_add_alt_1_rounded,
                                label: 'Atribuir Atendente',
                                onTap: () {
                                  Navigator.pop(ctx);
                                  _openAssignAgentDialog();
                                },
                              ),
                              _buildTelegramMenuItem(
                                icon: Icons.info_outline_rounded,
                                label: 'Informações do Contato',
                                onTap: () {
                                  Navigator.pop(ctx);
                                  _openContactInfoModal();
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTelegramMenuItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      splashColor: Colors.white.withOpacity(0.08),
      highlightColor: Colors.white.withOpacity(0.05),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(icon, color: Colors.white, size: 21),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w400,
                  letterSpacing: 0.1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openContactInfoModal() {
    final contact = widget.conversation.contact;
    final inboxName = widget.conversation.inboxName ?? 'VESTIBULAR';

    final mediaList = <Attachment>[];
    final docsList = <Attachment>[];
    final audioList = <Attachment>[];
    final linksList = <String>[];

    final linkRegex = RegExp(r'https?://[^\s]+', caseSensitive: false);

    for (final msg in _messages) {
      for (final att in msg.attachments) {
        final ft = att.fileType.toLowerCase();
        final url = att.dataUrl.toLowerCase();

        if (ft == 'image' || ft == 'video' || url.endsWith('.png') || url.endsWith('.jpg') || url.endsWith('.jpeg') || url.endsWith('.mp4') || url.endsWith('.webp')) {
          mediaList.add(att);
        } else if (ft == 'audio' || url.endsWith('.mp3') || url.endsWith('.ogg') || url.endsWith('.wav') || url.endsWith('.m4a')) {
          audioList.add(att);
        } else {
          docsList.add(att);
        }
      }

      final matches = linkRegex.allMatches(msg.content);
      for (final m in matches) {
        final url = m.group(0);
        if (url != null && !linksList.contains(url)) {
          linksList.add(url);
        }
      }
    }

    int activeTab = 0;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: Container(
                height: MediaQuery.of(ctx).size.height * 0.88,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withOpacity(0.18),
                      const Color(0xFF0F172A).withOpacity(0.48),
                    ],
                  ),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 24, offset: const Offset(0, -4)),
                  ],
                ),
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Dados do Contato',
                        style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Colors.white, size: 22),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: Colors.white.withOpacity(0.12)),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        GestureDetector(
                          onTap: () {
                            if (contact.thumbnail != null && contact.thumbnail!.isNotEmpty) {
                              MediaViewerDialog.show(context, mediaUrl: contact.thumbnail!, title: contact.name);
                            }
                          },
                          child: CircleAvatar(
                            radius: 46,
                            backgroundColor: const Color(0xFF2563EB),
                            backgroundImage: (contact.thumbnail != null && contact.thumbnail!.isNotEmpty)
                                ? CachedNetworkImageProvider(contact.thumbnail!)
                                : null,
                            child: (contact.thumbnail == null || contact.thumbnail!.isEmpty)
                                ? Text(
                                    _getInitials(contact.name),
                                    style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Colors.white),
                                  )
                                : null,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                _currentContactName,
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () => _showEditContactNameDialog(context, setModalState),
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.10),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.white.withOpacity(0.20), width: 0.8),
                                ),
                                child: const Icon(Icons.edit_rounded, size: 15, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                        if (contact.phoneNumber != null && contact.phoneNumber!.trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                contact.phoneNumber!,
                                style: TextStyle(fontSize: 13.5, color: Colors.white.withOpacity(0.85), fontWeight: FontWeight.w500),
                              ),
                              const SizedBox(width: 8),
                              InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () async {
                                  final phone = contact.phoneNumber!.trim();
                                  await Clipboard.setData(ClipboardData(text: phone));
                                  HapticFeedback.lightImpact();
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(this.context).showSnackBar(
                                    SnackBar(
                                      content: Text('Número copiado: $phone'),
                                      backgroundColor: const Color(0xFF10B981),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.10),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: Colors.white.withOpacity(0.22), width: 0.8),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.copy_rounded, size: 13, color: Color(0xFF38BDF8)),
                                      SizedBox(width: 4),
                                      Text(
                                        'Copiar',
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.06),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: Colors.white.withOpacity(0.14)),
                            boxShadow: [
                              BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 10, offset: const Offset(0, 4)),
                            ],
                          ),
                          child: Column(
                            children: [
                              _buildInfoRow('Caixa de Entrada', inboxName, const Color(0xFF059669)),
                              Divider(height: 16, color: Colors.white.withOpacity(0.08)),
                              _buildInfoRow('Atendente', _currentAssigneeName ?? 'Não atribuído', const Color(0xFF8B5CF6)),
                              Divider(height: 16, color: Colors.white.withOpacity(0.08)),
                              _buildInfoRow('Status', _currentStatus == 'resolved' ? 'Resolvido' : 'Aberto', const Color(0xFF38BDF8)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        // Abas de Mídia
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _buildMediaTabButton(0, 'Mídias (${mediaList.length})', activeTab, () => setModalState(() => activeTab = 0)),
                            _buildMediaTabButton(1, 'Docs (${docsList.length})', activeTab, () => setModalState(() => activeTab = 1)),
                            _buildMediaTabButton(2, 'Áudios (${audioList.length})', activeTab, () => setModalState(() => activeTab = 2)),
                            _buildMediaTabButton(3, 'Links (${linksList.length})', activeTab, () => setModalState(() => activeTab = 3)),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (activeTab == 0)
                          mediaList.isEmpty
                              ? const Padding(padding: EdgeInsets.all(20), child: Text('Nenhuma mídia encontrada', style: TextStyle(color: Color(0xFF94A3B8))))
                              : GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 6, mainAxisSpacing: 6),
                                  itemCount: mediaList.length,
                                  itemBuilder: (c, i) => GestureDetector(
                                    onTap: () {
                                      final allUrls = mediaList.map((m) => m.dataUrl).toList();
                                      MediaViewerDialog.show(
                                        context,
                                        mediaUrls: allUrls,
                                        initialIndex: i,
                                        title: 'Mídia ${i + 1} de ${allUrls.length}',
                                      );
                                    },
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: CachedNetworkImage(
                                        imageUrl: mediaList[i].dataUrl,
                                        fit: BoxFit.cover,
                                        placeholder: (_, __) => Container(color: const Color(0xFF1E293B)),
                                        errorWidget: (_, __, ___) => const Icon(Icons.broken_image_rounded, size: 24, color: Color(0xFF64748B)),
                                      ),
                                    ),
                                  ),
                                ),
                        if (activeTab == 1)
                          docsList.isEmpty
                              ? const Padding(padding: EdgeInsets.all(20), child: Text('Nenhum documento encontrado', style: TextStyle(color: Color(0xFF94A3B8))))
                              : ListView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: docsList.length,
                                  itemBuilder: (c, i) {
                                    final docName = docsList[i].dataUrl.split('/').last.split('?').first;
                                    return ListTile(
                                      dense: true,
                                      leading: const Icon(Icons.insert_drive_file_rounded, color: Color(0xFF38BDF8)),
                                      title: Text(docName, style: const TextStyle(color: Colors.white, fontSize: 13)),
                                      trailing: const Icon(Icons.download_rounded, color: Color(0xFF38BDF8), size: 18),
                                      onTap: () => _openOrDownloadDocument(docsList[i].dataUrl, docName),
                                    );
                                  },
                                ),
                        if (activeTab == 2)
                          audioList.isEmpty
                              ? const Padding(padding: EdgeInsets.all(20), child: Text('Nenhum áudio encontrado', style: TextStyle(color: Color(0xFF94A3B8))))
                              : ListView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: audioList.length,
                                  itemBuilder: (c, i) => AudioPlayerWidget(audioUrl: audioList[i].dataUrl, isOutgoing: false),
                                ),
                        if (activeTab == 3)
                          linksList.isEmpty
                              ? const Padding(padding: EdgeInsets.all(20), child: Text('Nenhum link encontrado', style: TextStyle(color: Color(0xFF94A3B8))))
                              : ListView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: linksList.length,
                                  itemBuilder: (c, i) => ListTile(
                                    dense: true,
                                    leading: const Icon(Icons.link_rounded, color: Color(0xFF38BDF8)),
                                    title: Text(linksList[i], style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12.5)),
                                    onTap: () async {
                                      try {
                                        await launchUrl(Uri.parse(linksList[i]), mode: LaunchMode.externalApplication);
                                      } catch (_) {}
                                    },
                                  ),
                                ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  ),
);
  }

  Widget _buildInfoRow(String label, String value, [Color? badgeColor]) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, color: Colors.white70, fontWeight: FontWeight.w400)),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withOpacity(0.18), width: 0.8),
          ),
          child: Text(
            value,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white),
          ),
        ),
      ],
    );
  }

  Widget _buildMediaTabButton(int index, String title, int activeTab, VoidCallback onTap) {
    final isActive = index == activeTab;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isActive ? const Color(0xFF2563EB) : Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isActive ? const Color(0xFF60A5FA) : Colors.white.withOpacity(0.12),
            width: 0.8,
          ),
        ),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: isActive ? Colors.white : Colors.white.withOpacity(0.85),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmToggleStatus() async {
    final newStatus = _currentStatus == 'resolved' ? 'open' : 'resolved';
    final actionText = newStatus == 'resolved' ? 'resolver' : 'reabrir';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A).withOpacity(0.88),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: Colors.white.withOpacity(0.15), width: 1.0),
        ),
        title: Text('${actionText[0].toUpperCase()}${actionText.substring(1)} conversa?', style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: Text('Deseja marcar esta conversa como $newStatus?', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8)))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: newStatus == 'resolved' ? const Color(0xFF10B981) : AppColors.primary),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(newStatus == 'resolved' ? 'Resolver' : 'Reabrir'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final success = await ChatwootService.toggleConversationStatus(
        accountId: widget.conversation.accountId,
        conversationId: widget.conversation.id,
        newStatus: newStatus,
      );
      if (success) {
        setState(() => _currentStatus = newStatus);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Conversa marcada como $newStatus!'), backgroundColor: const Color(0xFF10B981)),
        );
      }
    }
  }

  void _showEditContactNameDialog(BuildContext parentContext, void Function(void Function()) setModalState) {
    final textController = TextEditingController(text: _currentContactName);
    showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.35),
      builder: (dlgCtx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withOpacity(0.18),
                    const Color(0xFF0F172A).withOpacity(0.48),
                  ],
                ),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
                boxShadow: [
                  BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 24, offset: const Offset(0, 6)),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Editar Nome do Contato',
                    style: TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: textController,
                    autofocus: true,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Nome do contato...',
                      hintStyle: TextStyle(color: Colors.white.withOpacity(0.50)),
                      filled: true,
                      fillColor: Colors.white.withOpacity(0.08),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Colors.white, width: 1.2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(dlgCtx),
                        child: Text('Cancelar', style: TextStyle(color: Colors.white.withOpacity(0.70))),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF255784),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        ),
                        onPressed: () async {
                          final newName = textController.text.trim();
                          if (newName.isEmpty) return;
                          Navigator.pop(dlgCtx);

                          final success = await ChatwootService.updateContactName(
                            accountId: widget.conversation.accountId,
                            contactId: widget.conversation.contact.id,
                            name: newName,
                          );

                          if (success && mounted) {
                            setState(() {
                              _currentContactName = newName;
                            });
                            setModalState(() {});
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Nome do contato atualizado com sucesso!'),
                                backgroundColor: Color(0xFF10B981),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          } else if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Erro ao atualizar nome do contato.'),
                                backgroundColor: Color(0xFFEF4444),
                              ),
                            );
                          }
                        },
                        child: const Text('Salvar', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openGeminiDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _GeminiAssistantModal(
        conversationId: widget.conversation.id,
        messages: _messages,
        onSuggestionSelected: (suggestion) {
          setState(() {
            _messageController.text = suggestion;
          });
          _scrollToBottom();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final contact = widget.conversation.contact;
    final initials = _getInitials(contact.name);
    final topPadding = MediaQuery.of(context).padding.top;
    final headerHeight = topPadding + 94.0;

    final bottomPadding = 68.0 +
        MediaQuery.of(context).padding.bottom +
        MediaQuery.of(context).viewInsets.bottom +
        (_activeMentionedAgents.isNotEmpty ? 28.0 : 0.0) +
        (_showActionToolbar ? 52.0 : 0.0) +
        ((_showActionToolbar && _showEmojiPicker) ? 220.0 : 0.0) +
        (_pendingAttachments.isNotEmpty ? 60.0 : 0.0) +
        (_replyingToMessage != null ? 52.0 : 0.0) +
        (_editingMessage != null ? 48.0 : 0.0) +
        (_isRecordingAudio ? 60.0 : 0.0);

    return Scaffold(
      backgroundColor: const Color(0xFF070C18),
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          // 1. Mensagens da Conversa (fluem suavemente por trás das ilhas flutuantes)
          Positioned.fill(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)))
                : _messages.isEmpty
                    ? const Center(child: Text('Nenhuma mensagem encontrada.', style: TextStyle(color: Color(0xFF64748B))))
                    : ListView.builder(
                        controller: _scrollController,
                        padding: EdgeInsets.fromLTRB(10, headerHeight + 10, 10, bottomPadding),
                        itemCount: _messages.length,
                        itemBuilder: (context, index) {
                          final msg = _messages[index];
                          final showDateDivider = index == 0 ||
                              _isDifferentDay(_messages[index - 1].createdAt, msg.createdAt);

                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Botão para carregar mensagens mais antigas (topo da conversa)
                              if (index == 0 && _hasMoreOlder)
                                Center(
                                  child: GestureDetector(
                                    onTap: _isLoadingOlder ? null : _loadOlderMessages,
                                    child: Container(
                                      margin: const EdgeInsets.only(top: 8, bottom: 12),
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1E293B),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                                        boxShadow: const [
                                          BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 2)),
                                        ],
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (_isLoadingOlder)
                                            const SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(color: Color(0xFF38BDF8), strokeWidth: 2),
                                            )
                                          else
                                            const Icon(Icons.history_rounded, size: 16, color: Color(0xFF38BDF8)),
                                          const SizedBox(width: 6),
                                          Text(
                                            _isLoadingOlder ? 'Carregando anteriores...' : 'Carregar mensagens mais antigas',
                                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF38BDF8)),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),

                              if (showDateDivider)
                                Center(
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(vertical: 10),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF131D31),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: const Color(0xFF1E293B)),
                                    ),
                                    child: Text(
                                      _formatChatDateSeparator(msg.createdAt),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF94A3B8),
                                      ),
                                    ),
                                  ),
                                ),
                              _buildMessageBubble(msg),
                            ],
                          );
                        },
                      ),
          ),

          // Fade na extremidade superior (suaviza apenas quando as mensagens saem pelo topo/status bar)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topPadding + 14,
            child: IgnorePointer(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFF070C18),
                      Color(0xDD070C18),
                      Colors.transparent,
                    ],
                    stops: [0.0, 0.65, 1.0],
                  ),
                ),
              ),
            ),
          ),

          // Fade na extremidade inferior (suaviza apenas quando as mensagens saem pelo rodapé)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: (MediaQuery.of(context).padding.bottom > 0 ? MediaQuery.of(context).padding.bottom + 6 : 24.0),
            child: IgnorePointer(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Color(0xFF070C18),
                      Color(0xDD070C18),
                      Colors.transparent,
                    ],
                    stops: [0.0, 0.60, 1.0],
                  ),
                ),
              ),
            ),
          ),

          // 2. Header Superior Modular (Ilhas e Círculos Flutuantes iOS com animação Liquid Glass)
          Positioned(
            top: topPadding + 6,
            left: 10,
            right: 10,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              switchInCurve: Curves.easeOutBack,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, anim) {
                return FadeTransition(
                  opacity: anim,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.90, end: 1.0).animate(anim),
                    child: child,
                  ),
                );
              },
              child: _selectedMessageIds.isNotEmpty
                  ? KeyedSubtree(
                      key: const ValueKey('selected_header'),
                      child: _buildWhatsAppSelectedHeader(),
                    )
                  : KeyedSubtree(
                      key: const ValueKey('standard_header'),
                      child: _buildStandardHeader(contact, initials),
                    ),
            ),
          ),

          // 3. Barra Flutuante de Reações Rápidas estilo WhatsApp com animação Liquid Glass
          Positioned(
            top: topPadding + 64,
            left: 20,
            right: 20,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              switchInCurve: Curves.easeOutBack,
              switchOutCurve: Curves.easeInBack,
              transitionBuilder: (child, anim) {
                return FadeTransition(
                  opacity: anim,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.75, end: 1.0).animate(anim),
                    child: child,
                  ),
                );
              },
              child: (_selectedMessageIds.length == 1 && _selectedMessage != null)
                  ? Center(
                      key: ValueKey('reaction_bar_${_selectedMessage!.id}'),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(30),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.white.withOpacity(0.18),
                                  const Color(0xFF0F172A).withOpacity(0.48),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(30),
                              border: Border.all(color: Colors.white.withOpacity(0.24)),
                              boxShadow: [
                                BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 20, offset: const Offset(0, 4)),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final emoji in ['👍', '❤️', '😂', '😮', '😢', '🙏', '😍'])
                                  GestureDetector(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      _reactToMessage(_selectedMessage!, emoji);
                                    },
                                    behavior: HitTestBehavior.opaque,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                      child: Text(emoji, style: const TextStyle(fontSize: 24)),
                                    ),
                                  ),
                                const SizedBox(width: 4),
                                GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      _showActionToolbar = true;
                                      _showEmojiPicker = true;
                                    });
                                  },
                                  child: Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: Colors.white.withOpacity(0.12),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.add_rounded, color: Colors.white, size: 20),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('empty_reaction')),
            ),
          ),

          // 4. Barra Inferior Completa (Ilha Flutuante iOS)
          Positioned(
            bottom: MediaQuery.of(context).viewInsets.bottom > 0
                ? MediaQuery.of(context).viewInsets.bottom + 6
                : (MediaQuery.of(context).padding.bottom > 0
                    ? MediaQuery.of(context).padding.bottom
                    : 10.0),
            left: 10,
            right: 10,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.white.withOpacity(0.16),
                        Colors.white.withOpacity(0.06),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withOpacity(0.22), blurRadius: 18, offset: const Offset(0, 4)),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Autocomplete de Menção de Atendentes (@)
                      if (_showMentionPicker)
                        _buildAgentMentionPicker(),

                      // Barra de Gravação de Voz ativa estilo Frosted Glass e Ondas Sonoras
                      if (_isRecordingAudio)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Colors.white.withOpacity(0.18),
                                    const Color(0xFF0F172A).withOpacity(0.48),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: Colors.white.withOpacity(0.25), width: 1.0),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.20),
                                    blurRadius: 16,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEF4444),
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFFEF4444).withOpacity(0.65),
                                          blurRadius: 6,
                                          spreadRadius: 1,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${(_recordingSeconds ~/ 60).toString().padLeft(2, '0')}:${(_recordingSeconds % 60).toString().padLeft(2, '0')}',
                                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                                  ),
                                  const SizedBox(width: 8),
                                  // Visualizador animado de Ondas Sonoras
                                  const Expanded(
                                    child: Center(
                                      child: _VoiceWaveformVisualizer(),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFEF4444), size: 22),
                                    tooltip: 'Cancelar',
                                    onPressed: _cancelAudioRecording,
                                  ),
                                  const SizedBox(width: 4),
                                  GestureDetector(
                                    onTap: _stopAndSendAudioRecording,
                                    child: Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            Color(0xFF255784),
                                            Color(0xFF3A75A4),
                                          ],
                                        ),
                                        shape: BoxShape.circle,
                                        border: Border.all(color: Colors.white.withOpacity(0.30), width: 1.0),
                                        boxShadow: [
                                          BoxShadow(
                                            color: const Color(0xFF255784).withOpacity(0.40),
                                            blurRadius: 10,
                                            offset: const Offset(0, 3),
                                          ),
                                        ],
                                      ),
                                      child: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                      // Barra de Resposta Citada / Edição com animação Liquid Glass
                      AnimatedSize(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: (_replyingToMessage != null && !_isRecordingAudio)
                              ? Container(
                                  key: ValueKey('reply_preview_${_replyingToMessage!.id}'),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.06),
                                    border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.12))),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 3.5,
                                        height: 32,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF38BDF8),
                                          borderRadius: BorderRadius.circular(2),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              _replyingToMessage!.senderName ?? (_replyingToMessage!.isIncoming ? 'Contato' : 'Você'),
                                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF38BDF8)),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _replyingToMessage!.content.isNotEmpty
                                                  ? _replyingToMessage!.content
                                                  : (_replyingToMessage!.isAudio ? '🎤 Mensagem de áudio' : '📎 Anexo de mídia'),
                                              style: TextStyle(fontSize: 11.5, color: Colors.white.withOpacity(0.70)),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.close_rounded, size: 18, color: Colors.white70),
                                        onPressed: () => setState(() => _replyingToMessage = null),
                                      ),
                                    ],
                                  ),
                                )
                              : (_editingMessage != null && !_isRecordingAudio)
                                  ? Container(
                                      key: ValueKey('edit_preview_${_editingMessage!.id}'),
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withOpacity(0.06),
                                        border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.12))),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.edit_rounded, color: Color(0xFF38BDF8), size: 18),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              'Editando mensagem: "${_editingMessage!.content}"',
                                              style: const TextStyle(fontSize: 11.5, color: Colors.white),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF94A3B8)),
                                            onPressed: () {
                                              setState(() {
                                                _editingMessage = null;
                                                _messageController.clear();
                                              });
                                            },
                                          ),
                                        ],
                                      ),
                                    )
                                  : const SizedBox.shrink(key: ValueKey('empty_preview')),
                        ),
                      ),

                      // Bandeja de Anexos Pendentes
                      if (_pendingAttachments.isNotEmpty && !_isRecordingAudio)
                        Container(
                          height: 52,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: const BoxDecoration(
                            color: Color(0x33000000),
                            border: Border(bottom: BorderSide(color: Color(0x2238BDF8))),
                          ),
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            itemCount: _pendingAttachments.length,
                            itemBuilder: (ctx, idx) {
                              final file = _pendingAttachments[idx];
                              final isImg = ['png', 'jpg', 'jpeg', 'webp', 'gif'].contains(file.extension?.toLowerCase());

                              return Container(
                                margin: const EdgeInsets.only(right: 8),
                                padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1E293B),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFF334155)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      isImg ? Icons.image_rounded : Icons.insert_drive_file_rounded,
                                      size: 16,
                                      color: const Color(0xFF38BDF8),
                                    ),
                                    const SizedBox(width: 6),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 120),
                                      child: Text(
                                        file.name,
                                        style: const TextStyle(fontSize: 11, color: Colors.white),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (isImg && file.path != null) ...[
                                      const SizedBox(width: 4),
                                      GestureDetector(
                                        onTap: () => _openImageEditorForPending(idx),
                                        child: const Icon(Icons.edit_rounded, size: 15, color: Color(0xFF38BDF8)),
                                      ),
                                    ],
                                    const SizedBox(width: 4),
                                    GestureDetector(
                                      onTap: () => _removeAttachment(idx),
                                      child: const Icon(Icons.close_rounded, size: 15, color: Color(0xFFEF4444)),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),

                      // Barra de Ferramentas (Toolbar aberta pelo botão + com microfone para gravação)
                      if (_showActionToolbar && !_isRecordingAudio)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: const BoxDecoration(
                            color: Color(0x22000000),
                            border: Border(bottom: BorderSide(color: Color(0x2238BDF8))),
                          ),
                          child: Row(
                            children: [
                              _buildToolbarButton('B', () => _wrapTextFormatting('*', '*'), isBold: true),
                              _buildToolbarButton('I', () => _wrapTextFormatting('_', '_'), isItalic: true),
                              _buildToolbarButton('S', () => _wrapTextFormatting('~', '~')),
                              _buildToolbarButton('</>', () => _wrapTextFormatting('`', '`')),
                              Container(width: 1, height: 18, color: const Color(0x4438BDF8), margin: const EdgeInsets.symmetric(horizontal: 4)),
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                                icon: const Icon(Icons.attach_file_rounded, color: Color(0xFF38BDF8), size: 22),
                                tooltip: 'Anexar Arquivo',
                                onPressed: _pickFiles,
                              ),
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                                icon: const Icon(Icons.mic_rounded, color: Color(0xFF38BDF8), size: 22),
                                tooltip: 'Gravar Áudio',
                                onPressed: _startAudioRecording,
                              ),
                              GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _showEmojiPicker = !_showEmojiPicker;
                                  });
                                  _scrollToBottom();
                                },
                                behavior: HitTestBehavior.opaque,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: _showEmojiPicker ? const Color(0xFF2563EB).withOpacity(0.35) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                    border: _showEmojiPicker ? Border.all(color: const Color(0xFF38BDF8), width: 0.9) : null,
                                  ),
                                  child: const Text('😀', style: TextStyle(fontSize: 19)),
                                ),
                              ),
                              const Spacer(),
                              GestureDetector(
                                onTap: _openGeminiDialog,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(colors: [Color(0xFF8B5CF6), Color(0xFFEC4899)]),
                                    borderRadius: BorderRadius.circular(16),
                                    boxShadow: const [BoxShadow(color: Color(0x668B5CF6), blurRadius: 8, offset: Offset(0, 2))],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: const [
                                      Icon(Icons.auto_awesome, color: Colors.white, size: 14),
                                      SizedBox(width: 4),
                                      Text('IA', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white)),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                      // Seletor de Emojis
                      if (_showActionToolbar && _showEmojiPicker && !_isRecordingAudio)
                        Container(
                          height: 220,
                          decoration: const BoxDecoration(
                            color: Color(0x33070C18),
                            border: Border(bottom: BorderSide(color: Color(0x2238BDF8))),
                          ),
                          child: Column(
                            children: [
                              Container(
                                height: 38,
                                decoration: const BoxDecoration(
                                  color: Color(0x220F172A),
                                  border: Border(bottom: BorderSide(color: Color(0x2238BDF8), width: 0.8)),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                                  children: [
                                    _buildEmojiCategoryTab(0, '😀'),
                                    _buildEmojiCategoryTab(1, '👍'),
                                    _buildEmojiCategoryTab(2, '❤️'),
                                    _buildEmojiCategoryTab(3, '🐶'),
                                    _buildEmojiCategoryTab(4, '🍔'),
                                    _buildEmojiCategoryTab(5, '💡'),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: GridView.builder(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 7,
                                    mainAxisSpacing: 4,
                                    crossAxisSpacing: 4,
                                  ),
                                  itemCount: _getEmojisForCategory(_activeEmojiCategory).length,
                                  itemBuilder: (ctx, idx) {
                                    final emoji = _getEmojisForCategory(_activeEmojiCategory)[idx];
                                    return GestureDetector(
                                      onTap: () {
                                        if (_selectedMessage != null) {
                                          _reactToMessage(_selectedMessage!, emoji);
                                        } else {
                                          _insertEmoji(emoji);
                                        }
                                      },
                                      behavior: HitTestBehavior.opaque,
                                      child: Center(
                                        child: Text(emoji, style: const TextStyle(fontSize: 22)),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),

                      // Barra de Chips de Menções Ativas (@)
                      if (_activeMentionedAgents.isNotEmpty && !_isRecordingAudio)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final ag in _activeMentionedAgents)
                                  Container(
                                    margin: const EdgeInsets.only(right: 6),
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                                    decoration: BoxDecoration(
                                      color: _isPrivateMode
                                          ? const Color(0xFF4C1D95).withOpacity(0.55)
                                          : const Color(0xFF1E293B),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: _isPrivateMode
                                            ? const Color(0xFFC084FC).withOpacity(0.65)
                                            : const Color(0xFF38BDF8).withOpacity(0.4),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.alternate_email_rounded,
                                          size: 11,
                                          color: _isPrivateMode ? const Color(0xFFE9D5FF) : const Color(0xFF38BDF8),
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          ag['name'] ?? '',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: _isPrivateMode ? const Color(0xFFE9D5FF) : Colors.white,
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        GestureDetector(
                                          onTap: () {
                                            setState(() {
                                              final name = ag['name']?.toString() ?? '';
                                              _activeMentionedAgents.removeWhere((a) => a['id'] == ag['id']);
                                              _messageController.text = _messageController.text.replaceAll('@$name', '').trim();
                                            });
                                          },
                                          child: Icon(
                                            Icons.close_rounded,
                                            size: 13,
                                            color: _isPrivateMode ? const Color(0xFFC084FC) : const Color(0xFF94A3B8),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),

                      // Linha de Entrada de Mensagem Normal (Sempre mantém o botão Enviar)
                      if (!_isRecordingAudio)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          child: Row(
                            children: [
                                GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      _showActionToolbar = !_showActionToolbar;
                                      if (!_showActionToolbar) _showEmojiPicker = false;
                                    });
                                    _scrollToBottom();
                                  },
                                  child: Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: _showActionToolbar
                                          ? const Color(0xFF1E293B)
                                          : (_isPrivateMode ? const Color(0xFF2C1E4A) : const Color(0xFF132846)),
                                      border: Border.all(
                                        color: _showActionToolbar
                                            ? const Color(0xFFEF4444)
                                            : (_isPrivateMode ? const Color(0xFF8B5CF6) : const Color(0xFF0284C7)),
                                        width: 1.4,
                                      ),
                                    ),
                                    child: Icon(
                                      _showActionToolbar ? Icons.close_rounded : Icons.add_rounded,
                                      color: _showActionToolbar
                                          ? const Color(0xFFEF4444)
                                          : (_isPrivateMode ? const Color(0xFFC084FC) : const Color(0xFF38BDF8)),
                                      size: 22,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),

                                Expanded(
                                  child: TextField(
                                    controller: _messageController,
                                    focusNode: _messageFocusNode,
                                    style: const TextStyle(fontSize: 13.5, color: Colors.white),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.white.withOpacity(0.08),
                                      hintText: _isPrivateMode ? 'Digite uma nota privada...' : 'Digite uma mensagem...',
                                      hintStyle: TextStyle(
                                        fontSize: 13,
                                        color: _isPrivateMode ? const Color(0xFFC084FC).withOpacity(0.9) : Colors.white.withOpacity(0.9),
                                      ),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                      suffixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                                      suffixIcon: GestureDetector(
                                        onTap: () {
                                          setState(() => _isPrivateMode = !_isPrivateMode);
                                        },
                                        behavior: HitTestBehavior.opaque,
                                        child: Padding(
                                          padding: const EdgeInsets.only(right: 12),
                                          child: Icon(
                                            _isPrivateMode ? Icons.lock_rounded : Icons.lock_outline_rounded,
                                            color: _isPrivateMode ? const Color(0xFFC084FC) : Colors.white,
                                            size: 20,
                                          ),
                                        ),
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(24),
                                        borderSide: BorderSide(
                                          color: _isPrivateMode ? const Color(0xFF8B5CF6) : Colors.white.withOpacity(0.12),
                                          width: _isPrivateMode ? 1.5 : 1.0,
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(24),
                                        borderSide: BorderSide(
                                          color: _isPrivateMode ? const Color(0xFF8B5CF6) : Colors.white.withOpacity(0.12),
                                          width: _isPrivateMode ? 1.5 : 1.0,
                                        ),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(24),
                                        borderSide: BorderSide(
                                          color: _isPrivateMode ? const Color(0xFFC084FC) : const Color(0xFF38BDF8),
                                          width: 1.5,
                                        ),
                                      ),
                                    ),
                                    minLines: 1,
                                    maxLines: 4,
                                  ),
                                ),
                                const SizedBox(width: 8),

                                // Botão Enviar padrão (sempre presente e visível na barra)
                                GestureDetector(
                                  onTap: _handleSendMessage,
                                  child: Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: _isPrivateMode
                                          ? const LinearGradient(colors: [Color(0xFF8B5CF6), Color(0xFF6D28D9)])
                                          : const LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [Color(0xFF255784), Color(0xFF3A75A4)],
                                            ),
                                      border: Border.all(color: Colors.white.withOpacity(0.25), width: 1.0),
                                      boxShadow: [
                                        BoxShadow(
                                          color: (_isPrivateMode ? const Color(0xFF8B5CF6) : const Color(0xFF255784)).withOpacity(0.35),
                                          blurRadius: 8,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: Center(
                                      child: _isSending
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                            )
                                          : const Icon(Icons.send_rounded, color: Colors.white, size: 19),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderCircleButton({
    required Widget icon,
    required VoidCallback onTap,
    String? tooltip,
    Border? border,
    Color? backgroundColor,
  }) {
    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withOpacity(0.18),
                    Colors.white.withOpacity(0.06),
                  ],
                ),
                border: border ?? Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
                boxShadow: [
                  BoxShadow(color: Colors.black.withOpacity(0.20), blurRadius: 12, offset: const Offset(0, 3)),
                ],
              ),
              child: Center(
                child: tooltip != null ? Tooltip(message: tooltip, child: icon) : icon,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStandardHeader(dynamic contact, String initials) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Linha 1: [Voltar Circular] + [Pílula Central: Apenas Contato] + [Botões Circulares de Ação]
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Botão Voltar Circular Separado
            _buildHeaderCircleButton(
              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 21),
              onTap: () => Navigator.pop(context),
              tooltip: 'Voltar',
            ),
            const SizedBox(width: 8),

            // Pílula Central Flutuante: Apenas o Contato (Avatar Sangrado Estilo Telegram + Nome + Telefone)
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white.withOpacity(0.16),
                          Colors.white.withOpacity(0.06),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withOpacity(0.20), blurRadius: 14, offset: const Offset(0, 4)),
                      ],
                    ),
                    child: GestureDetector(
                      onTap: _openContactInfoModal,
                      behavior: HitTestBehavior.opaque,
                      child: Row(
                        children: [
                          // Foto de Perfil / Avatar ocupando 100% da altura sem margem lateral
                          Container(
                            width: 44,
                            height: 44,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(0xFF2563EB),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: (contact.thumbnail != null && contact.thumbnail!.isNotEmpty)
                                ? CachedNetworkImage(
                                    imageUrl: contact.thumbnail!,
                                    fit: BoxFit.cover,
                                    width: 44,
                                    height: 44,
                                    placeholder: (_, __) => Center(
                                      child: Text(initials, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: Colors.white)),
                                    ),
                                    errorWidget: (_, __, ___) => Center(
                                      child: Text(initials, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: Colors.white)),
                                    ),
                                  )
                                : Center(
                                    child: Text(initials, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: Colors.white)),
                                  ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _currentContactName,
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (contact.phoneNumber != null && contact.phoneNumber!.isNotEmpty)
                                  Text(
                                    contact.phoneNumber!,
                                    style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8), height: 1.15),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),

            // Botão Circular 1: Finalizar / Reabrir Conversa
            _buildHeaderCircleButton(
              icon: Icon(
                _currentStatus == 'resolved' ? Icons.replay_rounded : Icons.check_circle_outline_rounded,
                color: _currentStatus == 'resolved' ? AppColors.warning : const Color(0xFF10B981),
                size: 21,
              ),
              border: Border.all(
                color: _currentStatus == 'resolved' ? AppColors.warning.withOpacity(0.4) : const Color(0xFF10B981).withOpacity(0.4),
                width: 1.0,
              ),
              onTap: _confirmToggleStatus,
              tooltip: _currentStatus == 'resolved' ? 'Reabrir Conversa' : 'Finalizar Atendimento',
            ),
            const SizedBox(width: 6),

            // Botão Circular 2: Três Pontinhos (Menu de Outras Opções: Atribuir Atendente & Informações)
            ClipOval(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white.withOpacity(0.18),
                          Colors.white.withOpacity(0.06),
                        ],
                      ),
                      border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withOpacity(0.20), blurRadius: 12, offset: const Offset(0, 3)),
                      ],
                    ),
                    child: IconButton(
                      icon: const Icon(Icons.more_vert_rounded, color: Colors.white, size: 21),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      tooltip: 'Mais opções',
                      onPressed: _openOptionsMenu,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 6),

        // Linha 2: Sub-pílula Flutuante Dedicada (Caixa de Entrada, Atendente Atribuído & Lembrete)
        Center(
          child: ValueListenableBuilder<List<Reminder>>(
            valueListenable: ReminderService.remindersNotifier,
            builder: (_, allReminders, __) {
              final contactReminders = allReminders
                  .where((r) => r.contactId == contact.id && !r.isCompleted)
                  .toList();
              final hasReminder = contactReminders.isNotEmpty;

              return ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3.5),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white.withOpacity(0.16),
                          Colors.white.withOpacity(0.06),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white.withOpacity(0.22), width: 0.9),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 8, offset: const Offset(0, 2)),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Chip da Caixa de Entrada
                        const Icon(Icons.inbox_outlined, size: 12, color: Color(0xFF34D399)),
                        const SizedBox(width: 4),
                        Text(
                          widget.conversation.inboxName ?? 'VESTIBULAR',
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF34D399)),
                        ),

                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: Text('•', style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                        ),

                        // Chip do Atendente
                        const Icon(Icons.person_outline_rounded, size: 12, color: Color(0xFFA78BFA)),
                        const SizedBox(width: 4),
                        Text(
                          _currentAssigneeName ?? 'Não atribuído',
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFFA78BFA)),
                        ),

                        // Rótulo de Lembrete (quando o contato possui lembretes associados)
                        if (hasReminder) ...[
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 6),
                            child: Text('•', style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                          ),
                          GestureDetector(
                            onTap: () => ContactRemindersSheet.show(context, contact),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.bookmark_rounded, size: 12, color: Color(0xFF38BDF8)),
                                const SizedBox(width: 3),
                                Text(
                                  contactReminders.length > 1
                                      ? 'Lembretes (${contactReminders.length})'
                                      : 'Lembrete',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF38BDF8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildWhatsAppSelectedHeader() {
    final count = _selectedMessageIds.length;
    final isSingle = count == 1;
    final firstMsg = _selectedMessage;

    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withOpacity(0.18),
                const Color(0xFF0F172A).withOpacity(0.48),
              ],
            ),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 20, offset: const Offset(0, 4)),
            ],
          ),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 21),
                onPressed: () => setState(() => _selectedMessageIds.clear()),
              ),
              Text(
                '$count selecionada${count > 1 ? 's' : ''}',
                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              if (isSingle && firstMsg != null)
                IconButton(
                  icon: const Icon(Icons.reply_rounded, color: Colors.white, size: 20),
                  tooltip: 'Responder',
                  onPressed: () => _startReply(firstMsg),
                ),
              IconButton(
                icon: const Icon(Icons.copy_rounded, color: Colors.white, size: 19),
                tooltip: 'Copiar',
                onPressed: () {
                  final list = _selectedMessagesList;
                  if (list.isEmpty) return;
                  if (list.length == 1) {
                    _copyMessage(list.first);
                  } else {
                    final combined = list.map((m) {
                      final sender = m.isOutgoing ? 'Você' : (m.senderName ?? 'Contato');
                      return '[$sender]: ${m.content}';
                    }).join('\n\n');
                    Clipboard.setData(ClipboardData(text: combined));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('${list.length} mensagens copiadas!'),
                        backgroundColor: const Color(0xFF10B981),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                    setState(() => _selectedMessageIds.clear());
                  }
                },
              ),
              IconButton(
                icon: const Icon(Icons.forward_rounded, color: Colors.white, size: 20),
                tooltip: 'Encaminhar',
                onPressed: () {
                  final list = _selectedMessagesList;
                  if (list.isEmpty) return;
                  final combined = list.map((m) => m.content).where((c) => c.isNotEmpty).join('\n\n');
                  _openForwardDialogWithContent(combined);
                },
              ),
              if (isSingle && firstMsg != null && firstMsg.isOutgoing)
                IconButton(
                  icon: const Icon(Icons.edit_rounded, color: Colors.white, size: 19),
                  tooltip: 'Editar',
                  onPressed: () => _startEdit(firstMsg),
                ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFEF4444), size: 20),
                tooltip: 'Excluir',
                onPressed: () {
                  final list = _selectedMessagesList;
                  if (list.isEmpty) return;
                  if (list.length == 1) {
                    _confirmDeleteMessage(list.first);
                  } else {
                    _confirmDeleteMultipleMessages(list);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _insertEmoji(String emoji) {
    final text = _messageController.text;
    final selection = _messageController.selection;
    if (selection.start >= 0 && selection.end >= 0) {
      final newText = text.replaceRange(selection.start, selection.end, emoji);
      _messageController.text = newText;
      _messageController.selection = TextSelection.collapsed(offset: selection.start + emoji.length);
    } else {
      _messageController.text = '$text$emoji';
      _messageController.selection = TextSelection.collapsed(offset: _messageController.text.length);
    }
  }

  Widget _buildToolbarButton(String label, VoidCallback onTap, {bool isBold = false, bool isItalic = false}) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), color: Colors.white.withOpacity(0.05)),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: const Color(0xFF38BDF8),
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w600,
            fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildEmojiCategoryTab(int index, String emojiIcon) {
    final isActive = _activeEmojiCategory == index;
    return GestureDetector(
      onTap: () => setState(() => _activeEmojiCategory = index),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: isActive ? const Color(0xFF38BDF8) : Colors.transparent, width: 2.2)),
        ),
        child: Text(emojiIcon, style: TextStyle(fontSize: 17, color: isActive ? Colors.white : Colors.white.withOpacity(0.5))),
      ),
    );
  }

  List<String> _getEmojisForCategory(int category) {
    switch (category) {
      case 0:
        return ['😀', '😃', '😄', '😁', '😆', '😅', '😂', '🤣', '😊', '😇', '🙂', '🙃', '😉', '😌', '😍', '🥰', '😘', '😗', '😙', '😚', '😋', '😛', '😝', '😜', '🤪', '🤨', '🧐', '🤓', '😎', '🤩', '🥳', '😏', '😒', '😞', '😔', '😟', '😕', '🙁', '☹️', '😣', '😖', '😫', '😩', '🥺', '😢', '😭', '😤', '😠', '😡', '🤬', '🤯', '😳', '🥵', '🥶', '😱', '😨', '😰', '😥', '😓', '🤗', '🤔', '🤭', '🤫', '🤥', '😶', '😐', '😑', '😬', '🙄', '😯', '😦', '😧', '😮', '😲', '🥱', '😴', '🤤', '😪', '😵', '🤐', '🥴', '🤢', '🤮', '🤧', '😷', '🤒', '🤕'];
      case 1:
        return ['👍', '👎', '👌', '✌️', '🤞', '🤟', '🤘', '🤙', '👈', '👉', '👆', '🖕', '👇', '☝️', '✋', '🤚', '🖐️', '🖖', '👋', '🤙', '💪', '🦾', '🖕', '✍️', '🙏', '🤝', '👏', '🙌', '👐', '🤲', '🤜', '🤛', '✊', '👊'];
      case 2:
        return ['❤️', '🧡', '💛', '💚', '💙', '💜', '🖤', '🤍', '🤎', '💔', '❣️', '💕', '💞', '💓', '💗', '💖', '💘', '💝', '💟', '☮️', '✝️', '☪️', '🕉️', '☸️', '✡️', '🔯', '🕎', '☯️', '☦️', '🛐', '⛎', '♈', '♉', '♊', '♋', '♌', '♍', '♎', '♏', '♐', '♑', '♒', '♓', '🆔', '⚛️', '🉑', '☢️', '☣️', '📴', '📳', '🈶', '🈚', '🈸', '🈺', '🈷️', '✴️', '❇️', '✳️', '‼️', '⁉️', '❓', '❔', '❕', '❗'];
      case 3:
        return ['🐶', '🐱', '🐭', '🐹', '🐰', '🦊', '🐻', '🐼', '🐨', '🐯', '🦁', '🐮', '🐷', '🐽', '🐸', '🐵', '🙈', '🙉', '🙊', '🐒', '🐔', '🐧', '🐦', '🐤', '🐣', '🐥', '🦆', '🦅', '🦉', '🦇', '🐺', '🐗', '🐴', '🦄', '🐝', '🐛', '🦋', '🐌', '🐞', '🐜', '🦟', '🦗', '🕷️', '🕸️', '🦂', '🐢', '🐍', '🦎', '🦖', '🦕', '🐙', '🦑', '🦐', '🦞', '🦀', '🐡', '🐠', '🐟', '🐬', '🐳', '🐋', '🦈', '🐊'];
      case 4:
        return ['🍏', '🍎', '🍐', '🍊', '🍋', '🍌', '🍉', '🍇', '🍓', '🍈', '🍒', '🍑', '🥭', '🍍', '🥥', '🥝', '🍅', '🍆', '🥑', '🥦', '🥬', '🥒', '🌶️', '🌽', '🥕', '🧄', '🧅', '🥔', '🍠', '🥐', '🥯', '🍞', '🥖', '🥨', '🧀', '🥚', '🍳', '🧈', '🥞', '🧇', '🥓', '🥩', '🍗', '🍖', '🦴', '🌭', '🍔', '🍟', '🍕', '🥪', '🥙', '🧆', '🌮', '🌯', '🥗', '🥘', '🥫', '🍝', '🍜', '🍲', '🍛', '🍣', '🍱', '🥟', '🦪', '🍤', '🍙', '🍚', '🍘', '🍥', '🥠', '🥮', '🍢', '🍡', '🍧', '🍨', '🍦', '🥧', '🧁', '🍰', '🎂', '🍮', '🍭', '🍬', '🍫', '🍿', '🍩', '🍪', '🌰', '🥜', '🍯'];
      case 5:
      default:
        return ['💡', '🔦', '🏮', '🪔', '📱', '📲', '💻', '⌨️', '🖥️', '🖨️', '🖱️', '🕹️', '💽', '💾', '💿', '📀', '📼', '📷', '📸', '📹', '🎥', '📽️', '🎞️', '📞', '☎️', '📟', '📠', '📺', '📻', '🎙️', '🎚️', '🎛️', '⏱️', '⏲️', '⏰', '🕰️', '⌛', '⏳', '📡', '🔋', '🔌', '💎', '🔑', '🗝️', '🚪', '🪑', '🛋️', '🛏️', '🛌', '🛍️', '🛒', '🎁', '🎈', '🎏', '🎀', '🪄', '🪅', '🎊', '🎉', '🎎', '🏮', '🎐', '🧧', '✉️', '📩', '📨', '📧', '💌', '📮', '📦', '🏷️', '📄', '📃', '📑', '📊', '📈', '📉', '📜', '📁', '📂', '🗂️', '📅', '📆', '🗓️', '📇', '🗃️', '🗳️', '🗄️', '📋', '📌', '📍', '📎', '🖇️', '📏', '📐', '✂️', '🗃️', '🔒', '🔓', '🔏', '🔐'];
    }
  }

  // Renderiza texto com menções e links clicáveis + Cartão de Prévia
  Widget _buildMessageContentText(String content, {bool isPrivate = false}) {
    final linkRegex = RegExp(r'(https?://[^\s]+)', caseSensitive: false);
    final mentionRegex = RegExp(r'\[@?([^\]]+)\]\(mention://[^\)]+\)');

    final urlMatches = linkRegex.allMatches(content);
    String? firstUrl;
    if (urlMatches.isNotEmpty) {
      firstUrl = urlMatches.first.group(0);
      if (firstUrl != null && (firstUrl.endsWith('.') || firstUrl.endsWith(')'))) {
        firstUrl = firstUrl.substring(0, firstUrl.length - 1);
      }
    }

    final tokenRegex = RegExp(r'(\[@?[^\]]+\]\(mention://[^\)]+\)|https?://[^\s]+)');
    final matches = tokenRegex.allMatches(content);

    Widget textWidget;
    if (matches.isEmpty) {
      textWidget = Text(content, style: const TextStyle(fontSize: 13, color: Colors.white, height: 1.35));
    } else {
      final spans = <InlineSpan>[];
      int lastEnd = 0;

      for (final match in matches) {
        if (match.start > lastEnd) {
          spans.add(TextSpan(text: content.substring(lastEnd, match.start)));
        }

        final matchedText = match.group(0)!;
        if (matchedText.startsWith('http://') || matchedText.startsWith('https://')) {
          var cleanUrl = matchedText;
          if (cleanUrl.endsWith('.') || cleanUrl.endsWith(')')) {
            cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
          }
          spans.add(
            TextSpan(
              text: matchedText,
              style: const TextStyle(
                color: Color(0xFF67E8F9),
                decoration: TextDecoration.underline,
                decorationColor: Color(0xFF67E8F9),
                fontWeight: FontWeight.w600,
              ),
              recognizer: TapGestureRecognizer()
                ..onTap = () async {
                  try {
                    final uri = Uri.parse(cleanUrl);
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  } catch (_) {}
                },
            ),
          );
        } else {
          final mentionMatch = mentionRegex.firstMatch(matchedText);
          final agentName = mentionMatch?.group(1) ?? 'Agente';

          // Cores adaptativas: no balão de mensagem privada utiliza tons roxos/violetas em total harmonia
          final Color badgeBg = isPrivate
              ? const Color(0xFF4C1D95).withOpacity(0.55)
              : const Color(0xFF1E293B);
          final Color badgeBorder = isPrivate
              ? const Color(0xFFC084FC).withOpacity(0.65)
              : const Color(0xFF38BDF8).withOpacity(0.4);
          final Color badgeColor = isPrivate ? const Color(0xFFE9D5FF) : const Color(0xFF38BDF8);

          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 2),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: badgeBorder, width: 0.8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.alternate_email_rounded, size: 11, color: badgeColor),
                    const SizedBox(width: 2),
                    Text(agentName, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: badgeColor)),
                  ],
                ),
              ),
            ),
          );
        }

        lastEnd = match.end;
      }

      if (lastEnd < content.length) {
        spans.add(TextSpan(text: content.substring(lastEnd)));
      }

      textWidget = Text.rich(TextSpan(children: spans, style: const TextStyle(fontSize: 13, color: Colors.white, height: 1.35)));
    }

    if (firstUrl != null) {
      final ytId = _extractYouTubeId(firstUrl);
      if (ytId != null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            textWidget,
            const SizedBox(height: 6),
            _buildYouTubePreviewCard(firstUrl, ytId),
          ],
        );
      }

      String domain = '';
      try {
        final parsed = Uri.parse(firstUrl);
        domain = parsed.host;
      } catch (_) {
        domain = 'link';
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          textWidget,
          const SizedBox(height: 6),
          GestureDetector(
            onTap: () async {
              try {
                final uri = Uri.parse(firstUrl!);
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              } catch (_) {}
            },
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.25),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF38BDF8).withOpacity(0.18),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.link_rounded, color: Color(0xFF38BDF8), size: 18),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          domain,
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.white),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          firstUrl,
                          style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.open_in_new_rounded, size: 14, color: Color(0xFF38BDF8)),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return textWidget;
  }

  String? _extractYouTubeId(String url) {
    try {
      final uri = Uri.parse(url);
      if (uri.host.contains('youtu.be')) {
        final segs = uri.pathSegments;
        if (segs.isNotEmpty && segs.first.isNotEmpty) {
          return segs.first;
        }
      }
      if (uri.host.contains('youtube.com')) {
        if (uri.path.contains('/shorts/')) {
          final segs = uri.pathSegments;
          final idx = segs.indexOf('shorts');
          if (idx != -1 && idx + 1 < segs.length) {
            return segs[idx + 1];
          }
        }
        return uri.queryParameters['v'];
      }
    } catch (_) {}
    return null;
  }

  Widget _buildYouTubePreviewCard(String url, String videoId) {
    final thumbUrl = 'https://img.youtube.com/vi/$videoId/hqdefault.jpg';

    return GestureDetector(
      onTap: () async {
        try {
          final uri = Uri.parse(url);
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {}
      },
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        margin: const EdgeInsets.only(top: 4, bottom: 2),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.4), width: 1.0),
          boxShadow: const [
            BoxShadow(color: Color(0x33000000), blurRadius: 6, offset: Offset(0, 2)),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                CachedNetworkImage(
                  imageUrl: thumbUrl,
                  height: 140,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => Container(
                    height: 140,
                    color: const Color(0xFF1E293B),
                    child: const Center(
                      child: CircularProgressIndicator(color: Color(0xFFEF4444), strokeWidth: 2),
                    ),
                  ),
                  errorWidget: (_, __, ___) => Container(
                    height: 140,
                    color: const Color(0xFF1E293B),
                    child: const Center(
                      child: Icon(Icons.videocam_off_rounded, color: Color(0xFF64748B), size: 28),
                    ),
                  ),
                ),
                // Botão Play Estilizado Vermelho
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444).withOpacity(0.92),
                    shape: BoxShape.circle,
                    boxShadow: const [
                      BoxShadow(color: Color(0x66000000), blurRadius: 8, offset: Offset(0, 2)),
                    ],
                  ),
                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 28),
                ),
                // Badge YouTube canto superior esquerdo
                Positioned(
                  top: 6,
                  left: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.75),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.smart_display_rounded, size: 12, color: Color(0xFFEF4444)),
                        SizedBox(width: 4),
                        Text(
                          'YouTube',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  const Icon(Icons.play_circle_outline_rounded, size: 14, color: Color(0xFFEF4444)),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'Assistir vídeo no YouTube',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.open_in_new_rounded, size: 12, color: Color(0xFF94A3B8)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAgentMentionPicker() {
    final filtered = _inboxAgents.where((a) {
      final name = (a['name']?.toString() ?? '').toLowerCase();
      final email = (a['email']?.toString() ?? '').toLowerCase();
      return name.contains(_mentionQuery) || email.contains(_mentionQuery);
    }).toList();

    if (filtered.isEmpty) return const SizedBox.shrink();

    final pickerBorder = _isPrivateMode ? const Color(0xFF8B5CF6) : const Color(0xFF38BDF8);
    final mentionColor = _isPrivateMode ? const Color(0xFFC084FC) : const Color(0xFF38BDF8);
    final avatarBg = _isPrivateMode ? const Color(0xFF7C3AED) : const Color(0xFF2563EB);

    return Container(
      constraints: const BoxConstraints(maxHeight: 180),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        border: Border(
          top: BorderSide(color: pickerBorder, width: 1.2),
          bottom: BorderSide(color: pickerBorder.withOpacity(0.3), width: 0.8),
        ),
        boxShadow: const [
          BoxShadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, -3)),
        ],
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: filtered.length,
        separatorBuilder: (_, __) => Divider(height: 1, color: pickerBorder.withOpacity(0.15)),
        itemBuilder: (ctx, idx) {
          final agent = filtered[idx];
          final name = agent['name']?.toString() ?? 'Atendente';
          final email = agent['email']?.toString() ?? '';
          final role = agent['role']?.toString() ?? '';

          return ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            leading: CircleAvatar(
              radius: 14,
              backgroundColor: avatarBg,
              child: Text(
                name.isNotEmpty ? name[0].toUpperCase() : '@',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ),
            title: Row(
              children: [
                Text(
                  '@$name',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: mentionColor),
                ),
                if (role.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      role,
                      style: const TextStyle(fontSize: 9.5, color: Color(0xFF94A3B8)),
                    ),
                  ),
                ],
              ],
            ),
            subtitle: email.isNotEmpty
                ? Text(email, style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)))
                : null,
            onTap: () => _insertAgentMention(agent),
          );
        },
      ),
    );
  }

  // Balão de Mensagem com Swipe-to-reply estilo WhatsApp, Long-press, Espaçamento de Reações e Cores
  bool _isValidHttpUrl(String? url) {
    if (url == null || url.trim().isEmpty) return false;
    final u = url.trim().toLowerCase();
    return u.startsWith('http://') || u.startsWith('https://');
  }

  Widget _buildMediaFallback(String label) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.broken_image_rounded, size: 18, color: Color(0xFF94A3B8)),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
        ],
      ),
    );
  }

  Future<void> _openOrDownloadDocument(String url, String filename) async {
    if (url.isEmpty) return;
    try {
      final uri = Uri.parse(url);
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Não foi possível abrir o documento.')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao abrir documento: $e')),
        );
      }
    }
  }

  Widget _buildMediaFileCard(Attachment att) {
    String filename = 'Documento';
    String ext = 'DOC';
    if (att.dataUrl.isNotEmpty) {
      try {
        filename = att.dataUrl.split('/').last.split('?').first;
        if (filename.contains('.')) {
          ext = filename.split('.').last.toUpperCase();
        }
      } catch (_) {}
    }

    Color badgeColor = const Color(0xFF2563EB);
    IconData fileIcon = Icons.insert_drive_file_rounded;
    if (ext == 'PDF') {
      badgeColor = const Color(0xFFEF4444);
      fileIcon = Icons.picture_as_pdf_rounded;
    } else if (['XLS', 'XLSX', 'CSV'].contains(ext)) {
      badgeColor = const Color(0xFF10B981);
      fileIcon = Icons.table_chart_rounded;
    } else if (['DOC', 'DOCX'].contains(ext)) {
      badgeColor = const Color(0xFF3B82F6);
      fileIcon = Icons.description_rounded;
    }

    return GestureDetector(
      onTap: () => _openOrDownloadDocument(att.dataUrl, filename),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF131D31),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF334155)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: badgeColor.withOpacity(0.18),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(fileIcon, size: 20, color: badgeColor),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    filename,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Toque para baixar / abrir ($ext)',
                    style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
              ),
              child: const Icon(Icons.download_rounded, size: 16, color: Color(0xFF38BDF8)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFallbackMessageBubble(Message msg) {
    if (msg.isActivity) {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFF131D31),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF1E293B)),
          ),
          child: Text(msg.content, style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
        ),
      );
    }
    final isOut = msg.isOutgoing;
    final timeStr = DateFormat('HH:mm').format(msg.createdAt);
    return Align(
      alignment: isOut ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
        decoration: BoxDecoration(
          color: isOut ? const Color(0xFF255784) : const Color(0xFF131B2E),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isOut ? Colors.white.withOpacity(0.20) : Colors.white.withOpacity(0.10)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isOut && msg.senderName != null) ...[
              Text(
                msg.senderName!,
                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF93C5FD)),
              ),
              const SizedBox(height: 2),
            ],
            Text(
              msg.content.isNotEmpty ? msg.content : (msg.isAudio ? '🎤 Mensagem de áudio' : (msg.attachments.isNotEmpty ? '📎 Anexo' : '')),
              style: const TextStyle(fontSize: 13, color: Colors.white),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(timeStr, style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8))),
                if (isOut) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.done_all_rounded, size: 14, color: Color(0xFF38BDF8)),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageBubble(Message msg) {
    try {
      return _buildSafeMessageBubble(msg);
    } catch (_) {
      return _buildFallbackMessageBubble(msg);
    }
  }

  void _playNextSequentialAudio(Message currentMsg, [String? currentAudioUrl]) {
    final currentIdx = _messages.indexWhere((m) => m.id == currentMsg.id);
    if (currentIdx < 0) return;

    // 1. Procura se há outro áudio na mesma mensagem após o atual
    if (currentAudioUrl != null) {
      bool foundCurrent = false;
      for (final att in currentMsg.attachments) {
        if (foundCurrent) {
          if ((att.fileType == 'audio' ||
                  att.dataUrl.contains('.ogg') ||
                  att.dataUrl.contains('.mp3') ||
                  att.dataUrl.contains('.wav') ||
                  att.dataUrl.contains('.m4a')) &&
              _isValidHttpUrl(att.dataUrl)) {
            setState(() => _playingAudioUrl = att.dataUrl);
            return;
          }
        }
        if (att.dataUrl == currentAudioUrl) {
          foundCurrent = true;
        }
      }
    }

    // 2. Procura nas mensagens seguintes cronologicamente
    for (int i = currentIdx + 1; i < _messages.length; i++) {
      final nextMsg = _messages[i];
      for (final att in nextMsg.attachments) {
        if (att.fileType == 'audio' ||
            att.dataUrl.contains('.ogg') ||
            att.dataUrl.contains('.mp3') ||
            att.dataUrl.contains('.wav') ||
            att.dataUrl.contains('.m4a')) {
          if (_isValidHttpUrl(att.dataUrl)) {
            setState(() {
              _playingAudioUrl = att.dataUrl;
            });
            return;
          }
        }
      }
    }
    setState(() {
      _playingAudioUrl = null;
    });
  }

  Widget _buildSafeMessageBubble(Message msg) {
    if (msg.isActivity) {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFF131D31),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF1E293B)),
          ),
          child: Text(msg.content, style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
        ),
      );
    }

    final isOut = msg.isOutgoing;
    final isPrivate = msg.isPrivate;
    final isBot = msg.isBot;
    final senderId = msg.senderId;
    final isMe = isOut && (senderId == _currentUserId || (_currentUserId == null && senderId != null));
    final timeStr = DateFormat('HH:mm').format(msg.createdAt);

    LinearGradient bubbleGradient;
    Border border;

    if (isPrivate) {
      bubbleGradient = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF332570), Color(0xFF1B144D)],
      );
      border = Border.all(color: const Color(0xFF8B5CF6).withOpacity(0.6), width: 1.2);
    } else if (isBot) {
      final isClosingOrCsat = msg.content.toLowerCase().contains('finalizado') ||
          msg.content.toLowerCase().contains('protocolo') ||
          msg.content.toLowerCase().contains('resolvid');
      if (isClosingOrCsat) {
        bubbleGradient = const LinearGradient(colors: [Color(0xFF0E4E68), Color(0xFF155E75)]);
        border = Border.all(color: const Color(0xFF06B6D4).withOpacity(0.5));
      } else {
        bubbleGradient = const LinearGradient(colors: [Color(0xFF0F2744), Color(0xFF1E3A5F)]);
        border = Border.all(color: const Color(0xFF38BDF8).withOpacity(0.35));
      }
    } else if (isOut) {
      if (isMe) {
        bubbleGradient = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF255784), Color(0xFF3A75A4)],
        );
        border = Border.all(color: Colors.white.withOpacity(0.22), width: 1.0);
      } else {
        final colorIndex = (senderId ?? 0).abs() % 4;
        switch (colorIndex) {
          case 0:
            bubbleGradient = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1E3A8A), Color(0xFF1D4ED8)],
            );
            break;
          case 1:
            bubbleGradient = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF172554), Color(0xFF1E3A8A)],
            );
            break;
          case 2:
            bubbleGradient = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1E40AF), Color(0xFF2563EB)],
            );
            break;
          case 3:
          default:
            bubbleGradient = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0F172A), Color(0xFF1E3A8A)],
            );
            break;
        }
        border = Border.all(color: Colors.white.withOpacity(0.18), width: 1.0);
      }
    } else {
      bubbleGradient = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF131B2E), Color(0xFF182238)],
      );
      border = Border.all(color: Colors.white.withOpacity(0.10), width: 1.0);
    }

    final isHighlighted = _highlightedMessageId == msg.id;
    final isSelected = _selectedMessageIds.contains(msg.id);
    final inSelectionMode = _selectedMessageIds.isNotEmpty;
    final parentMsg = msg.parentId != null ? _findMessageById(msg.parentId!) : null;

    // Espaçamento extra abaixo do balão quando houver reações para que o badge não fique por cima
    final bottomMargin = msg.reactions.isNotEmpty ? 14.0 : 3.0;

    return _SwipeToReplyWrapper(
      onReply: inSelectionMode ? () {} : () => _startReply(msg),
      child: GestureDetector(
        onTap: () {
          if (inSelectionMode) {
            _toggleMessageSelection(msg);
          }
        },
        onLongPress: () {
          HapticFeedback.mediumImpact();
          _toggleMessageSelection(msg);
        },
        behavior: HitTestBehavior.opaque,
        child: Container(
          margin: EdgeInsets.only(top: 3, bottom: bottomMargin),
          padding: isSelected
              ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4)
              : (isHighlighted ? const EdgeInsets.all(4) : EdgeInsets.zero),
          decoration: isSelected
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: const Color(0xFF38BDF8).withOpacity(0.18),
                  border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.60), width: 1.2),
                )
              : (isHighlighted
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFC084FC), width: 2.0),
                      color: const Color(0xFFC084FC).withOpacity(0.22),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFC084FC).withOpacity(0.60),
                          blurRadius: 18,
                          spreadRadius: 2,
                        ),
                      ],
                    )
                  : null),
          child: Row(
            mainAxisAlignment: (isOut || isPrivate) ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (inSelectionMode) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 8, bottom: 6),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected ? const Color(0xFF38BDF8) : Colors.white.withOpacity(0.10),
                      border: Border.all(
                        color: isSelected ? const Color(0xFF38BDF8) : Colors.white.withOpacity(0.40),
                        width: 1.8,
                      ),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, size: 14, color: Colors.white)
                        : null,
                  ),
                ),
              ],
              if (isBot && !isOut) ...[
                CircleAvatar(
                  radius: 13,
                  backgroundColor: const Color(0xFF0F2744),
                  child: const Icon(Icons.smart_toy_rounded, size: 15, color: Color(0xFF38BDF8)),
                ),
                const SizedBox(width: 6),
              ],

              Flexible(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        gradient: bubbleGradient,
                        borderRadius: BorderRadius.only(
                          topLeft: const Radius.circular(14),
                          topRight: const Radius.circular(14),
                          bottomLeft: Radius.circular((isOut || isPrivate) ? 14 : 4),
                          bottomRight: Radius.circular((isOut || isPrivate) ? 4 : 14),
                        ),
                        border: border,
                        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 1))],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (isOut && !isMe && !isPrivate && msg.senderName != null) ...[
                            Text(
                              msg.senderName!,
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF93C5FD)),
                            ),
                            const SizedBox(height: 3),
                          ],

                          if (parentMsg != null)
                            GestureDetector(
                              onTap: () => _scrollToMessage(parentMsg.id),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black.withOpacity(0.22),
                                  borderRadius: BorderRadius.circular(6),
                                  border: const Border(left: BorderSide(color: Color(0xFF38BDF8), width: 3)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      parentMsg.senderName ?? (parentMsg.isIncoming ? 'Contato' : 'Você'),
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF67E8F9)),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      parentMsg.content.isNotEmpty ? parentMsg.content : (parentMsg.isAudio ? '🎤 Áudio' : '📎 Mídia'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 10.5, color: Color(0xFFCBD5E1)),
                                    ),
                                  ],
                                ),
                              ),
                            ),

                          if (msg.attachments.isNotEmpty) ...[
                            for (final att in msg.attachments) ...[
                              if (att.fileType == 'audio' || att.dataUrl.contains('.ogg') || att.dataUrl.contains('.mp3') || att.dataUrl.contains('.wav') || att.dataUrl.contains('.m4a'))
                                _isValidHttpUrl(att.dataUrl)
                                    ? AudioPlayerWidget(
                                        audioUrl: att.dataUrl,
                                        isOutgoing: isOut,
                                        autoPlay: _playingAudioUrl == att.dataUrl,
                                        onPlay: () {
                                          if (_playingAudioUrl != att.dataUrl) {
                                            setState(() => _playingAudioUrl = att.dataUrl);
                                          }
                                        },
                                        onCompleted: () => _playNextSequentialAudio(msg, att.dataUrl),
                                      )
                                    : _buildMediaFileCard(att)
                              else if (att.fileType == 'video' || att.dataUrl.contains('.mp4') || att.dataUrl.contains('.mov') || att.dataUrl.contains('.mkv') || att.dataUrl.contains('.avi') || att.dataUrl.contains('.webm'))
                                _isValidHttpUrl(att.dataUrl)
                                    ? VideoPlayerWidget(videoUrl: att.dataUrl, isOutgoing: isOut)
                                    : _buildMediaFileCard(att)
                              else if (att.fileType == 'image' || att.dataUrl.contains('.png') || att.dataUrl.contains('.jpg') || att.dataUrl.contains('.jpeg') || att.dataUrl.contains('.webp'))
                                _isValidHttpUrl(att.dataUrl)
                                    ? GestureDetector(
                                        onTap: () {
                                          final chatImages = _messages
                                              .expand((m) => m.attachments)
                                              .where((a) => a.fileType == 'image' || a.dataUrl.contains('.png') || a.dataUrl.contains('.jpg') || a.dataUrl.contains('.jpeg') || a.dataUrl.contains('.webp'))
                                              .map((a) => a.dataUrl)
                                              .toList();
                                          final idx = chatImages.indexOf(att.dataUrl);
                                          MediaViewerDialog.show(
                                            context,
                                            mediaUrls: chatImages.isNotEmpty ? chatImages : [att.dataUrl],
                                            initialIndex: idx >= 0 ? idx : 0,
                                            title: 'Imagem',
                                          );
                                        },
                                        child: Container(
                                          margin: const EdgeInsets.only(bottom: 6),
                                          clipBehavior: Clip.antiAlias,
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(color: Colors.white.withOpacity(0.1)),
                                          ),
                                          child: CachedNetworkImage(
                                            imageUrl: att.dataUrl,
                                            fit: BoxFit.cover,
                                            width: double.infinity,
                                            height: 180,
                                            placeholder: (_, __) => Container(
                                              height: 180,
                                              color: const Color(0xFF1E293B),
                                              child: const Center(
                                                child: SizedBox(
                                                  width: 24,
                                                  height: 24,
                                                  child: CircularProgressIndicator(color: Color(0xFF38BDF8), strokeWidth: 2),
                                                ),
                                              ),
                                            ),
                                            errorWidget: (_, __, ___) => _buildMediaFallback('Imagem não disponível'),
                                          ),
                                        ),
                                      )
                                    : _buildMediaFileCard(att)
                              else
                                _buildMediaFileCard(att),
                            ],
                          ],

                          if (msg.content.isNotEmpty)
                            _buildMessageContentText(msg.content, isPrivate: isPrivate),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Text(timeStr, style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8))),
                              if (isPrivate) ...[
                                const SizedBox(width: 4),
                                const Icon(Icons.lock_rounded, size: 12, color: Color(0xFFC084FC)),
                              ] else if (isOut) ...[
                                const SizedBox(width: 4),
                                const Icon(Icons.done_all_rounded, size: 14, color: Color(0xFF38BDF8)),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),

                    // Badge de Reações Emojis no rodapé do balão
                    if (msg.reactions.isNotEmpty)
                      Positioned(
                        bottom: -10,
                        right: (isOut || isPrivate) ? 6 : null,
                        left: (isOut || isPrivate) ? null : 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF334155), width: 0.8),
                            boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 4, offset: Offset(0, 2))],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final r in msg.reactions.take(3))
                                Text(r.emoji, style: const TextStyle(fontSize: 12)),
                              if (msg.reactions.length > 1) ...[
                                const SizedBox(width: 3),
                                Text(
                                  '${msg.reactions.length}',
                                  style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8), fontWeight: FontWeight.bold),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              if (isOut || isPrivate) ...[
                const SizedBox(width: 6),
                ClipOval(
                  child: Container(
                    width: 26,
                    height: 26,
                    color: const Color(0xFF255784),
                    child: Builder(
                      builder: (context) {
                        final avatarUrl = _isValidHttpUrl(msg.senderAvatar)
                            ? msg.senderAvatar
                            : (isMe && _isValidHttpUrl(_currentUserAvatar) ? _currentUserAvatar : null);

                        if (avatarUrl != null) {
                          return CachedNetworkImage(
                            imageUrl: avatarUrl,
                            width: 26,
                            height: 26,
                            fit: BoxFit.cover,
                            placeholder: (_, __) => const Center(
                              child: SizedBox(
                                width: 10,
                                height: 10,
                                child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white),
                              ),
                            ),
                            errorWidget: (_, __, ___) => Center(
                              child: Text(
                                _getInitials(msg.senderName ?? (isMe ? 'Você' : 'Agente')),
                                style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white),
                              ),
                            ),
                          );
                        }
                        return Center(
                          child: Text(
                            _getInitials(msg.senderName ?? (isMe ? 'Você' : 'Agente')),
                            style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Swipe to Reply estilo WhatsApp com deslocamento limitado (~35px) e retorno com mola
class _SwipeToReplyWrapper extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;

  const _SwipeToReplyWrapper({required this.child, required this.onReply});

  @override
  State<_SwipeToReplyWrapper> createState() => _SwipeToReplyWrapperState();
}

class _SwipeToReplyWrapperState extends State<_SwipeToReplyWrapper> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;
  double _dragOffset = 0.0;
  bool _hasTriggered = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));
    _animation = Tween<double>(begin: 0.0, end: 0.0).animate(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (details.primaryDelta! > 0 || _dragOffset > 0) {
      setState(() {
        _dragOffset = (_dragOffset + details.primaryDelta!).clamp(0.0, 55.0);
        if (_dragOffset >= 45.0 && !_hasTriggered) {
          _hasTriggered = true;
          HapticFeedback.mediumImpact();
          widget.onReply();
        }
      });
    }
  }

  void _handleDragEnd(DragEndDetails details) {
    _animation = Tween<double>(begin: _dragOffset, end: 0.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOut),
    )..addListener(() {
        setState(() => _dragOffset = _animation.value);
      });
    _controller.forward(from: 0.0);
    _hasTriggered = false;
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_dragOffset / 45.0).clamp(0.0, 1.0);

    return GestureDetector(
      onHorizontalDragUpdate: _handleDragUpdate,
      onHorizontalDragEnd: _handleDragEnd,
      onHorizontalDragCancel: () => _handleDragEnd(DragEndDetails()),
      behavior: HitTestBehavior.translucent,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (_dragOffset > 0)
            Positioned(
              left: 4,
              child: Opacity(
                opacity: progress,
                child: Transform.scale(
                  scale: 0.6 + (0.4 * progress),
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: const BoxDecoration(
                      color: Color(0xFF2563EB),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.reply_rounded, color: Colors.white, size: 16),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_dragOffset, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

/// Diálogo para atribuir um atendente
class _AssignAgentDialog extends StatefulWidget {
  final int accountId;
  final int inboxId;
  final int conversationId;
  final int? currentAssigneeId;
  final Function(int? agentId, String? agentName) onAssigned;

  const _AssignAgentDialog({
    required this.accountId,
    required this.inboxId,
    required this.conversationId,
    required this.currentAssigneeId,
    required this.onAssigned,
  });

  @override
  State<_AssignAgentDialog> createState() => _AssignAgentDialogState();
}

class _AssignAgentDialogState extends State<_AssignAgentDialog> {
  List<Map<String, dynamic>> _agents = [];
  bool _isLoading = true;
  int? _selectedId;
  String? _selectedName;

  @override
  void initState() {
    super.initState();
    _selectedId = widget.currentAssigneeId;
    _loadAgents();
  }

  Future<void> _loadAgents() async {
    final list = await ChatwootService.getInboxAgents(
      accountId: widget.accountId,
      inboxId: widget.inboxId,
    );
    if (mounted) {
      setState(() {
        _agents = list;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withOpacity(0.18),
                  const Color(0xFF0F172A).withOpacity(0.48),
                ],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
              boxShadow: [
                BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 24, offset: const Offset(0, 6)),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                  child: Row(
                    children: const [
                      Icon(Icons.person_add_alt_1_rounded, color: Colors.white, size: 20),
                      SizedBox(width: 8),
                      Text('Atribuir Conversa', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
                Divider(height: 1, color: Colors.white.withOpacity(0.10)),
                Flexible(
                  child: SizedBox(
                    width: double.maxFinite,
                    child: _isLoading
                        ? const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator(color: Colors.white)))
                        : _agents.isEmpty
                            ? Padding(padding: const EdgeInsets.all(16), child: Text('Nenhum atendente disponível.', style: TextStyle(color: Colors.white.withOpacity(0.70))))
                            : ListView.builder(
                                shrinkWrap: true,
                                itemCount: _agents.length + 1,
                                itemBuilder: (ctx, idx) {
                                  if (idx == 0) {
                                    return RadioListTile<int?>(
                                      value: null,
                                      groupValue: _selectedId,
                                      title: Text('Não atribuído', style: TextStyle(color: Colors.white.withOpacity(0.70), fontSize: 13)),
                                      activeColor: Colors.white,
                                      onChanged: (val) => setState(() {
                                        _selectedId = null;
                                        _selectedName = null;
                                      }),
                                    );
                                  }
                                  final agent = _agents[idx - 1];
                                  final agentId = agent['id'] is int ? agent['id'] as int : int.tryParse(agent['id'].toString());
                                  final agentName = agent['name'] as String? ?? 'Atendente';

                                  return RadioListTile<int?>(
                                    value: agentId,
                                    groupValue: _selectedId,
                                    title: Text(agentName, style: const TextStyle(color: Colors.white, fontSize: 13.5)),
                                    activeColor: Colors.white,
                                    onChanged: (val) => setState(() {
                                      _selectedId = agentId;
                                      _selectedName = agentName;
                                    }),
                                  );
                                },
                              ),
                  ),
                ),
                Divider(height: 1, color: Colors.white.withOpacity(0.10)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancelar', style: TextStyle(color: Colors.white.withOpacity(0.70)))),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF255784),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        ),
                        onPressed: () async {
                          final ok = await ChatwootService.assignConversation(
                            accountId: widget.accountId,
                            conversationId: widget.conversationId,
                            assigneeId: _selectedId,
                          );
                          if (ok) {
                            widget.onAssigned(_selectedId, _selectedName);
                            if (mounted) Navigator.pop(context);
                          }
                        },
                        child: const Text('Confirmar'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Modal para Encaminhar Mensagem para Outra Conversa
class _ForwardMessageModal extends StatefulWidget {
  final int accountId;
  final int currentConversationId;
  final String messageContent;

  const _ForwardMessageModal({
    required this.accountId,
    required this.currentConversationId,
    required this.messageContent,
  });

  @override
  State<_ForwardMessageModal> createState() => _ForwardMessageModalState();
}

class _ForwardMessageModalState extends State<_ForwardMessageModal> {
  List<Conversation> _conversations = [];
  Map<int, String> _inboxMap = {};
  int? _selectedInboxId;
  bool _isLoading = true;
  String _filter = '';

  Color _getInboxColor(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('vestibular')) return const Color(0xFF10B981); // Verde esmeralda
    if (lower.contains('cgti')) return const Color(0xFF818CF8); // Indigo/Roxo
    if (lower.contains('whats') || lower.contains('wpp')) return const Color(0xFF22C55E); // Verde WhatsApp
    if (lower.contains('suporte') || lower.contains('atend')) return const Color(0xFF38BDF8); // Azul celeste
    if (lower.contains('secretaria')) return const Color(0xFFF59E0B); // Âmbar
    final colors = [
      const Color(0xFF10B981),
      const Color(0xFF38BDF8),
      const Color(0xFF818CF8),
      const Color(0xFFF59E0B),
      const Color(0xFFEC4899),
      const Color(0xFF14B8A6),
    ];
    return colors[name.hashCode.abs() % colors.length];
  }

  bool get _hasMultipleInboxes {
    final inboxIdsWithConvs = <int>{};
    for (final c in _conversations) {
      if (c.inboxId != null) inboxIdsWithConvs.add(c.inboxId!);
    }
    return inboxIdsWithConvs.length > 1;
  }

  @override
  void initState() {
    super.initState();
    _loadConversations();
  }

  Future<void> _loadConversations() async {
    try {
      final inboxesFuture = ChatwootService.getInboxes(widget.accountId);
      final conversationsFuture = ChatwootService.getConversations(
        accountId: widget.accountId,
        status: 'all',
      );
      final results = await Future.wait([inboxesFuture, conversationsFuture]);
      final inboxesData = results[0] as List<dynamic>;
      final list = results[1] as List<Conversation>;

      final inboxes = <int, String>{};
      for (final ibx in inboxesData) {
        if (ibx is Map<String, dynamic> && ibx['id'] != null && ibx['name'] != null) {
          final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id'].toString());
          if (id != null) {
            inboxes[id] = ibx['name'].toString().trim();
          }
        }
      }

      if (inboxes.isEmpty) {
        for (final c in list) {
          if (c.inboxId != null && c.inboxName != null && c.inboxName!.trim().isNotEmpty) {
            inboxes[c.inboxId!] = c.inboxName!.trim();
          }
        }
      }

      final mappedList = list.where((c) => c.id != widget.currentConversationId).map((c) {
        if ((c.inboxName == null || c.inboxName!.isEmpty) && inboxes.containsKey(c.inboxId)) {
          return c.copyWith(inboxName: inboxes[c.inboxId]);
        }
        return c;
      }).toList();

      if (mounted) {
        setState(() {
          _conversations = mappedList;
          _inboxMap = inboxes;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _showInboxSelectionSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withOpacity(0.18),
                  const Color(0xFF0F172A).withOpacity(0.48),
                ],
              ),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
              boxShadow: [
                BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 24, offset: const Offset(0, -4)),
              ],
            ),
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.filter_list_rounded, color: Colors.white, size: 20),
                      const SizedBox(width: 8),
                      const Text(
                        'Filtrar Caixa de Entrada',
                        style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: Colors.white.withOpacity(0.12)),
                ListTile(
                  leading: const Icon(Icons.all_inbox_rounded, color: Colors.white),
                  title: const Text('Todas as Caixas', style: TextStyle(color: Colors.white, fontSize: 14)),
                  trailing: _selectedInboxId == null
                      ? const Icon(Icons.check_circle_rounded, color: Colors.white)
                      : Text('${_conversations.length}', style: TextStyle(color: Colors.white.withOpacity(0.60), fontSize: 12)),
                  onTap: () {
                    setState(() => _selectedInboxId = null);
                    Navigator.pop(ctx);
                  },
                ),
                for (final entry in _inboxMap.entries) ...[
                  ListTile(
                    leading: const Icon(Icons.inbox_rounded, color: Colors.white),
                    title: Text(entry.value, style: const TextStyle(color: Colors.white, fontSize: 14)),
                    trailing: _selectedInboxId == entry.key
                        ? const Icon(Icons.check_circle_rounded, color: Colors.white)
                        : Text(
                            '${_conversations.where((c) => c.inboxId == entry.key).length}',
                            style: TextStyle(color: Colors.white.withOpacity(0.60), fontSize: 12),
                          ),
                    onTap: () {
                      setState(() => _selectedInboxId = entry.key);
                      Navigator.pop(ctx);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContactAvatar(Contact contact) {
    final initials = contact.name.trim().isNotEmpty
        ? contact.name.trim().split(' ').where((e) => e.isNotEmpty).take(2).map((e) => e.characters.first.toUpperCase()).join()
        : '?';

    Widget fallback = Container(
      width: 42,
      height: 42,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: Color(0xFF2563EB),
        shape: BoxShape.circle,
      ),
      child: Text(
        initials,
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );

    if (contact.thumbnail != null && contact.thumbnail!.isNotEmpty) {
      return ClipOval(
        child: SizedBox(
          width: 42,
          height: 42,
          child: CachedNetworkImage(
            imageUrl: contact.thumbnail!,
            fit: BoxFit.cover,
            placeholder: (_, __) => fallback,
            errorWidget: (_, __, ___) => fallback,
          ),
        ),
      );
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _conversations.where((c) {
      if (_selectedInboxId != null && c.inboxId != _selectedInboxId) {
        return false;
      }
      final name = c.contact.name.toLowerCase();
      final phone = (c.contact.phoneNumber ?? '').toLowerCase();
      final inbox = (c.inboxName ?? '').toLowerCase();
      final q = _filter.toLowerCase().trim();
      if (q.isEmpty) return true;
      return name.contains(q) || phone.contains(q) || inbox.contains(q);
    }).toList();

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          height: MediaQuery.of(context).size.height * 0.78,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withOpacity(0.18),
                const Color(0xFF0F172A).withOpacity(0.48),
              ],
            ),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 24, offset: const Offset(0, -4)),
            ],
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.forward_to_inbox_rounded, color: Colors.white, size: 20),
                        SizedBox(width: 8),
                        Text(
                          'Encaminhar mensagem',
                          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        if (_hasMultipleInboxes) ...[
                          InkWell(
                            onTap: _showInboxSelectionSheet,
                            borderRadius: BorderRadius.circular(16),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: _selectedInboxId != null ? Colors.white.withOpacity(0.18) : Colors.white.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: _selectedInboxId != null ? Colors.white.withOpacity(0.35) : Colors.white.withOpacity(0.18),
                                  width: 1.0,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.inbox_rounded, size: 13, color: Colors.white),
                                  const SizedBox(width: 5),
                                  Text(
                                    _selectedInboxId != null ? (_inboxMap[_selectedInboxId] ?? 'Caixa') : 'Caixas',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  const Icon(Icons.arrow_drop_down_rounded, size: 15, color: Colors.white70),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        IconButton(
                          icon: const Icon(Icons.close_rounded, color: Colors.white),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: TextField(
                  onChanged: (val) => setState(() => _filter = val),
                  style: const TextStyle(fontSize: 13, color: Colors.white),
                  decoration: InputDecoration(
                    hintText: _selectedInboxId != null
                        ? 'Buscar em ${_inboxMap[_selectedInboxId] ?? 'esta caixa'}...'
                        : 'Pesquisar conversa...',
                    hintStyle: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.55)),
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.08),
                    prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Colors.white70),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                      borderSide: BorderSide(color: Colors.white.withOpacity(0.16)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                      borderSide: BorderSide(color: Colors.white.withOpacity(0.16)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                      borderSide: const BorderSide(color: Colors.white, width: 1.2),
                    ),
                  ),
                ),
              ),
              if (_hasMultipleInboxes) ...[
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    children: [
                      InkWell(
                        onTap: () => setState(() => _selectedInboxId = null),
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: _selectedInboxId == null ? Colors.white.withOpacity(0.20) : Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: _selectedInboxId == null ? Colors.white.withOpacity(0.35) : Colors.white.withOpacity(0.15),
                              width: 0.9,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.all_inbox_rounded, size: 12, color: Colors.white),
                              const SizedBox(width: 4),
                              Text(
                                'Todas (${_conversations.length})',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      for (final entry in _inboxMap.entries) ...[
                        const SizedBox(width: 6),
                        Builder(builder: (ctx) {
                          final ibColor = _getInboxColor(entry.value);
                          final isSelected = _selectedInboxId == entry.key;
                          return InkWell(
                            onTap: () => setState(() => _selectedInboxId = entry.key),
                            borderRadius: BorderRadius.circular(16),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: isSelected ? ibColor.withOpacity(0.28) : ibColor.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isSelected ? ibColor : ibColor.withOpacity(0.40),
                                  width: 1.0,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.inbox_rounded, size: 12, color: ibColor),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${entry.value} (${_conversations.where((c) => c.inboxId == entry.key).length})',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: isSelected ? Colors.white : ibColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ],
              Divider(height: 1, color: Colors.white.withOpacity(0.08)),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Colors.white))
                    : filtered.isEmpty
                        ? Center(child: Text('Nenhuma conversa encontrada', style: TextStyle(color: Colors.white.withOpacity(0.60))))
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => Divider(height: 1, color: Colors.white.withOpacity(0.06)),
                            itemBuilder: (ctx, idx) {
                              final conv = filtered[idx];
                              final inboxName = conv.inboxName ?? _inboxMap[conv.inboxId];
                              return ListTile(
                                leading: _buildContactAvatar(conv.contact),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        conv.contact.name,
                                        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (inboxName != null && inboxName.isNotEmpty) ...[
                                      const SizedBox(width: 6),
                                      Builder(builder: (ctx) {
                                        final ibColor = _getInboxColor(inboxName);
                                        return Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                          decoration: BoxDecoration(
                                            color: ibColor.withOpacity(0.18),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: ibColor.withOpacity(0.60), width: 0.8),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.inbox_rounded, size: 9.5, color: ibColor),
                                              const SizedBox(width: 3.5),
                                              Text(
                                                inboxName,
                                                style: TextStyle(
                                                  fontSize: 9.5,
                                                  color: ibColor,
                                                  fontWeight: FontWeight.w700,
                                                  letterSpacing: 0.2,
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      }),
                                    ],
                                  ],
                                ),
                                subtitle: Text(
                                  conv.contact.phoneNumber ?? conv.lastMessageContent,
                                  style: TextStyle(color: Colors.white.withOpacity(0.65), fontSize: 12),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                                  onPressed: () async {
                                    Navigator.pop(context);
                                    final sent = await ChatwootService.sendMessage(
                                      accountId: widget.accountId,
                                      conversationId: conv.id,
                                      content: widget.messageContent,
                                    );
                                    if (sent != null) {
                                      // 1. Reabre a conversa para 'open' no Chatwoot para aparecer imediatamente em 'Em Progresso'
                                      try {
                                        await ChatwootService.toggleConversationStatus(
                                          accountId: widget.accountId,
                                          conversationId: conv.id,
                                          newStatus: 'open',
                                        );
                                      } catch (_) {}

                                      // 2. Atualiza imediatamente o cache de conversas local
                                      try {
                                        final updatedConv = conv.copyWith(
                                          status: 'open',
                                          lastMessageContent: widget.messageContent,
                                          lastActivityAt: DateTime.now(),
                                        );
                                        final cached = await ConversationsCacheService.getCachedConversations();
                                        final updatedList = [
                                          updatedConv,
                                          ...cached.where((c) => c.id != conv.id),
                                        ];
                                        await ConversationsCacheService.saveConversations(updatedList);
                                      } catch (_) {}

                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text('Mensagem encaminhada para ${conv.contact.name}!'),
                                          backgroundColor: const Color(0xFF10B981),
                                        ),
                                      );
                                    }
                                  },
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Assistente IA Gemini
class _GeminiAssistantModal extends StatefulWidget {
  final int conversationId;
  final List<Message> messages;
  final Function(String suggestion) onSuggestionSelected;

  const _GeminiAssistantModal({
    required this.conversationId,
    required this.messages,
    required this.onSuggestionSelected,
  });

  @override
  State<_GeminiAssistantModal> createState() => _GeminiAssistantModalState();
}

class _GeminiAssistantModalState extends State<_GeminiAssistantModal> {
  bool _isLoading = false;
  String _response = '';

  Future<void> _generate(String action) async {
    setState(() {
      _isLoading = true;
      _response = '';
    });

    final prompt = 'Aja como assistente de atendimento. Analise o contexto e gere $action.';
    final res = await GeminiService.generateReply(prompt: prompt);

    setState(() {
      _isLoading = false;
      _response = res ?? 'Não foi possível gerar a resposta.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          height: MediaQuery.of(context).size.height * 0.70,
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A).withOpacity(0.85),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: const Border(top: BorderSide(color: Color(0x668B5CF6), width: 1.2)),
          ),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.auto_awesome, color: Color(0xFF8B5CF6), size: 20),
                  SizedBox(width: 8),
                  Text('Assistente IA', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                ],
              ),
              IconButton(icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8)), onPressed: () => Navigator.pop(context)),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _buildActionButton('Resumir', () => _generate('um resumo curto e objetivo do atendimento')),
              const SizedBox(width: 8),
              _buildActionButton('Sugerir Resposta', () => _generate('uma sugestão de resposta profissional e acolhedora')),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(12)),
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: Color(0xFF8B5CF6)))
                  : SingleChildScrollView(
                      child: Text(
                        _response.isEmpty ? 'Escolha uma ação acima para a inteligência artificial analisar a conversa.' : _response,
                        style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.4),
                      ),
                    ),
            ),
          ),
          if (_response.isNotEmpty && !_isLoading) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF8B5CF6)),
                icon: const Icon(Icons.check_rounded, color: Colors.white),
                label: const Text('Inserir no campo de mensagem'),
                onPressed: () {
                  widget.onSuggestionSelected(_response);
                  Navigator.pop(context);
                },
              ),
            ),
          ],
        ],
      ),
    ),
  ),
);
  }

  Widget _buildActionButton(String label, VoidCallback onTap) {
    return Expanded(
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1E293B), foregroundColor: const Color(0xFF38BDF8)),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(fontSize: 12)),
      ),
    );
  }
}

/// Visualizador animado de ondas sonoras para gravação de áudio
class _VoiceWaveformVisualizer extends StatefulWidget {
  const _VoiceWaveformVisualizer();

  @override
  State<_VoiceWaveformVisualizer> createState() => _VoiceWaveformVisualizerState();
}

class _VoiceWaveformVisualizerState extends State<_VoiceWaveformVisualizer> with SingleTickerProviderStateMixin {
  late final AnimationController _animController;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animController,
      builder: (context, _) {
        final t = _animController.value;
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: List.generate(14, (i) {
            final wave = math.sin((t * 2 * math.pi) + (i * 0.45)).abs();
            final height = 5.0 + (wave * 20.0);
            return Container(
              width: 3.0,
              height: height,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF67E8F9),
                    Color(0xFF38BDF8),
                  ],
                ),
                borderRadius: BorderRadius.circular(3),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF38BDF8).withOpacity(0.35 * wave),
                    blurRadius: 4,
                  ),
                ],
              ),
            );
          }),
        );
      },
    );
  }
}

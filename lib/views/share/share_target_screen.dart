import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../core/motion/expressive_motion.dart';
import '../../core/services/share_intent_service.dart';
import '../../core/storage/conversations_cache_service.dart';
import '../../core/storage/storage_service.dart';
import '../../core/theme/app_liquid_glass.dart';
import '../../models/conversation.dart';
import '../../services/chatwoot_service.dart';
import '../chats/chat_detail_screen.dart';
import '../chats/image_editor_screen.dart';

class _ShareTarget {
  final String key;
  final int? conversationId;
  final int? contactId;
  final String name;
  final String? phone;
  final String? email;
  final String? thumbnail;
  final int inboxId;
  final String? inboxName;
  final Conversation? sourceConversation;

  const _ShareTarget({
    required this.key,
    this.conversationId,
    this.contactId,
    required this.name,
    this.phone,
    this.email,
    this.thumbnail,
    required this.inboxId,
    this.inboxName,
    this.sourceConversation,
  });
}

class ShareTargetScreen extends StatefulWidget {
  final List<SharedMediaItem> sharedItems;

  const ShareTargetScreen({super.key, required this.sharedItems});

  static Future<void> show(BuildContext context, List<SharedMediaItem> items) async {
    await showExpressiveModalBottomSheet<void>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (_) => ShareTargetScreen(sharedItems: items),
    );
    ShareIntentService.clearSharedMedia();
  }

  @override
  State<ShareTargetScreen> createState() => _ShareTargetScreenState();
}

class _ShareTargetScreenState extends State<ShareTargetScreen> {
  final _searchController = TextEditingController();
  Timer? _searchDebounce;

  List<Conversation> _activeConversations = [];
  List<Map<String, dynamic>> _contactSearchResults = [];
  Map<int, String> _inboxMap = {};
  int? _selectedInboxId;
  int? _accountId;
  String _defaultCountryCode = '+55';

  bool _isLoading = true;
  bool _isSearchingContacts = false;
  bool _isSending = false;
  int _sendingCurrent = 0;
  int _sendingTotal = 0;

  final Map<String, _ShareTarget> _selectedTargets = {};
  late List<SharedMediaItem> _sharedItems;
  final Set<int> _editedIndices = {};
  int _previewRevision = 0;

  @override
  void initState() {
    super.initState();
    _sharedItems = List<SharedMediaItem>.from(widget.sharedItems);
    _loadInitialData();
  }

  /// Abre o mesmo Editor de Imagens do app para recortar, girar ou desenhar antes de enviar
  Future<void> _editSharedImage(int index) async {
    if (_isSending || index < 0 || index >= _sharedItems.length) return;
    final item = _sharedItems[index];
    if (!item.isImage || item.path == null || item.path!.isEmpty) return;

    final file = File(item.path!);
    if (!await file.exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Arquivo de imagem indisponível para edição.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
      return;
    }

    HapticFeedback.lightImpact();
    if (!mounted) return;
    final editResult = await Navigator.push<ImageEditorResult>(
      context,
      ExpressivePageRoute(
        builder: (_) => ImageEditorScreen(imageFile: file),
      ),
    );

    if (editResult != null && mounted) {
      await FileImage(file).evict();
      await FileImage(editResult.file).evict();
      if (!mounted) return;
      setState(() {
        _sharedItems[index] = item.copyWith(
          path: editResult.file.path,
          name: p.basename(editResult.file.path),
          mimeType: 'image/png',
        );
        _editedIndices.add(index);
        _previewRevision++;
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Color _getInboxColor(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('vestibular')) return const Color(0xFF10B981);
    if (lower.contains('cgti')) return const Color(0xFF818CF8);
    if (lower.contains('whats') || lower.contains('wpp')) return const Color(0xFF22C55E);
    if (lower.contains('suporte') || lower.contains('atend')) return const Color(0xFF38BDF8);
    if (lower.contains('secretaria')) return const Color(0xFFF59E0B);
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

  Future<void> _loadInitialData() async {
    // 1. Pré-carrega conversas do cache local para abertura instantânea
    final cached = await ConversationsCacheService.getCachedConversations();
    final savedInboxId = await StorageService.getInboxId();
    _defaultCountryCode = await StorageService.getCountryCode();
    _accountId = await StorageService.getAccountId();

    if (cached.isNotEmpty && mounted) {
      final cachedInboxes = <int, String>{};
      for (final c in cached) {
        if (c.inboxName != null && c.inboxName!.trim().isNotEmpty) {
          cachedInboxes[c.inboxId] = c.inboxName!.trim();
        }
      }
      setState(() {
        _activeConversations = cached.where((c) => c.status == 'open').toList();
        if (cachedInboxes.isNotEmpty) {
          _inboxMap = cachedInboxes;
          _selectedInboxId ??= (savedInboxId != null && cachedInboxes.containsKey(savedInboxId))
              ? savedInboxId
              : cachedInboxes.keys.first;
        }
        _isLoading = false;
      });
    }

    if (_accountId == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    try {
      final inboxesFuture = ChatwootService.getInboxes(_accountId!);
      final conversationsFuture = ChatwootService.getConversations(
        accountId: _accountId!,
        status: 'open',
        assigneeType: 'all',
      );

      final results = await Future.wait([inboxesFuture, conversationsFuture]);
      final inboxesData = results[0] as List<dynamic>;
      final onlineList = results[1] as List<Conversation>;

      final inboxes = <int, String>{};
      for (final ib in inboxesData) {
        if (ib is Map && ib['id'] != null && ib['name'] != null) {
          final id = ib['id'] is int ? ib['id'] as int : int.tryParse(ib['id'].toString());
          final name = ib['name'].toString().trim();
          if (id != null && id > 0 && name.isNotEmpty) {
            inboxes[id] = name;
          }
        }
      }

      if (inboxes.isEmpty) {
        for (final c in onlineList) {
          if (c.inboxName != null && c.inboxName!.trim().isNotEmpty) {
            inboxes[c.inboxId] = c.inboxName!.trim();
          }
        }
      }

      final mappedList = onlineList.map((c) {
        if ((c.inboxName == null || c.inboxName!.isEmpty) && inboxes.containsKey(c.inboxId)) {
          return c.copyWith(inboxName: inboxes[c.inboxId]);
        }
        return c;
      }).toList();

      int? resolvedInbox = _selectedInboxId;
      if (resolvedInbox == null || (inboxes.isNotEmpty && !inboxes.containsKey(resolvedInbox))) {
        if (savedInboxId != null && inboxes.containsKey(savedInboxId)) {
          resolvedInbox = savedInboxId;
        } else if (inboxes.isNotEmpty) {
          resolvedInbox = inboxes.keys.first;
        } else if (mappedList.isNotEmpty) {
          resolvedInbox = mappedList.first.inboxId;
        }
      }

      if (mounted) {
        setState(() {
          _activeConversations = mappedList;
          _inboxMap = inboxes;
          _selectedInboxId = resolvedInbox;
          _isLoading = false;
        });
      }
      if (mappedList.isNotEmpty) {
        ConversationsCacheService.saveConversations(mappedList);
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _onSearchChanged(String raw) {
    final q = raw.trim();
    _searchDebounce?.cancel();

    if (q.length < 2 || _accountId == null) {
      setState(() {
        _contactSearchResults = [];
        _isSearchingContacts = false;
      });
      return;
    }

    setState(() => _isSearchingContacts = true);
    _searchDebounce = Timer(const Duration(milliseconds: 300), () async {
      final results = await ChatwootService.searchContactsApi(
        accountId: _accountId!,
        query: q,
        page: 1,
      );
      if (!mounted) return;
      if (_searchController.text.trim() != q) return;
      setState(() {
        _contactSearchResults = results;
        _isSearchingContacts = false;
      });
    });
  }

  String _normalize(String? text) {
    if (text == null || text.isEmpty) return '';
    const withDia = 'ÀÁÂÃÄÅàáâãäåÒÓÔÕÖØòóôõöøÈÉÊËèéêëÇçÌÍÎÏìíîïÙÚÛÜùúûüÿÑñ';
    const withoutDia = 'AAAAAAaaaaaaOOOOOOooooooEEEEeeeeCcIIIIiiiiUUUUuuuuyNn';
    var res = text;
    for (int i = 0; i < withDia.length; i++) {
      res = res.replaceAll(withDia[i], withoutDia[i]);
    }
    return res.toLowerCase().trim();
  }

  List<_ShareTarget> _buildDisplayedTargets() {
    final inboxId = _selectedInboxId ?? (_inboxMap.isNotEmpty ? _inboxMap.keys.first : 0);
    final inboxName = _inboxMap[inboxId];
    final query = _searchController.text.trim();
    final normQuery = _normalize(query);
    final queryDigits = query.replaceAll(RegExp(r'\D'), '');

    final activeByContactInInbox = <int, Conversation>{};
    for (final c in _activeConversations) {
      if (inboxId == 0 || c.inboxId == inboxId) {
        activeByContactInInbox.putIfAbsent(c.contact.id, () => c);
      }
    }

    // 1. Campo de busca vazio -> mostra apenas conversas ativas da caixa selecionada
    if (query.isEmpty) {
      return _activeConversations
          .where((c) => inboxId == 0 || c.inboxId == inboxId)
          .map((c) => _ShareTarget(
                key: 'contact_${c.contact.id}_inbox_${c.inboxId}',
                conversationId: c.id,
                contactId: c.contact.id,
                name: c.contact.name.isNotEmpty ? c.contact.name : 'Contato',
                phone: c.contact.phoneNumber,
                email: c.contact.email,
                thumbnail: c.contact.thumbnail,
                inboxId: c.inboxId,
                inboxName: c.inboxName ?? inboxName,
                sourceConversation: c,
              ))
          .toList();
    }

    // 2. Campo de busca preenchido -> pesquisa CONTATOS no Chatwoot + contatos conhecidos
    final targets = <_ShareTarget>[];
    final seenContactIds = <int>{};
    bool hasExactPhoneMatch = false;

    for (final raw in _contactSearchResults) {
      final cid = raw['id'] is int ? raw['id'] as int : int.tryParse(raw['id']?.toString() ?? '');
      if (cid == null || cid <= 0 || !seenContactIds.add(cid)) continue;

      final phone = raw['phone_number']?.toString().trim();
      final email = raw['email']?.toString().trim();
      final rawName = raw['name']?.toString().trim();
      final name = (rawName != null && rawName.isNotEmpty)
          ? rawName
          : ((phone != null && phone.isNotEmpty) ? phone : (email ?? 'Contato #$cid'));
      final thumb = raw['thumbnail']?.toString().trim();

      if (queryDigits.length >= 8 && phone != null) {
        final pDigits = phone.replaceAll(RegExp(r'\D'), '');
        if (pDigits.endsWith(queryDigits) || queryDigits.endsWith(pDigits)) {
          hasExactPhoneMatch = true;
        }
      }

      final activeConv = activeByContactInInbox[cid];
      targets.add(_ShareTarget(
        key: 'contact_${cid}_inbox_$inboxId',
        conversationId: activeConv?.id,
        contactId: cid,
        name: name,
        phone: (phone != null && phone.isNotEmpty) ? phone : null,
        email: (email != null && email.isNotEmpty) ? email : null,
        thumbnail: (thumb != null && thumb.isNotEmpty) ? thumb : null,
        inboxId: inboxId,
        inboxName: inboxName,
        sourceConversation: activeConv,
      ));
    }

    for (final c in _activeConversations) {
      if (seenContactIds.contains(c.contact.id)) continue;
      final normName = _normalize(c.contact.name);
      final normPhone = _normalize(c.contact.phoneNumber);
      final normEmail = _normalize(c.contact.email);
      final phoneDigits = (c.contact.phoneNumber ?? '').replaceAll(RegExp(r'\D'), '');

      final matchesText = normName.contains(normQuery) ||
          normPhone.contains(normQuery) ||
          normEmail.contains(normQuery) ||
          (queryDigits.isNotEmpty && phoneDigits.contains(queryDigits));

      if (!matchesText) continue;
      seenContactIds.add(c.contact.id);

      if (queryDigits.length >= 8 && phoneDigits.isNotEmpty) {
        if (phoneDigits.endsWith(queryDigits) || queryDigits.endsWith(phoneDigits)) {
          hasExactPhoneMatch = true;
        }
      }

      final activeConv = activeByContactInInbox[c.contact.id];
      targets.add(_ShareTarget(
        key: 'contact_${c.contact.id}_inbox_$inboxId',
        conversationId: activeConv?.id,
        contactId: c.contact.id,
        name: c.contact.name,
        phone: c.contact.phoneNumber,
        email: c.contact.email,
        thumbnail: c.contact.thumbnail,
        inboxId: inboxId,
        inboxName: inboxName,
        sourceConversation: activeConv,
      ));
    }

    if (queryDigits.length >= 8 && !hasExactPhoneMatch) {
      final cleanCountry = _defaultCountryCode.replaceAll(RegExp(r'\D'), '');
      final formatted = ChatwootService.formatPhoneE164(
        query,
        defaultCountryCode: cleanCountry.isNotEmpty ? cleanCountry : '55',
      );
      targets.insert(
        0,
        _ShareTarget(
          key: 'phone_${formatted}_inbox_$inboxId',
          conversationId: null,
          contactId: null,
          name: formatted,
          phone: formatted,
          inboxId: inboxId,
          inboxName: inboxName,
        ),
      );
    }

    return targets;
  }

  Widget _buildTargetAvatar(_ShareTarget target) {
    final initials = target.name.trim().isNotEmpty
        ? target.name
            .trim()
            .split(RegExp(r'\s+'))
            .where((e) => e.isNotEmpty)
            .take(2)
            .map((e) => e.characters.first.toUpperCase())
            .join()
        : '?';

    Widget fallback = Container(
      width: 42,
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.14),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withOpacity(0.24), width: 0.9),
      ),
      child: target.contactId == null
          ? const Icon(Icons.phone_rounded, color: Colors.white, size: 19)
          : Text(
              initials,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
            ),
    );

    if (target.thumbnail != null && target.thumbnail!.isNotEmpty) {
      return ClipOval(
        child: SizedBox(
          width: 42,
          height: 42,
          child: CachedNetworkImage(
            imageUrl: target.thumbnail!,
            fit: BoxFit.cover,
            placeholder: (_, __) => fallback,
            errorWidget: (_, __, ___) => fallback,
          ),
        ),
      );
    }
    return fallback;
  }

  Future<Conversation?> _resolveConversationForTarget(_ShareTarget target) async {
    if (target.sourceConversation != null) return target.sourceConversation;
    if (_accountId == null) return null;

    if (target.conversationId != null) {
      final fetched = await ChatwootService.getConversationById(
        accountId: _accountId!,
        conversationId: target.conversationId!,
      );
      if (fetched != null) return fetched;
    }

    final openRes = await ChatwootService.openOrCreateConversation(
      accountId: _accountId!,
      inboxId: target.inboxId,
      contactId: target.contactId,
      name: target.name,
      phone: target.phone,
      inboxName: target.inboxName,
      defaultCountryCode: _defaultCountryCode,
    );
    if (openRes['success'] == true && openRes['conversation'] is Conversation) {
      return openRes['conversation'] as Conversation;
    }
    return null;
  }

  /// Abre diretamente o chat do único contato selecionado com a mídia pré-carregada para editar/legendar
  Future<void> _openSingleInChat() async {
    if (_isSending || _selectedTargets.length != 1) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _isSending = true;
      _sendingCurrent = 1;
      _sendingTotal = 1;
    });

    final target = _selectedTargets.values.first;
    final conv = await _resolveConversationForTarget(target);

    if (!mounted) return;
    if (conv != null) {
      final items = List<SharedMediaItem>.from(_sharedItems);
      final nav = Navigator.of(context);
      ShareIntentService.clearSharedMedia();
      nav.pop();
      nav.push(
        MaterialPageRoute(
          builder: (_) => ChatDetailScreen(
            conversation: conv,
            initialSharedMedia: items,
          ),
        ),
      );
    } else {
      setState(() => _isSending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível abrir a conversa para este contato.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
    }
  }

  /// Envia a mídia/texto compartilhado diretamente para todos os contatos selecionados
  Future<void> _sendToSelected() async {
    if (_isSending || _selectedTargets.isEmpty || _accountId == null) return;
    HapticFeedback.mediumImpact();

    final targets = _selectedTargets.values.toList();
    setState(() {
      _isSending = true;
      _sendingCurrent = 0;
      _sendingTotal = targets.length;
    });

    // Prepara texto e lista de arquivos PlatformFile a partir dos itens compartilhados
    final textParts = <String>[];
    final files = <PlatformFile>[];
    for (final item in _sharedItems) {
      if (item.text != null && item.text!.trim().isNotEmpty) {
        textParts.add(item.text!.trim());
      }
      if (item.path != null && item.path!.isNotEmpty) {
        final f = File(item.path!);
        if (await f.exists()) {
          final size = await f.length();
          final fileName = (item.name != null && item.name!.trim().isNotEmpty)
              ? item.name!.trim()
              : item.path!.split('/').last.split('\\').last;
          files.add(PlatformFile(name: fileName, path: item.path!, size: size));
        }
      }
    }
    final contentText = textParts.join('\n');

    int successCount = 0;
    int failCount = 0;
    String? lastSuccessName;
    final List<Conversation> updatedConvs = [];

    for (int i = 0; i < targets.length; i++) {
      final target = targets[i];
      if (mounted) {
        setState(() => _sendingCurrent = i + 1);
      }

      try {
        int? convId = target.conversationId;
        Conversation? resolvedConv = target.sourceConversation;

        if (convId == null) {
          resolvedConv = await _resolveConversationForTarget(target);
          convId = resolvedConv?.id;
        }

        if (convId == null) {
          failCount++;
          continue;
        }

        final sent = await ChatwootService.sendMessage(
          accountId: _accountId!,
          conversationId: convId,
          content: contentText,
          attachments: files.isNotEmpty ? files : null,
        );

        if (sent != null) {
          successCount++;
          lastSuccessName = target.name;
          try {
            await ChatwootService.toggleConversationStatus(
              accountId: _accountId!,
              conversationId: convId,
              newStatus: 'open',
            );
          } catch (_) {}

          if (resolvedConv != null) {
            updatedConvs.add(
              resolvedConv.copyWith(
                status: 'open',
                lastMessageContent: contentText.isNotEmpty
                    ? contentText
                    : (files.isNotEmpty ? '📎 ${files.first.name}' : 'Mídia compartilhada'),
                lastActivityAt: DateTime.now(),
              ),
            );
          }
        } else {
          failCount++;
        }
      } catch (_) {
        failCount++;
      }
    }

    if (updatedConvs.isNotEmpty) {
      try {
        final cached = await ConversationsCacheService.getCachedConversations();
        final updatedIds = updatedConvs.map((c) => c.id).toSet();
        final updatedList = [
          ...updatedConvs,
          ...cached.where((c) => !updatedIds.contains(c.id)),
        ];
        await ConversationsCacheService.saveConversations(updatedList);
      } catch (_) {}
    }

    ShareIntentService.clearSharedMedia();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);

    if (successCount > 0) {
      final baseMsg = successCount == 1
          ? 'Enviado com sucesso para ${lastSuccessName ?? 'o contato'}!'
          : 'Enviado com sucesso para $successCount contatos!';
      final fullMsg = failCount > 0 ? '$baseMsg ($failCount falhou)' : baseMsg;
      messenger.showSnackBar(
        SnackBar(
          content: Text(fullMsg),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
    } else {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Não foi possível enviar o conteúdo compartilhado.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final query = _searchController.text.trim();
    final isSearching = query.isNotEmpty;
    final targets = _buildDisplayedTargets();
    final selectedCount = _selectedTargets.length;
    final currentInboxName = _selectedInboxId != null ? _inboxMap[_selectedInboxId!] : null;
    final dragScope = ExpressiveSheetDragScope.maybeOf(context);

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: AppLiquidGlass.modal(
        cornerRadius: 28,
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.85,
          child: Column(
              children: [
                // Parte superior: vidro acinzentado fosco uniforme (padrão oficial)
                Container(
                  padding: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.14),
                    border: Border(
                      bottom: BorderSide(color: Colors.white.withOpacity(0.14), width: 0.8),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Alça de deslizamento + cabeçalho arrastável
                      GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onVerticalDragUpdate: dragScope?.onDragUpdate,
                        onVerticalDragEnd: dragScope?.onDragEnd,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Center(
                              child: Container(
                                width: 40,
                                height: 4,
                                margin: const EdgeInsets.only(top: 12, bottom: 8),
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.32),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),

                            // Cabeçalho com ícone com preenchimento translúcido
                            Padding(
                              padding: const EdgeInsets.fromLTRB(18, 4, 10, 8),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withOpacity(0.12),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: Colors.white.withOpacity(0.22), width: 0.8),
                                    ),
                                    child: const Icon(Icons.share_rounded, color: Colors.white, size: 20),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Compartilhar para...',
                                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white),
                                        ),
                                        Text(
                                          selectedCount == 0
                                              ? (currentInboxName != null
                                                  ? 'Enviar pela caixa $currentInboxName'
                                                  : 'Selecione um ou mais contatos')
                                              : '$selectedCount ${selectedCount == 1 ? 'contato selecionado' : 'contatos selecionados'}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: selectedCount > 0 ? Colors.white.withOpacity(0.90) : const Color(0xFFCBD5E1),
                                            fontWeight: selectedCount > 0 ? FontWeight.w600 : FontWeight.w400,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (selectedCount > 0 && !_isSending)
                                    TextButton(
                                      onPressed: () => setState(() => _selectedTargets.clear()),
                                      child: const Text('Limpar', style: TextStyle(color: Colors.white70, fontSize: 12)),
                                    ),
                                  IconButton(
                                    icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
                                    onPressed: _isSending ? null : () => Navigator.pop(context),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Prévia compacta do conteúdo compartilhado
                      _buildSharedPreviewBanner(),

                      // Campo de pesquisa de CONTATOS
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        child: TextField(
                          controller: _searchController,
                          onChanged: _onSearchChanged,
                          style: const TextStyle(fontSize: 13, color: Colors.white),
                          decoration: InputDecoration(
                            hintText: 'Pesquisar contato por nome, telefone ou e-mail...',
                            hintStyle: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.65)),
                            filled: true,
                            fillColor: Colors.white.withOpacity(0.08),
                            prefixIcon: const Icon(Icons.search_rounded, size: 19, color: Colors.white),
                            suffixIcon: isSearching
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded, size: 17, color: Colors.white),
                                    onPressed: () {
                                      _searchController.clear();
                                      _onSearchChanged('');
                                    },
                                  )
                                : null,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(22),
                              borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(22),
                              borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(22),
                              borderSide: BorderSide(color: Colors.white.withOpacity(0.45), width: 1.2),
                            ),
                          ),
                        ),
                      ),

                      // Chips das Caixas de Entrada
                      if (_inboxMap.length > 1) ...[
                        const SizedBox(height: 6),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                          child: Row(
                            children: [
                              for (final entry in _inboxMap.entries) ...[
                                Builder(builder: (ctx) {
                                  final ibColor = _getInboxColor(entry.value);
                                  final isSelected = _selectedInboxId == entry.key;
                                  final activeCount = _activeConversations.where((c) => c.inboxId == entry.key).length;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: InkWell(
                                      onTap: _isSending
                                          ? null
                                          : () {
                                              HapticFeedback.selectionClick();
                                              setState(() => _selectedInboxId = entry.key);
                                            },
                                      borderRadius: BorderRadius.circular(18),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: isSelected ? ibColor.withOpacity(0.30) : ibColor.withOpacity(0.10),
                                          borderRadius: BorderRadius.circular(18),
                                          border: Border.all(
                                            color: isSelected ? ibColor : ibColor.withOpacity(0.38),
                                            width: isSelected ? 1.2 : 0.9,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              isSelected ? Icons.check_circle_rounded : Icons.inbox_rounded,
                                              size: 13,
                                              color: isSelected ? Colors.white : ibColor,
                                            ),
                                            const SizedBox(width: 5),
                                            Text(
                                              '${entry.value} ($activeCount)',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: isSelected ? Colors.white : ibColor,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // Parte inferior: vidro mais fosco e harmônico com o topo (white 10.5%)
                Expanded(
                  child: Container(
                    color: Colors.white.withOpacity(0.105),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!_isLoading)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
                            child: Row(
                              children: [
                                Text(
                                  isSearching
                                      ? 'CONTATOS ENCONTRADOS (${targets.length})'
                                      : 'CONVERSAS ATIVAS (${targets.length})',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white.withOpacity(0.60),
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                if (_isSearchingContacts) ...[
                                  const SizedBox(width: 8),
                                  const SizedBox(
                                    width: 11,
                                    height: 11,
                                    child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white70),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        Expanded(
                          child: _isLoading
                              ? const Center(child: CircularProgressIndicator(color: Colors.white))
                              : targets.isEmpty
                                  ? Center(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 24),
                                        child: Text(
                                          isSearching
                                              ? (_isSearchingContacts
                                                  ? 'Buscando contatos...'
                                                  : 'Nenhum contato encontrado para "$query".')
                                              : 'Nenhuma conversa ativa nesta caixa.\nUse a busca acima para procurar qualquer contato.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(color: Colors.white.withOpacity(0.65), fontSize: 12.5, height: 1.4),
                                        ),
                                      ),
                                    )
                                  : ListView.separated(
                                      padding: const EdgeInsets.only(bottom: 12),
                                      itemCount: targets.length,
                                      separatorBuilder: (_, __) => Divider(height: 1, color: Colors.white.withOpacity(0.08)),
                                      itemBuilder: (ctx, idx) {
                                        final target = targets[idx];
                                        final isSelected = _selectedTargets.containsKey(target.key);
                                        final ibName = target.inboxName ?? currentInboxName;
                                        final subtitleText = target.contactId == null
                                            ? 'Enviar para este número pela caixa ${ibName ?? 'selecionada'}'
                                            : (target.phone ?? target.email ?? 'Sem telefone cadastrado');

                                        return InkWell(
                                          onTap: _isSending
                                              ? null
                                              : () {
                                                  HapticFeedback.selectionClick();
                                                  setState(() {
                                                    if (isSelected) {
                                                      _selectedTargets.remove(target.key);
                                                    } else {
                                                      _selectedTargets[target.key] = target;
                                                    }
                                                  });
                                                },
                                          child: Container(
                                            color: isSelected ? Colors.white.withOpacity(0.09) : Colors.transparent,
                                            child: ListTile(
                                              leading: _buildTargetAvatar(target),
                                              title: Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      target.name,
                                                      style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  if (ibName != null && ibName.isNotEmpty) ...[
                                                    const SizedBox(width: 6),
                                                    Builder(builder: (ctx) {
                                                      final ibColor = _getInboxColor(ibName);
                                                      return Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                                        decoration: BoxDecoration(
                                                          color: ibColor.withOpacity(0.18),
                                                          borderRadius: BorderRadius.circular(6),
                                                          border: Border.all(color: ibColor.withOpacity(0.55), width: 0.8),
                                                        ),
                                                        child: Row(
                                                          mainAxisSize: MainAxisSize.min,
                                                          children: [
                                                            Icon(Icons.inbox_rounded, size: 9.5, color: ibColor),
                                                            const SizedBox(width: 3.5),
                                                            Text(
                                                              ibName,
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
                                                subtitleText,
                                                style: TextStyle(color: Colors.white.withOpacity(0.70), fontSize: 12),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              trailing: AnimatedContainer(
                                                duration: const Duration(milliseconds: 160),
                                                width: 24,
                                                height: 24,
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  gradient: isSelected
                                                      ? const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)])
                                                      : null,
                                                  color: isSelected ? null : Colors.white.withOpacity(0.08),
                                                  border: Border.all(
                                                    color: isSelected ? Colors.white.withOpacity(0.55) : Colors.white.withOpacity(0.32),
                                                    width: 1.4,
                                                  ),
                                                ),
                                                child: isSelected
                                                    ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
                                                    : null,
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Barra inferior de envio em lote (aparece ao selecionar 1+ contatos)
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: selectedCount > 0
                      ? Container(
                          width: double.infinity,
                          padding: EdgeInsets.fromLTRB(16, 10, 16, MediaQuery.of(context).padding.bottom + 14),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.14),
                            border: Border(
                              top: BorderSide(color: Colors.white.withOpacity(0.16), width: 0.8),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                height: 30,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: _selectedTargets.length,
                                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                                  itemBuilder: (_, idx) {
                                    final item = _selectedTargets.values.elementAt(idx);
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withOpacity(0.12),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(color: Colors.white.withOpacity(0.24), width: 0.8),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(maxWidth: 120),
                                            child: Text(
                                              item.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                          if (!_isSending) ...[
                                            const SizedBox(width: 5),
                                            GestureDetector(
                                              onTap: () => setState(() => _selectedTargets.remove(item.key)),
                                              child: const Icon(Icons.close_rounded, size: 14, color: Colors.white70),
                                            ),
                                          ],
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  if (selectedCount == 1 && !_isSending) ...[
                                    SizedBox(
                                      height: 46,
                                      child: OutlinedButton.icon(
                                        onPressed: _openSingleInChat,
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          backgroundColor: Colors.white.withOpacity(0.08),
                                          side: BorderSide(color: Colors.white.withOpacity(0.26)),
                                          padding: const EdgeInsets.symmetric(horizontal: 12),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                        ),
                                        icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                                        label: const Text('Abrir chat', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Expanded(
                                    child: SizedBox(
                                      height: 46,
                                      child: ElevatedButton.icon(
                                        onPressed: _isSending ? null : _sendToSelected,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(0xFF255784),
                                          foregroundColor: Colors.white,
                                          elevation: 0,
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                        ),
                                        icon: _isSending
                                            ? const SizedBox(
                                                width: 17,
                                                height: 17,
                                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                              )
                                            : const Icon(Icons.send_rounded, size: 18),
                                        label: Text(
                                          _isSending
                                              ? 'Enviando $_sendingCurrent/$_sendingTotal...'
                                              : (selectedCount == 1
                                                  ? 'Enviar para 1 contato'
                                                  : 'Enviar para $selectedCount contatos'),
                                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
    );
  }

  Widget _buildSharedPreviewBanner() {
    if (_sharedItems.isEmpty) return const SizedBox.shrink();

    // Caso 1: Múltiplos itens com pelo menos uma imagem -> mostra tira horizontal com edição individual por imagem
    final hasAnyImage = _sharedItems.any((item) => item.isImage && item.path != null);
    if (_sharedItems.length > 1 && hasAnyImage) {
      final editedCount = _editedIndices.length;
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withOpacity(0.18), width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_sharedItems.length} itens prontos para enviar',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12.5),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  editedCount > 0 ? '$editedCount editada(s)' : 'Toque para editar',
                  style: TextStyle(
                    color: editedCount > 0 ? const Color(0xFF6EE7B7) : Colors.white.withOpacity(0.68),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 54,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _sharedItems.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  final item = _sharedItems[idx];
                  final canEdit = item.isImage && item.path != null;
                  final isEdited = _editedIndices.contains(idx);
                  return GestureDetector(
                    onTap: canEdit && !_isSending ? () => _editSharedImage(idx) : null,
                    child: Stack(
                      children: [
                        Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.10),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isEdited
                                  ? const Color(0xFF10B981).withOpacity(0.85)
                                  : Colors.white.withOpacity(0.22),
                              width: isEdited ? 1.4 : 0.9,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(9),
                            child: _buildThumbnailFor(item, idx),
                          ),
                        ),
                        if (canEdit)
                          Positioned(
                            right: 3,
                            bottom: 3,
                            child: Container(
                              padding: const EdgeInsets.all(3.5),
                              decoration: BoxDecoration(
                                color: isEdited ? const Color(0xFF10B981) : const Color(0xFF255784),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white.withOpacity(0.75), width: 0.9),
                              ),
                              child: Icon(
                                isEdited ? Icons.check_rounded : Icons.edit_rounded,
                                size: 10,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    // Caso 2: Item único (ou vários itens sem imagem)
    final first = _sharedItems.first;
    final isEditableSingleImage = _sharedItems.length == 1 && first.isImage && first.path != null;
    final isEdited = _editedIndices.contains(0);
    final title = _sharedItems.length > 1
        ? '${_sharedItems.length} itens prontos para enviar'
        : (first.name ?? (first.type == 'text' ? 'Texto compartilhado' : 'Arquivo'));
    final subtitle = isEditableSingleImage
        ? (isEdited ? 'Imagem editada • toque para ajustar' : 'Imagem pronta • recorte, gire ou desenhe')
        : (first.text != null && first.text!.isNotEmpty
            ? first.text!
            : (first.mimeType ?? 'Mídia pronta para envio'));

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isEdited ? const Color(0xFF10B981).withOpacity(0.55) : Colors.white.withOpacity(0.18),
          width: 0.9,
        ),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: isEditableSingleImage && !_isSending ? () => _editSharedImage(0) : null,
            child: Stack(
              children: [
                Container(
                  width: isEditableSingleImage ? 50 : 38,
                  height: isEditableSingleImage ? 50 : 38,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white.withOpacity(0.22), width: 0.8),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: _buildThumbnailFor(first, 0),
                  ),
                ),
                if (isEditableSingleImage && isEdited)
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 0.8),
                      ),
                      child: const Icon(Icons.check_rounded, size: 9, color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: isEdited ? const Color(0xFF6EE7B7) : Colors.white.withOpacity(0.68),
                    fontSize: 11,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (isEditableSingleImage) ...[
            const SizedBox(width: 8),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _isSending ? null : () => _editSharedImage(0),
                borderRadius: BorderRadius.circular(18),
                child: Ink(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF255784), Color(0xFF3A75A4)],
                    ),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withOpacity(0.28), width: 0.85),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.edit_rounded, size: 13.5, color: Colors.white),
                      SizedBox(width: 5),
                      Text(
                        'Editar',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildThumbnailFor(SharedMediaItem item, int idx) {
    if (item.isImage && item.path != null) {
      return Image.file(
        File(item.path!),
        key: ValueKey('${item.path}_${_previewRevision}_$idx'),
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => const Icon(Icons.image_rounded, color: Colors.white, size: 20),
      );
    }
    if (item.isVideo) {
      return const Icon(Icons.videocam_rounded, color: Colors.white, size: 20);
    }
    if (item.isAudio) {
      return const Icon(Icons.mic_rounded, color: Colors.white, size: 20);
    }
    if (item.type == 'text') {
      return const Icon(Icons.text_fields_rounded, color: Colors.white, size: 20);
    }
    return const Icon(Icons.insert_drive_file_rounded, color: Colors.white, size: 20);
  }
}

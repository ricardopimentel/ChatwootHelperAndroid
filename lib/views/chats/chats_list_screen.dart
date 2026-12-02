import 'dart:async';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_colors.dart';
import '../../core/motion/expressive_motion.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/audio_feedback_service.dart';
import '../../core/storage/conversations_cache_service.dart';
import '../../core/storage/storage_service.dart';
import '../../models/conversation.dart';
import '../../models/reminder.dart';
import '../../services/chatwoot_service.dart';
import '../../services/reminder_service.dart';
import '../../widgets/frosted_modal_shell.dart';
import '../../widgets/new_conversation_sheet.dart';
import 'chat_detail_screen.dart';

class ChatsListScreen extends StatefulWidget {
  const ChatsListScreen({super.key});

  @override
  State<ChatsListScreen> createState() => _ChatsListScreenState();
}

class _ChatsListScreenState extends State<ChatsListScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  bool _isSearchVisible = false;
  List<Conversation> _conversations = [];
  List<Conversation> _openConversationsCache = [];
  List<Conversation> _resolvedConversationsCache = [];

  // Busca profunda estilo Extensão
  Timer? _searchDebounceTimer;
  List<Conversation> _apiSearchResults = [];
  String _lastSearchQuery = '';
  int _searchPage = 1;
  bool _isLoadingMoreSearch = false;
  bool _hasMoreSearchResults = true;
  bool _isContactsCollapsed = false;
  bool _isMessagesCollapsed = false;

  bool _isLoading = true;
  String? _errorMessage;
  int? _accountId;
  int? _userId;
  String? _currentUserName;

  String _activeFilter = 'progress'; // 'progress', 'mine', 'mentions', 'resolved'
  String _searchCategory = 'all'; // 'all', 'contacts', 'messages'
  int? _selectedInboxId; // null = Todas as caixas de entrada

  Map<int, String> _inboxMap = {};

  bool get _hasMultipleInboxes {
    final inboxIdsWithConvs = <int>{};
    for (final c in _openConversationsCache) {
      if (c.inboxId != null) inboxIdsWithConvs.add(c.inboxId!);
    }
    for (final c in _resolvedConversationsCache) {
      if (c.inboxId != null) inboxIdsWithConvs.add(c.inboxId!);
    }
    for (final c in _conversations) {
      if (c.inboxId != null) inboxIdsWithConvs.add(c.inboxId!);
    }
    return inboxIdsWithConvs.length > 1;
  }
  int _mineCount = 0;
  int _mentionsCount = 0;
  List<Map<String, dynamic>> _userMentions = [];
  bool _isLoadingMentions = false;

  Timer? _pollingTimer;
  final Map<int, String> _lastSeenMessages = {};
  int? _openSwipeConvId;
  // Executa a dica visual de deslizar apenas uma vez por abertura do app pelo ícone
  static bool _hasPlayedSwipeHintThisLaunch = false;
  int? _hintSwipeConvId;

  void _maybeTriggerSwipeHint(List<Conversation> list) {
    if (_hasPlayedSwipeHintThisLaunch || list.isEmpty) return;
    _hasPlayedSwipeHintThisLaunch = true;
    final targetId = list.first.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _hintSwipeConvId = targetId);
    });
  }

  @override
  void initState() {
    super.initState();
    _loadConversations();
    _pollingTimer = Timer.periodic(const Duration(seconds: 12), (_) => _loadConversations(silent: true));
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _searchDebounceTimer?.cancel();
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _acceptConversation(Conversation conv) async {
    HapticFeedback.mediumImpact();
    setState(() => _openSwipeConvId = null);

    final accountId = _accountId ?? await StorageService.getAccountId();
    int? userId = _userId ?? await StorageService.getUserId();
    String? userName = _currentUserName ?? await StorageService.getUserName();

    if (accountId != null && userId != null) {
      if (conv.status == 'resolved') {
        await ChatwootService.toggleConversationStatus(
          accountId: accountId,
          conversationId: conv.id,
          newStatus: 'open',
        );
      }
      await ChatwootService.assignConversation(
        accountId: accountId,
        conversationId: conv.id,
        assigneeId: userId,
      );
    }

    final updatedConv = conv.copyWith(
      unreadCount: 0,
      status: 'open',
      assigneeId: userId ?? conv.assigneeId,
      assigneeName: (userName != null && userName.isNotEmpty) ? userName : conv.assigneeName,
    );

    if (mounted) {
      setState(() {
        final idx = _conversations.indexWhere((c) => c.id == conv.id);
        if (idx != -1) _conversations[idx] = updatedConv;
        final openIdx = _openConversationsCache.indexWhere((c) => c.id == conv.id);
        if (openIdx != -1) _openConversationsCache[openIdx] = updatedConv;
        if (userId != null) {
          _mineCount = _openConversationsCache.where((c) => c.assigneeId == userId).length;
        }
      });
      ConversationsCacheService.saveConversations(_openConversationsCache);

      await Navigator.push(
        context,
        ExpressivePageRoute(
          builder: (_) => ChatDetailScreen(conversation: updatedConv),
        ),
      );
      _loadConversations();
    }
  }

  Future<void> _resolveConversation(Conversation conv) async {
    HapticFeedback.mediumImpact();
    setState(() => _openSwipeConvId = null);

    final accountId = _accountId ?? await StorageService.getAccountId();
    if (accountId == null) return;

    // Remoção otimista da lista
    setState(() {
      _conversations.removeWhere((c) => c.id == conv.id);
      _openConversationsCache.removeWhere((c) => c.id == conv.id);
      if (_userId != null) {
        _mineCount = _openConversationsCache.where((c) => c.assigneeId == _userId).length;
      }
    });
    ConversationsCacheService.saveConversations(_openConversationsCache);

    final ok = await ChatwootService.toggleConversationStatus(
      accountId: accountId,
      conversationId: conv.id,
      newStatus: 'resolved',
    );

    if (!mounted) return;
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Conversa com ${conv.contact.name} finalizada.'),
          backgroundColor: const Color(0xFF059669),
          duration: const Duration(seconds: 2),
        ),
      );
      _loadConversations(silent: true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível finalizar a conversa. Tente novamente.'),
          backgroundColor: AppColors.danger,
        ),
      );
      _loadConversations();
    }
  }

  Future<void> _openNewConversationSheet() async {
    HapticFeedback.lightImpact();
    final accountId = _accountId ?? await StorageService.getAccountId();
    if (accountId == null || !mounted) return;

    // Garante que as caixas estejam carregadas antes de abrir
    if (_inboxMap.isEmpty) {
      try {
        final inboxes = await ChatwootService.getInboxes(accountId);
        final map = <int, String>{};
        for (final ibx in inboxes) {
          final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id']?.toString() ?? '');
          final name = ibx['name']?.toString().trim() ?? '';
          if (id != null && id > 0 && name.isNotEmpty) map[id] = name;
        }
        if (mounted) setState(() => _inboxMap = map);
      } catch (_) {}
    }
    if (!mounted) return;

    final conv = await NewConversationSheet.show(
      context,
      accountId: accountId,
      inboxesMap: _inboxMap,
      initialInboxId: _selectedInboxId,
      recentConversations: _openConversationsCache.isNotEmpty ? _openConversationsCache : _conversations,
    );

    if (conv != null && mounted) {
      await Navigator.push(
        context,
        ExpressivePageRoute(builder: (_) => ChatDetailScreen(conversation: conv)),
      );
      _loadConversations();
    }
  }

  void _toggleSearchVisibility() {
    HapticFeedback.lightImpact();
    setState(() {
      _isSearchVisible = !_isSearchVisible;
      if (_isSearchVisible) {
        Future.delayed(const Duration(milliseconds: 150), () {
          _searchFocusNode.requestFocus();
        });
      } else {
        _searchFocusNode.unfocus();
        if (_searchController.text.isNotEmpty) {
          _searchController.clear();
          _onSearchChanged('');
        }
      }
    });
  }

  Future<void> _triggerNotificationForConversation(Conversation conv) async {
    try {
      final onlyMentions = await NotificationService.isOnlyMentions();
      if (onlyMentions && !conv.hasUnreadMentions) return;

      final sender = conv.contact.name.isNotEmpty ? conv.contact.name : 'Cliente';
      final body = conv.lastMessageContent.isNotEmpty
          ? _cleanMessagePreview(conv.lastMessageContent)
          : 'Nova mensagem recebida';

      await NotificationService.showNotification(
        id: conv.id,
        title: sender,
        body: body,
        conversationId: conv.id,
        avatarUrl: conv.contact.thumbnail,
      );
    } catch (_) {}
  }

  Future<void> _loadConversations({bool silent = false}) async {
    // 1. Carrega imediatamente do cache local para resposta offline (estilo WhatsApp)
    if (!silent) {
      final cached = await ConversationsCacheService.getCachedConversations();
      if (cached.isNotEmpty && mounted) {
        setState(() {
          _conversations = cached;
          _openConversationsCache = cached;
          _isLoading = false;
          _errorMessage = null;
        });
        _maybeTriggerSwipeHint(cached);
      } else {
        setState(() {
          _isLoading = true;
          _errorMessage = null;
        });
      }
    }

    _accountId = await StorageService.getAccountId();
    _userId = await StorageService.getUserId();
    _currentUserName = await StorageService.getUserName();

    // Sincroniza automaticamente o token FCM com o Chatwoot sem necessidade de intervenção do usuário
    NotificationService.autoSyncToken();

    // Se o ID do usuário ainda não estiver salvo localmente, busca no perfil
    if (_userId == null) {
      final url = await StorageService.getUrl();
      final token = await StorageService.getToken();
      if (url != null && token != null) {
        final profile = await ChatwootService.validateProfile(url: url, token: token);
        if (profile != null) {
          final id = profile['id'] is int ? profile['id'] as int : int.tryParse(profile['id']?.toString() ?? '');
          if (id != null) {
            _userId = id;
            await StorageService.saveCredentials(
              url: url,
              token: token,
              accountId: _accountId,
              userId: id,
            );
          }
        }
      }
    }

    // Sincroniza o token FCM automaticamente no Chatwoot em background
    NotificationService.autoSyncToken();

    if (_accountId == null) {
      setState(() {
        _errorMessage = 'Nenhuma conta configurada.';
        _isLoading = false;
      });
      return;
    }

    try {
      // Carrega lista de Caixas de Entrada para mapear nomes
      if (_inboxMap.isEmpty) {
        try {
          final inboxes = await ChatwootService.getInboxes(_accountId!);
          final map = <int, String>{};
          for (final ibx in inboxes) {
            if (ibx['id'] != null && ibx['name'] != null) {
              final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id'].toString());
              if (id != null) {
                map[id] = ibx['name'].toString();
              }
            }
          }
          _inboxMap = map;
          NotificationService.saveInboxesMap(map);
        } catch (_) {}
      }

      if (_activeFilter != 'resolved') {
        // Busca conversas abertas e calcula contagens de Minhas e Menções
        final openList = await ChatwootService.getConversations(
          accountId: _accountId!,
          status: 'open',
          assigneeType: 'all',
        );

        // Mapeia inboxName para cada conversa
        final mappedOpenList = openList.map((c) {
          if (c.inboxName == null && _inboxMap.containsKey(c.inboxId)) {
            return c.copyWith(inboxName: _inboxMap[c.inboxId]);
          }
          return c;
        }).toList();

        final filteredOpenList = _selectedInboxId != null
            ? mappedOpenList.where((c) => c.inboxId == _selectedInboxId).toList()
            : mappedOpenList;

        final mineList = _userId != null
            ? filteredOpenList.where((c) => c.assigneeId == _userId).toList()
            : <Conversation>[];

        _openConversationsCache = mappedOpenList;
        _mineCount = mineList.length;

        // Se o filtro atual ficou vazio, volta para 'Em Progresso' (mas nunca força saída de 'mentions')
        if (_activeFilter == 'mine' && _mineCount == 0) {
          _activeFilter = 'progress';
        }

        List<Conversation> targetList;
        if (_activeFilter == 'mine') {
          targetList = mineList;
        } else {
          targetList = filteredOpenList;
        }

        setState(() {
          _conversations = targetList;
          _isLoading = false;
        });
        _maybeTriggerSwipeHint(targetList);

        // Carrega todas as menções do usuário em segundo plano estilo extensão
        _loadUserMentions();

        // Salva conversas abertas no cache offline local
        ConversationsCacheService.saveConversations(mappedOpenList);

        // Feedback sonoro discreto caso chegue nova mensagem com o app aberto na lista
        bool hasNewIncoming = false;
        for (final c in mappedOpenList) {
          if (_lastSeenMessages.containsKey(c.id)) {
            final oldMsg = _lastSeenMessages[c.id];
            if (oldMsg != c.lastMessageContent && c.unreadCount > 0) {
              hasNewIncoming = true;
            }
          }
          _lastSeenMessages[c.id] = c.lastMessageContent;
        }
        if (hasNewIncoming) {
          AudioFeedbackService.playReceiveSound();
        }

        // Carrega conversas resolvidas em segundo plano para busca profunda estilo extensão
        if (_resolvedConversationsCache.isEmpty) {
          ChatwootService.getConversations(
            accountId: _accountId!,
            status: 'resolved',
            assigneeType: 'all',
          ).then((resList) {
            final mapped = resList.map((c) {
              if (c.inboxName == null && _inboxMap.containsKey(c.inboxId)) {
                return c.copyWith(inboxName: _inboxMap[c.inboxId]);
              }
              return c;
            }).toList();
            if (mounted) {
              setState(() => _resolvedConversationsCache = mapped);
            }
          }).catchError((_) {});
        }
      } else {
        // Conversas resolvidas
        final resolvedList = await ChatwootService.getConversations(
          accountId: _accountId!,
          status: 'resolved',
          assigneeType: 'all',
        );

        final mappedResolvedList = resolvedList.map((c) {
          if (c.inboxName == null && _inboxMap.containsKey(c.inboxId)) {
            return c.copyWith(inboxName: _inboxMap[c.inboxId]);
          }
          return c;
        }).toList();

        _resolvedConversationsCache = mappedResolvedList;

        final filteredResolved = _selectedInboxId != null
            ? mappedResolvedList.where((c) => c.inboxId == _selectedInboxId).toList()
            : mappedResolvedList;

        setState(() {
          _conversations = filteredResolved;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          // Se já temos conversas do cache local, mantém na tela e não apaga
          if (_conversations.isEmpty) {
            _errorMessage = 'Sem conexão com a internet.';
          }
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadUserMentions() async {
    if (_accountId == null || _openConversationsCache.isEmpty || _isLoadingMentions) return;
    _isLoadingMentions = true;
    try {
      final mentions = await ChatwootService.fetchUserMentions(
        accountId: _accountId!,
        conversations: _openConversationsCache,
        currentUserId: _userId,
        currentUserName: _currentUserName,
      );
      if (mounted) {
        setState(() {
          _userMentions = mentions;
          _mentionsCount = mentions.length;
          _isLoadingMentions = false;
          if (_activeFilter == 'mentions' && mentions.isEmpty) {
            _activeFilter = 'progress';
          }
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingMentions = false);
    }
  }

  // Realiza busca no servidor Chatwoot via API (conversas e contatos)
  Future<void> _performApiSearch(String query) async {
    if (_accountId == null) return;
    try {
      final q = query.trim();
      final convs = await ChatwootService.searchConversationsApi(
        accountId: _accountId!,
        query: q,
        page: 1,
      );

      final Map<int, Conversation> newMap = {};
      for (final c in convs) {
        newMap[c.id] = c;
      }

      // Busca contatos correspondentes e traz suas conversas
      final contacts = await ChatwootService.searchContactsApi(
        accountId: _accountId!,
        query: q,
        page: 1,
      );

      for (final contact in contacts.take(20)) {
        final cid = contact['id'] is int ? contact['id'] as int : int.tryParse(contact['id']?.toString() ?? '');
        if (cid != null) {
          try {
            final cConvs = await ChatwootService.getContactConversations(
              accountId: _accountId!,
              contactId: cid,
            );
            for (final c in cConvs) {
              newMap[c.id] = c;
            }
          } catch (_) {}
        }
      }

      if (mounted) {
        setState(() {
          _apiSearchResults = newMap.values.toList();
          _searchPage = 1;
          _hasMoreSearchResults = _apiSearchResults.isNotEmpty;
        });
      }
    } catch (_) {}
  }

  // Carrega mais páginas de busca (botão no fim da lista: "Carregar mensagens mais antigas")
  Future<void> _loadMoreSearch(String query) async {
    if (_accountId == null || _isLoadingMoreSearch || !_hasMoreSearchResults) return;
    setState(() => _isLoadingMoreSearch = true);
    try {
      final nextPage = _searchPage + 1;
      final moreConvs = await ChatwootService.searchMoreConversations(
        accountId: _accountId!,
        query: query.trim(),
        page: nextPage,
      );

      if (mounted) {
        setState(() {
          _searchPage = nextPage;
          if (moreConvs.isEmpty) {
            _hasMoreSearchResults = false;
          } else {
            final Map<int, Conversation> existingMap = {
              for (final c in _apiSearchResults) c.id: c,
            };
            for (final c in moreConvs) {
              existingMap[c.id] = c;
            }
            _apiSearchResults = existingMap.values.toList();
          }
          _isLoadingMoreSearch = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingMoreSearch = false);
    }
  }

  void _onSearchChanged(String text) {
    final query = text.trim();
    if (query.isEmpty) {
      _apiSearchResults = [];
      _lastSearchQuery = '';
      _searchPage = 1;
      _hasMoreSearchResults = true;
      _searchCategory = 'all';
      setState(() {});
      return;
    }

    setState(() {});

    // Dispara busca na API se o termo tiver 2+ caracteres
    if (query.length >= 2 && query != _lastSearchQuery) {
      _lastSearchQuery = query;
      _searchDebounceTimer?.cancel();
      _searchDebounceTimer = Timer(const Duration(milliseconds: 350), () {
        _performApiSearch(query);
      });
    }
  }

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inHours < 24 && difference.inDays == 0 && now.day == dateTime.day) {
      if (difference.inHours >= 1) {
        return 'há ${difference.inHours} h';
      } else if (difference.inMinutes >= 1) {
        return 'há ${difference.inMinutes} min';
      } else {
        return 'agora';
      }
    } else {
      return DateFormat('dd/MM/yyyy, HH:mm').format(dateTime);
    }
  }

  String _cleanMessagePreview(String content) {
    if (content.isEmpty) return 'Nenhuma mensagem recente';
    return content.replaceAllMapped(
      RegExp(r'\[@?([^\]]+)\]\(mention://[^\)]+\)'),
      (match) => '@${match.group(1)}',
    );
  }

  String _getInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return 'C';
    if (parts.length == 1) {
      return parts[0].isNotEmpty ? parts[0][0].toUpperCase() : 'C';
    }
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  String _normalizeSearch(String? text) {
    if (text == null || text.isEmpty) return '';
    const withDia = 'ÀÁÂÃÄÅàáâãäåÒÓÔÕÖØòóôõöøÈÉÊËèéêëÇçÌÍÎÏìíîïÙÚÛÜùúûüÿÑñ';
    const withoutDia = 'AAAAAAaaaaaaOOOOOOooooooEEEEeeeeCcIIIIiiiiUUUUuuuuyNn';
    String result = text;
    for (int i = 0; i < withDia.length; i++) {
      result = result.replaceAll(withDia[i], withoutDia[i]);
    }
    return result.toLowerCase().trim();
  }

  String _onlyDigits(String? text) {
    if (text == null) return '';
    return text.replaceAll(RegExp(r'\D'), '');
  }

  @override
  Widget build(BuildContext context) {
    final rawQuery = _searchController.text.trim();
    final normalizedQuery = _normalizeSearch(rawQuery);
    final queryDigits = _onlyDigits(rawQuery);

    final List<Conversation> contactsMatches = [];
    final List<Conversation> messagesMatches = [];

    if (normalizedQuery.isNotEmpty) {
      // Mescla todas as fontes disponíveis: abertas, resolvidas, conversas atuais e resultados da API
      final Map<int, Conversation> mergedMap = {};
      for (final c in _openConversationsCache) {
        mergedMap[c.id] = c;
      }
      for (final c in _resolvedConversationsCache) {
        mergedMap[c.id] = c;
      }
      for (final c in _conversations) {
        mergedMap[c.id] = c;
      }
      for (final c in _apiSearchResults) {
        mergedMap[c.id] = c;
      }

      final combinedList = mergedMap.values.toList();

      for (final item in combinedList) {
        if (_selectedInboxId != null && item.inboxId != _selectedInboxId) {
          continue;
        }
        final contactName = _normalizeSearch(item.contact.name);
        final contactPhone = _normalizeSearch(item.contact.phoneNumber);
        final digitsPhone = _onlyDigits(item.contact.phoneNumber);
        final contactEmail = _normalizeSearch(item.contact.email);
        final channelName = _normalizeSearch(item.inboxName);
        final convIdStr = item.id.toString();
        final lastMsg = _cleanMessagePreview(item.lastMessageContent);
        final normLastMsg = _normalizeSearch(lastMsg);

        final nameMatch = contactName.contains(normalizedQuery);
        final phoneMatch = contactPhone.contains(normalizedQuery) ||
            (queryDigits.isNotEmpty && digitsPhone.contains(queryDigits));
        final emailMatch = contactEmail.contains(normalizedQuery);
        final channelMatch = channelName.contains(normalizedQuery);
        final idMatch = convIdStr.contains(normalizedQuery) || '#$convIdStr'.contains(normalizedQuery);
        final lastMsgMatch = normLastMsg.contains(normalizedQuery);

        String? matchingMsgContent;
        if (lastMsgMatch && item.lastMessageContent.isNotEmpty) {
          matchingMsgContent = item.lastMessageContent;
        }

        // Se o item contém lista de mensagens internas (como retornado da busca do Chatwoot)
        if (item.messageContents != null) {
          for (final c in item.messageContents!.reversed) {
            final norm = _normalizeSearch(c);
            if (norm.contains(normalizedQuery)) {
              matchingMsgContent = c;
              break;
            }
          }
        }

        // Classificação exata estilo Extensão Chatwoot
        if (nameMatch || phoneMatch || emailMatch || idMatch || channelMatch) {
          contactsMatches.add(item.copyWith(
            searchMatchType: 'contact',
          ));
        }

        if (matchingMsgContent != null) {
          messagesMatches.add(item.copyWith(
            searchMatchType: 'message',
            searchMatchSnippet: matchingMsgContent,
          ));
        }
      }
    }

    final totalSearchMatches = contactsMatches.length + messagesMatches.length;

    final topPadding = MediaQuery.of(context).padding.top;
    final topHeaderHeight = topPadding + (_isSearchVisible ? 148.0 : 98.0);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // 1. Lista de Conversas rolando de ponta a ponta por trás do topo e da pílula inferior
          Positioned.fill(
            child: RefreshIndicator(
              onRefresh: _loadConversations,
              color: Colors.white,
              backgroundColor: const Color(0xFF0F172A),
              edgeOffset: topHeaderHeight,
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                    )
                  : _errorMessage != null
                      ? Center(
                          child: Text(_errorMessage!, style: const TextStyle(color: AppColors.danger, fontSize: 13)),
                        )
                      : rawQuery.isEmpty
                          // Visualização Padrão sem busca
                          ? _activeFilter == 'mentions'
                              ? _buildMentionsView(topHeaderHeight)
                              : _conversations.isEmpty
                                  ? const Center(
                                      child: Text(
                                        'Nenhuma conversa encontrada.',
                                        style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                                      ),
                                    )
                                  : ListView.builder(
                                      padding: EdgeInsets.fromLTRB(14, topHeaderHeight + 14, 14, 105),
                                      itemCount: _conversations.length,
                                      itemBuilder: (context, index) {
                                        return _buildConversationCard(_conversations[index], searchQuery: '');
                                      },
                                    )
                          // Visualização de Busca Estilo Extensão
                          : totalSearchMatches == 0
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.search_off_rounded, size: 48, color: Color(0xFF64748B)),
                                      const SizedBox(height: 12),
                                      const Text(
                                        'Nenhum resultado encontrado',
                                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Não foram encontrados resultados contendo "$rawQuery".',
                                        style: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                                      ),
                                    ],
                                  ),
                                )
                              : ListView(
                                  padding: EdgeInsets.fromLTRB(14, topHeaderHeight + 14, 14, 105),
                                  children: [
                                    // Banner de Pesquisa estilo Extensão
                                    Container(
                                      margin: const EdgeInsets.only(bottom: 12),
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withOpacity(0.10),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(color: Colors.white.withOpacity(0.22)),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.search, size: 14, color: Colors.white),
                                          const SizedBox(width: 6),
                                          Text(
                                            '"$rawQuery"',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),

                                    // Aba TODOS: Seções Categorizadas Contatos e Mensagens
                                    if (_searchCategory == 'all') ...[
                                      // Seção Contatos
                                      if (contactsMatches.isNotEmpty) ...[
                                        GestureDetector(
                                          onTap: () => setState(() => _isContactsCollapsed = !_isContactsCollapsed),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  _isContactsCollapsed ? Icons.arrow_right : Icons.arrow_drop_down,
                                                  color: const Color(0xFF94A3B8),
                                                  size: 20,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  'Contatos (${contactsMatches.length})',
                                                  style: const TextStyle(
                                                    color: Color(0xFF94A3B8),
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        if (!_isContactsCollapsed)
                                          ...contactsMatches.map((c) => _buildConversationCard(c, searchQuery: rawQuery)),
                                      ],

                                      // Seção Mensagens
                                      if (messagesMatches.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        GestureDetector(
                                          onTap: () => setState(() => _isMessagesCollapsed = !_isMessagesCollapsed),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  _isMessagesCollapsed ? Icons.arrow_right : Icons.arrow_drop_down,
                                                  color: const Color(0xFF94A3B8),
                                                  size: 20,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  'Mensagens (${messagesMatches.length})',
                                                  style: const TextStyle(
                                                    color: Color(0xFF94A3B8),
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        if (!_isMessagesCollapsed)
                                          ...messagesMatches.map((c) => _buildConversationCard(c, searchQuery: rawQuery)),
                                      ],
                                    ] else if (_searchCategory == 'contacts') ...[
                                      ...contactsMatches.map((c) => _buildConversationCard(c, searchQuery: rawQuery)),
                                    ] else if (_searchCategory == 'messages') ...[
                                      ...messagesMatches.map((c) => _buildConversationCard(c, searchQuery: rawQuery)),
                                    ],

                                    // Botão no fim da página: "Carregar mensagens mais antigas" (estilo Extensão)
                                    if (_hasMoreSearchResults)
                                      Center(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(vertical: 16),
                                          child: GestureDetector(
                                            onTap: _isLoadingMoreSearch ? null : () => _loadMoreSearch(rawQuery),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                              decoration: BoxDecoration(
                                                color: Colors.white.withOpacity(0.12),
                                                borderRadius: BorderRadius.circular(20),
                                                border: Border.all(color: Colors.white.withOpacity(0.24)),
                                                boxShadow: const [
                                                  BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 2)),
                                                ],
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  if (_isLoadingMoreSearch)
                                                    const SizedBox(
                                                      width: 14,
                                                      height: 14,
                                                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                                    )
                                                  else
                                                    const Icon(Icons.history_rounded, size: 16, color: Colors.white),
                                                  const SizedBox(width: 6),
                                                  Text(
                                                    _isLoadingMoreSearch ? 'Carregando mais antigas...' : 'Carregar mensagens mais antigas',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w600,
                                                      color: Colors.white,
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
            ),
          ),

          // 2. Cabeçalho Glassmorphic Translúcido Flutuante (Título + Busca + Chips)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  padding: EdgeInsets.only(top: topPadding + 8, bottom: 8),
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Título "Conversas" + Botão + Nova Mensagem + Lupa + Seletor de Caixa de Entrada
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        child: Row(
                          children: [
                            const Text(
                              'Conversas',
                              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
                            ),
                            const Spacer(),
                            // Grupo de ações do topo com física de empurrar botões vizinhos
                            ExpressiveButtonGroup(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Botão + Nova Mensagem à esquerda da lupa
                                  ExpressiveGroupItem(
                                    index: 0,
                                    pushDistance: 6.5,
                                    pressedScaleX: 1.08,
                                    pressedScaleY: 0.92,
                                    onTap: _openNewConversationSheet,
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: const LinearGradient(
                                          colors: [Color(0xFF255784), Color(0xFF3A75A4)],
                                        ),
                                        border: Border.all(
                                          color: Colors.white.withOpacity(0.35),
                                          width: 1.0,
                                        ),
                                        boxShadow: [
                                          BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 8, offset: const Offset(0, 2)),
                                        ],
                                      ),
                                      child: const Icon(
                                        Icons.add_rounded,
                                        size: 20,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  // Ícone de Lupa (sempre circular)
                                  ExpressiveGroupItem(
                                    index: 1,
                                    pushDistance: 6.5,
                                    pressedScaleX: 1.08,
                                    pressedScaleY: 0.92,
                                    onTap: _toggleSearchVisibility,
                                    child: AnimatedContainer(
                                      duration: ExpressiveSprings.defaultEffectsDuration,
                                      curve: ExpressiveSprings.defaultEffects,
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: _isSearchVisible
                                              ? const [Color(0xFF255784), Color(0xFF3A75A4)]
                                              : [
                                                  Colors.white.withOpacity(0.18),
                                                  Colors.white.withOpacity(0.06),
                                                ],
                                        ),
                                        border: Border.all(
                                          color: _isSearchVisible
                                              ? Colors.white.withOpacity(0.35)
                                              : Colors.white.withOpacity(0.24),
                                          width: 1.0,
                                        ),
                                        boxShadow: [
                                          BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 8, offset: const Offset(0, 2)),
                                        ],
                                      ),
                                      child: AnimatedSwitcher(
                                        duration: ExpressiveSprings.fastSpatialDuration,
                                        switchInCurve: ExpressiveSprings.fastSpatial,
                                        switchOutCurve: Curves.easeIn,
                                        transitionBuilder: (child, anim) => ScaleTransition(
                                          scale: anim,
                                          child: child,
                                        ),
                                        child: Icon(
                                          _isSearchVisible ? Icons.search_off_rounded : Icons.search_rounded,
                                          key: ValueKey(_isSearchVisible),
                                          size: 19,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (_hasMultipleInboxes) ...[
                                    const SizedBox(width: 8),
                                    _buildInboxSelectorButton(groupIndex: 2),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Barra de Pesquisa Animada (Física M3 Expressive)
                      AnimatedSize(
                        duration: ExpressiveSprings.defaultSpatialDuration,
                        curve: ExpressiveSprings.safeSpatial,
                        alignment: Alignment.topCenter,
                        child: _isSearchVisible
                            ? AnimatedOpacity(
                                duration: ExpressiveSprings.defaultEffectsDuration,
                                opacity: _isSearchVisible ? 1.0 : 0.0,
                                curve: ExpressiveSprings.defaultEffects,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                                  child: TextField(
                                    controller: _searchController,
                                    focusNode: _searchFocusNode,
                                    onChanged: _onSearchChanged,
                                    style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.white.withOpacity(0.08),
                                      hintText: 'Pesquisar nome, telefone ou mensagem...',
                                      hintStyle: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.85)),
                                      prefixIcon: const Icon(Icons.search, size: 18, color: Colors.white),
                                      suffixIcon: _searchController.text.isNotEmpty
                                          ? IconButton(
                                              icon: const Icon(Icons.clear, size: 16, color: Colors.white),
                                              onPressed: () {
                                                _searchController.clear();
                                                _onSearchChanged('');
                                              },
                                            )
                                          : null,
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
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      // Chips de Filtro / Categorias de Busca com física de empurrar vizinhos
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                        child: ExpressiveButtonGroup(
                          child: Row(
                            children: [
                              if (_hasMultipleInboxes && _selectedInboxId != null && _inboxMap.containsKey(_selectedInboxId)) ...[
                                ExpressiveGroupItem(
                                  index: 0,
                                  pushDistance: 7.5,
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    setState(() => _selectedInboxId = null);
                                    _loadConversations();
                                  },
                                  child: Container(
                                    height: 34,
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF065F46),
                                      borderRadius: BorderRadius.circular(18),
                                      border: Border.all(color: const Color(0xFF10B981), width: 1.0),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFF10B981).withOpacity(0.25),
                                          blurRadius: 8,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment: CrossAxisAlignment.center,
                                      children: [
                                        Text(
                                          '📥 ${_inboxMap[_selectedInboxId]!}',
                                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF34D399)),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(Icons.close_rounded, size: 15, color: Color(0xFF34D399)),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              if (rawQuery.isNotEmpty) ...[
                                _buildSearchCategoryChip('Todos ($totalSearchMatches)', 'all', groupIndex: 1),
                                const SizedBox(width: 8),
                                _buildSearchCategoryChip('Contatos (${contactsMatches.length})', 'contacts', groupIndex: 2),
                                const SizedBox(width: 8),
                                _buildSearchCategoryChip('Mensagens (${messagesMatches.length})', 'messages', groupIndex: 3),
                              ] else ...[
                                _buildFilterChip('Em Progresso', 'progress', groupIndex: 1),
                                if (_mineCount > 0) ...[
                                  const SizedBox(width: 8),
                                  _buildFilterChip('Minhas ($_mineCount)', 'mine', groupIndex: 2),
                                ],
                                if (_userMentions.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  _buildFilterChip(
                                    'Menções (@) (${_userMentions.length})',
                                    'mentions',
                                    isMention: true,
                                    groupIndex: 3,
                                  ),
                                ],
                                const SizedBox(width: 8),
                                _buildFilterChip('Concluídas', 'resolved', groupIndex: 4),
                              ],
                            ],
                          ),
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

  Widget _buildSearchCategoryChip(String label, String key, {int groupIndex = 0}) {
    final isSelected = _searchCategory == key;
    return ExpressiveGroupItem(
      index: groupIndex,
      pushDistance: 7.5,
      pressedScaleX: 1.07,
      pressedScaleY: 0.94,
      onTap: () => setState(() => _searchCategory = key),
      child: AnimatedContainer(
        duration: ExpressiveSprings.defaultEffectsDuration,
        curve: ExpressiveSprings.defaultEffects,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: isSelected
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF255784), Color(0xFF3A75A4)],
                )
              : LinearGradient(colors: [Colors.white.withOpacity(0.14), Colors.white.withOpacity(0.05)]),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? Colors.white.withOpacity(0.35) : Colors.white.withOpacity(0.20),
            width: 1.0,
          ),
          boxShadow: isSelected
              ? [BoxShadow(color: const Color(0xFF255784).withOpacity(0.40), blurRadius: 8, offset: const Offset(0, 2))]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected ? Colors.white : Colors.white.withOpacity(0.85),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterChip(String label, String key, {bool isMention = false, int groupIndex = 0}) {
    final isSelected = _activeFilter == key;

    return ExpressiveGroupItem(
      index: groupIndex,
      pushDistance: 7.5,
      pressedScaleX: 1.07,
      pressedScaleY: 0.94,
      onTap: () {
        if (_activeFilter != key) {
          setState(() => _activeFilter = key);
          _loadConversations();
        }
      },
      child: AnimatedContainer(
        duration: ExpressiveSprings.defaultEffectsDuration,
        curve: ExpressiveSprings.defaultEffects,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: isSelected
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF255784), Color(0xFF3A75A4)],
                )
              : LinearGradient(colors: [Colors.white.withOpacity(0.14), Colors.white.withOpacity(0.05)]),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? Colors.white.withOpacity(0.35) : Colors.white.withOpacity(0.20),
            width: 1.0,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: const Color(0xFF255784).withOpacity(0.40),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  )
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected ? Colors.white : Colors.white.withOpacity(0.85),
          ),
        ),
      ),
    );
  }
  Widget _buildInboxSelectorButton({int groupIndex = 2}) {
    final isFiltered = _selectedInboxId != null;
    final selectedName = isFiltered ? _inboxMap[_selectedInboxId] : null;

    return ExpressiveGroupItem(
      index: groupIndex,
      pushDistance: 6.5,
      pressedScaleX: 1.06,
      pressedScaleY: 0.94,
      onTap: _showInboxSelectionSheet,
      child: AnimatedContainer(
        duration: ExpressiveSprings.defaultEffectsDuration,
        curve: ExpressiveSprings.defaultEffects,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isFiltered
                ? [
                    const Color(0xFF059669).withOpacity(0.85),
                    const Color(0xFF047857).withOpacity(0.65),
                  ]
                : [
                    Colors.white.withOpacity(0.16),
                    Colors.white.withOpacity(0.06),
                  ],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isFiltered ? const Color(0xFF34D399) : Colors.white.withOpacity(0.24),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: isFiltered ? const Color(0xFF10B981).withOpacity(0.3) : Colors.black.withOpacity(0.15),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Icon(
              Icons.all_inbox_rounded,
              size: 17,
              color: Colors.white,
            ),
            const SizedBox(width: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Text(
                selectedName ?? 'Todas',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: Colors.white.withOpacity(0.85),
            ),
          ],
        ),
      ),
    );
  }

  void _showInboxSelectionSheet() {
    HapticFeedback.lightImpact();

    int countForInbox(int? inboxId) {
      if (inboxId == null) return _openConversationsCache.length;
      return _openConversationsCache.where((c) => c.inboxId == inboxId).length;
    }

    showExpressiveModalBottomSheet<void>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => FrostedModalShell(
        icon: Icons.all_inbox_rounded,
        title: 'Caixas de Entrada',
        subtitle: 'Selecione uma caixa para filtrar conversas',
        maxHeight: MediaQuery.of(context).size.height * 0.72,
        headerTrailing: _selectedInboxId != null
            ? TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  setState(() => _selectedInboxId = null);
                  _loadConversations();
                },
                child: const Text('Limpar', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.bold)),
              )
            : null,
        body: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildInboxOptionTile(
                name: 'Todas as Caixas de Entrada',
                count: countForInbox(null),
                isSelected: _selectedInboxId == null,
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _selectedInboxId = null);
                  _loadConversations();
                },
              ),
              const SizedBox(height: 4),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    for (final entry in _inboxMap.entries)
                      _buildInboxOptionTile(
                        name: entry.value,
                        count: countForInbox(entry.key),
                        isSelected: _selectedInboxId == entry.key,
                        onTap: () {
                          Navigator.pop(ctx);
                          setState(() => _selectedInboxId = entry.key);
                          _loadConversations();
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInboxOptionTile({
    required String name,
    required int count,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      tileColor: isSelected ? Colors.white.withOpacity(0.12) : Colors.transparent,
      leading: Icon(
        isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
        color: isSelected ? Colors.white : Colors.white38,
        size: 20,
      ),
      title: Text(
        name,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          color: isSelected ? Colors.white : Colors.white70,
        ),
      ),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? Colors.white.withOpacity(0.35) : Colors.white.withOpacity(0.12),
          ),
        ),
        child: Text(
          '$count',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: isSelected ? Colors.white : Colors.white70,
          ),
        ),
      ),
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
    );
  }

  // Helper para destacar o termo de pesquisa em textos
  TextSpan _buildHighlightedText({
    required String text,
    required String query,
    required TextStyle baseStyle,
    required TextStyle highlightStyle,
  }) {
    if (query.isEmpty) return TextSpan(text: text, style: baseStyle);
    final normText = _normalizeSearch(text);
    final normQuery = _normalizeSearch(query);

    final idx = normText.indexOf(normQuery);
    if (idx < 0) return TextSpan(text: text, style: baseStyle);

    final before = text.substring(0, idx);
    final match = text.substring(idx, idx + query.length);
    final after = text.substring(idx + query.length);

    return TextSpan(
      children: [
        TextSpan(text: before, style: baseStyle),
        TextSpan(text: match, style: highlightStyle),
        _buildHighlightedText(
          text: after,
          query: query,
          baseStyle: baseStyle,
          highlightStyle: highlightStyle,
        ),
      ],
    );
  }

  Widget _buildMentionsView(double topHeaderHeight) {
    if (_isLoadingMentions && _userMentions.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: Color(0xFFC084FC)),
            ),
            SizedBox(height: 14),
            Text('Buscando menções em conversas ativas...', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
          ],
        ),
      );
    }

    if (_userMentions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFC084FC).withOpacity(0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.alternate_email_rounded, size: 40, color: Color(0xFFC084FC)),
              ),
              const SizedBox(height: 16),
              const Text(
                'Nenhuma Menção Encontrada',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              const SizedBox(height: 6),
              const Text(
                'Você não possui menções em notas privadas nas conversas ativas.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Color(0xFF94A3B8), height: 1.4),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(14, topHeaderHeight + 14, 14, 105),
      itemCount: _userMentions.length,
      itemBuilder: (context, index) {
        return _buildMentionCard(_userMentions[index]);
      },
    );
  }

  Widget _buildMentionCard(Map<String, dynamic> item) {
    final conv = item['conversation'] as Conversation;
    final messageId = item['messageId'] as int;
    final senderName = item['senderName'] as String;
    final rawContent = item['content'] as String;
    final createdAt = item['createdAt'] as DateTime;
    final cleanContent = rawContent.replaceAll(RegExp(r'\[@([^\]]+)\]\(mention:\/\/user\/\d+\/[^\)]+\)'), '@\$1');

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _buildFrostedCard(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () {
              Navigator.push(
                context,
                ExpressivePageRoute(
                  builder: (_) => ChatDetailScreen(
                    conversation: conv,
                    targetMessageId: messageId,
                  ),
                ),
              ).then((_) => _loadConversations(silent: true));
            },
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: Colors.white.withOpacity(0.16),
                        backgroundImage: (conv.contact.thumbnail != null && conv.contact.thumbnail!.isNotEmpty)
                            ? CachedNetworkImageProvider(conv.contact.thumbnail!)
                            : null,
                        child: (conv.contact.thumbnail == null || conv.contact.thumbnail!.isEmpty)
                            ? Text(
                                _getInitials(conv.contact.name),
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                              )
                            : null,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              conv.contact.name,
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Colors.white),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Text(
                                  '#${conv.id}',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                                ),
                                if (conv.inboxName != null) ...[
                                  const Text(' • ', style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981).withOpacity(0.14),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(color: const Color(0xFF10B981).withOpacity(0.45)),
                                    ),
                                    child: Text(
                                      conv.inboxName!,
                                      style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: Color(0xFF34D399)),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      Text(
                        _formatTime(createdAt),
                        style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3B0764).withOpacity(0.35),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFC084FC).withOpacity(0.35)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.lock_rounded, size: 12, color: Color(0xFFC084FC)),
                            const SizedBox(width: 4),
                            Text(
                              'Nota de $senderName',
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFFE9D5FF)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          cleanContent,
                          style: const TextStyle(fontSize: 12.5, color: Colors.white, height: 1.35),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Icon(Icons.arrow_forward_rounded, size: 12, color: Colors.white.withOpacity(0.80)),
                      const SizedBox(width: 4),
                      Text(
                        'Abrir e focar na mensagem',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white.withOpacity(0.80)),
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

  static final RegExp _previewFormatRegex = RegExp(
    r'(```[\s\S]+?```)|(`[^`\n]+`)|(\*\*(?!\s)[\s\S]+?(?<!\s)\*\*)|(\*(?!\s)[^*\n]+?(?<!\s)\*)|(~~(?!\s)[^~\n]+?(?<!\s)~~)|(~(?!\s)[^~\n]+?(?<!\s)~)|((?<![a-zA-Z0-9])_(?!\s)[^_\n]+?(?<!\s)_(?![a-zA-Z0-9]))',
  );

  List<InlineSpan> _buildFormattedPreviewSpans(String input, TextStyle baseStyle, {int depth = 0}) {
    if (input.isEmpty) return const [];
    if (depth > 3) return [TextSpan(text: input, style: baseStyle)];

    final matches = _previewFormatRegex.allMatches(input);
    if (matches.isEmpty) return [TextSpan(text: input, style: baseStyle)];

    final spans = <InlineSpan>[];
    int lastEnd = 0;

    for (final match in matches) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: input.substring(lastEnd, match.start), style: baseStyle));
      }
      final full = match.group(0)!;
      if (match.group(1) != null && full.length >= 6) {
        final inner = full.substring(3, full.length - 3).trim();
        spans.add(TextSpan(
          text: ' $inner ',
          style: baseStyle.copyWith(fontFamily: 'monospace', backgroundColor: Colors.black.withOpacity(0.35)),
        ));
      } else if (match.group(2) != null && full.length >= 2) {
        final inner = full.substring(1, full.length - 1);
        spans.add(TextSpan(
          text: ' $inner ',
          style: baseStyle.copyWith(fontFamily: 'monospace', backgroundColor: Colors.black.withOpacity(0.35)),
        ));
      } else if (match.group(3) != null && full.length >= 4) {
        final inner = full.substring(2, full.length - 2);
        spans.addAll(_buildFormattedPreviewSpans(inner, baseStyle.copyWith(fontWeight: FontWeight.w700, color: Colors.white), depth: depth + 1));
      } else if (match.group(4) != null && full.length >= 2) {
        final inner = full.substring(1, full.length - 1);
        spans.addAll(_buildFormattedPreviewSpans(inner, baseStyle.copyWith(fontWeight: FontWeight.w700, color: Colors.white), depth: depth + 1));
      } else if (match.group(5) != null && full.length >= 4) {
        final inner = full.substring(2, full.length - 2);
        spans.addAll(_buildFormattedPreviewSpans(inner, baseStyle.copyWith(decoration: TextDecoration.lineThrough, decorationColor: baseStyle.color), depth: depth + 1));
      } else if (match.group(6) != null && full.length >= 2) {
        final inner = full.substring(1, full.length - 1);
        spans.addAll(_buildFormattedPreviewSpans(inner, baseStyle.copyWith(decoration: TextDecoration.lineThrough, decorationColor: baseStyle.color), depth: depth + 1));
      } else if (match.group(7) != null && full.length >= 2) {
        final inner = full.substring(1, full.length - 1);
        spans.addAll(_buildFormattedPreviewSpans(inner, baseStyle.copyWith(fontStyle: FontStyle.italic), depth: depth + 1));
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

  Widget _buildConversationCard(Conversation conv, {required String searchQuery}) {
    final contact = conv.contact;
    final timeStr = conv.lastActivityAt != null ? _formatTime(conv.lastActivityAt) : '';
    final initials = _getInitials(contact.name);
    final inbox = conv.inboxName ?? (_inboxMap[conv.inboxId] ?? '');
    final assignee = conv.assigneeName;

    // Subtítulo: Se veio de correspondência de mensagem, mostra 💬 "trecho"
    final bool isSnippet = conv.searchMatchSnippet != null && conv.searchMatchSnippet!.isNotEmpty;
    final String messageDisplay = isSnippet
        ? '💬 "${conv.searchMatchSnippet!}"'
        : _cleanMessagePreview(conv.lastMessageContent);

    final cardContent = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
          onTap: () async {
            if (_openSwipeConvId != null) {
              setState(() => _openSwipeConvId = null);
              return;
            }
            // Zera o contador de não lidas imediatamente na memória e no cache para o badge sumir na hora
            setState(() {
              final idx = _conversations.indexWhere((c) => c.id == conv.id);
              if (idx != -1) {
                _conversations[idx] = _conversations[idx].copyWith(unreadCount: 0);
              }
              final openIdx = _openConversationsCache.indexWhere((c) => c.id == conv.id);
              if (openIdx != -1) {
                _openConversationsCache[openIdx] = _openConversationsCache[openIdx].copyWith(unreadCount: 0);
              }
            });
            ConversationsCacheService.saveConversations(_openConversationsCache);

            await Navigator.push(
              context,
              ExpressivePageRoute(
                builder: (_) => ChatDetailScreen(conversation: conv),
              ),
            );
            _loadConversations();
          },
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Avatar
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withOpacity(0.14),
                    border: Border.all(color: Colors.white.withOpacity(0.28), width: 1.0),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: (contact.thumbnail != null && contact.thumbnail!.isNotEmpty)
                      ? CachedNetworkImage(
                          imageUrl: contact.thumbnail!,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => Center(
                            child: Text(
                              initials,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Colors.white),
                            ),
                          ),
                          errorWidget: (_, __, ___) => Center(
                            child: Text(
                              initials,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Colors.white),
                            ),
                          ),
                        )
                      : Center(
                          child: Text(
                            initials,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Colors.white),
                          ),
                        ),
                ),
                const SizedBox(width: 12),

                // Conteúdo Principal
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Linha Topo: Nome + Telefone e Hora
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: RichText(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              text: TextSpan(
                                children: [
                                  _buildHighlightedText(
                                    text: contact.name,
                                    query: searchQuery,
                                    baseStyle: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: conv.unreadCount > 0 ? FontWeight.w700 : FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                    highlightStyle: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                      backgroundColor: Colors.white.withOpacity(0.24),
                                    ),
                                  ),
                                  if (contact.phoneNumber != null && contact.phoneNumber!.isNotEmpty)
                                    TextSpan(
                                      children: [
                                        const TextSpan(text: ' • ', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                                        _buildHighlightedText(
                                          text: contact.phoneNumber!,
                                          query: searchQuery,
                                          baseStyle: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w400,
                                            color: Color(0xFF94A3B8),
                                          ),
                                          highlightStyle: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                            backgroundColor: Colors.white.withOpacity(0.20),
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            timeStr,
                            style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),

                      // Linha do Meio: Última Mensagem ou Trecho Localizado
                      Row(
                        children: [
                          Expanded(
                            child: RichText(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              text: TextSpan(
                                children: [
                                  if (conv.hasUnreadMentions)
                                    const TextSpan(
                                      text: '🔒 ',
                                      style: TextStyle(fontSize: 12, color: Color(0xFFF59E0B)),
                                    ),
                                  if (searchQuery.isEmpty)
                                    ..._buildFormattedPreviewSpans(
                                      messageDisplay,
                                      TextStyle(
                                        fontSize: 12,
                                        color: isSnippet
                                            ? const Color(0xFFE2E8F0)
                                            : conv.unreadCount > 0
                                                ? Colors.white
                                                : const Color(0xFFCBD5E1),
                                        fontWeight: isSnippet
                                            ? FontWeight.w500
                                            : conv.unreadCount > 0
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                      ),
                                    )
                                  else
                                    _buildHighlightedText(
                                      text: messageDisplay,
                                      query: searchQuery,
                                      baseStyle: TextStyle(
                                        fontSize: 12,
                                        color: isSnippet
                                            ? const Color(0xFFE2E8F0)
                                            : conv.unreadCount > 0
                                                ? Colors.white
                                                : const Color(0xFFCBD5E1),
                                        fontWeight: isSnippet
                                            ? FontWeight.w500
                                            : conv.unreadCount > 0
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                      ),
                                      highlightStyle: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        backgroundColor: Colors.white.withOpacity(0.24),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (conv.unreadCount > 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${conv.unreadCount}',
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Linha Inferior: Rótulos (Lembrete, Caixa de Entrada e Atribuído)
                      ValueListenableBuilder<List<Reminder>>(
                        valueListenable: ReminderService.remindersNotifier,
                        builder: (_, allReminders, __) {
                          final contactReminders = allReminders
                              .where((r) => r.contactId == contact.id && !r.isCompleted)
                              .toList();
                          final hasReminder = contactReminders.isNotEmpty;

                          return Wrap(
                            alignment: WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              // Rótulo de Lembrete associado ao contato
                              if (hasReminder)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF59E0B).withOpacity(0.16),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: const Color(0xFFF59E0B).withOpacity(0.55),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.bookmark_rounded,
                                        size: 11,
                                        color: Color(0xFFFBBF24),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        contactReminders.length > 1
                                            ? 'LEMBRETE (${contactReminders.length})'
                                            : 'LEMBRETE',
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFFBBF24),
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                              // Rótulo Resolvido (se for conversa concluída)
                              if (conv.status == 'resolved')
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.10),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: Colors.white.withOpacity(0.24)),
                                  ),
                                  child: const Text(
                                    'CONCLUÍDA',
                                    style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.bold, color: Color(0xFFCBD5E1)),
                                  ),
                                ),

                              // Rótulo da Caixa de Entrada
                              if (inbox.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981).withOpacity(0.14),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: const Color(0xFF10B981).withOpacity(0.50)),
                                  ),
                                  child: Text(
                                    inbox.toUpperCase(),
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF34D399),
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ),

                              // Rótulo de Atribuição (Pessoa Atribuída)
                              if (assignee != null && assignee.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF8B5CF6).withOpacity(0.16),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: const Color(0xFF8B5CF6).withOpacity(0.50)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.person_outline_rounded, size: 11, color: Color(0xFFC084FC)),
                                      const SizedBox(width: 4),
                                      Text(
                                        assignee.trim().split(RegExp(r'\s+')).first,
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFC084FC),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );

    final bool showAccept = _userId == null || conv.assigneeId != _userId;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _SwipeableConversationTile(
        key: ValueKey('conv_swipe_${conv.id}_${conv.searchMatchType ?? 'main'}'),
        isOpen: _openSwipeConvId == conv.id,
        showAccept: showAccept,
        playPeekHint: searchQuery.isEmpty && _hintSwipeConvId == conv.id,
        onPeekCompleted: () {
          if (mounted && _hintSwipeConvId == conv.id) {
            setState(() => _hintSwipeConvId = null);
          }
        },
        onOpenChanged: (open) {
          setState(() {
            if (open) {
              _openSwipeConvId = conv.id;
            } else if (_openSwipeConvId == conv.id) {
              _openSwipeConvId = null;
            }
          });
        },
        onAccept: () => _acceptConversation(conv),
        onResolve: () => _resolveConversation(conv),
        cardBuilder: (swipeProgress, child) => _buildFrostedCard(
          isHighlighted: conv.unreadCount > 0,
          swipeProgress: swipeProgress,
          child: child,
        ),
        child: cardContent,
      ),
    );
  }

  Widget _buildFrostedCard({
    required Widget child,
    EdgeInsetsGeometry? padding,
    bool isHighlighted = false,
    double swipeProgress = 0.0,
    Color? borderColor,
    double? borderWidth,
  }) {
    final t = swipeProgress.clamp(0.0, 1.0);
    // Ao deslizar, o lado direito mais escuro do card fica levemente transparente com blur, revelando os botões por baixo
    final leftOpacity = lerpDouble(isHighlighted ? 0.92 : 0.86, isHighlighted ? 0.72 : 0.66, t)!;
    final rightOpacity = lerpDouble(isHighlighted ? 0.96 : 0.94, isHighlighted ? 0.42 : 0.36, t)!;
    final blurSigma = lerpDouble(12.0, 16.0, t)!;

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: isHighlighted
                  ? [
                      const Color(0xFF1C2A44).withOpacity(leftOpacity),
                      const Color(0xFF0E172A).withOpacity(rightOpacity),
                    ]
                  : [
                      const Color(0xFF141E32).withOpacity(leftOpacity),
                      const Color(0xFF0B1120).withOpacity(rightOpacity),
                    ],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: borderColor ??
                  (isHighlighted
                      ? Colors.white.withOpacity(lerpDouble(0.26, 0.34, t)!)
                      : Colors.white.withOpacity(lerpDouble(0.11, 0.22, t)!)),
              width: borderWidth ?? (isHighlighted ? 1.2 : 1.0),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isHighlighted ? 0.34 : 0.28),
                blurRadius: isHighlighted ? 18 : 14,
                offset: Offset(0, isHighlighted ? 6 : 4),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

class _SwipeableConversationTile extends StatefulWidget {
  final Widget child;
  final Widget Function(double swipeProgress, Widget child) cardBuilder;
  final bool isOpen;
  final bool showAccept;
  final bool playPeekHint;
  final VoidCallback? onPeekCompleted;
  final ValueChanged<bool> onOpenChanged;
  final VoidCallback onAccept;
  final VoidCallback onResolve;

  const _SwipeableConversationTile({
    super.key,
    required this.child,
    required this.cardBuilder,
    required this.isOpen,
    this.showAccept = true,
    this.playPeekHint = false,
    this.onPeekCompleted,
    required this.onOpenChanged,
    required this.onAccept,
    required this.onResolve,
  });

  @override
  State<_SwipeableConversationTile> createState() => _SwipeableConversationTileState();
}

class _SwipeableConversationTileState extends State<_SwipeableConversationTile> with SingleTickerProviderStateMixin {
  double get _maxExtent => widget.showAccept ? 158.0 : 84.0;

  late final AnimationController _controller;
  double _dragOffset = 0.0;
  bool _isDragging = false;
  bool _peekStarted = false;
  bool _peekCancelled = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.isOpen ? 1.0 : 0.0,
    );
    _dragOffset = widget.isOpen ? _maxExtent : 0.0;
    if (widget.playPeekHint) {
      _schedulePeekHint();
    }
  }

  @override
  void didUpdateWidget(covariant _SwipeableConversationTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.playPeekHint && widget.playPeekHint && !_peekStarted) {
      _schedulePeekHint();
    }
    if (!_isDragging && oldWidget.isOpen != widget.isOpen) {
      _peekCancelled = true;
      _animateTo(widget.isOpen ? 1.0 : 0.0);
    }
  }

  Future<void> _schedulePeekHint() async {
    if (_peekStarted) return;
    _peekStarted = true;
    await Future.delayed(const Duration(milliseconds: 650));
    if (!mounted || _peekCancelled || _isDragging || widget.isOpen) {
      widget.onPeekCompleted?.call();
      return;
    }
    // Leve movimento para a esquerda revelando parcialmente Aceitar e Finalizar na direita
    await _controller.animateTo(
      0.66,
      duration: const Duration(milliseconds: 480),
      curve: Curves.easeOutCubic,
    );
    if (!mounted || _peekCancelled || _isDragging || widget.isOpen) {
      widget.onPeekCompleted?.call();
      return;
    }
    await Future.delayed(const Duration(milliseconds: 520));
    if (!mounted || _peekCancelled || _isDragging || widget.isOpen) {
      widget.onPeekCompleted?.call();
      return;
    }
    await _controller.animateTo(
      0.0,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeInOutCubic,
    );
    if (mounted) {
      widget.onPeekCompleted?.call();
    }
  }

  void _animateTo(double target) {
    _controller.animateTo(
      target,
      duration: ExpressiveSprings.fastSpatialDuration,
      curve: ExpressiveSprings.safeSpatial,
    );
  }

  @override
  void dispose() {
    _peekCancelled = true;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onHorizontalDragStart: (_) {
        _peekCancelled = true;
        _isDragging = true;
        _dragOffset = _controller.value * _maxExtent;
      },
      onHorizontalDragUpdate: (details) {
        setState(() {
          // Deslizar para a esquerda (delta.dx < 0) revela os botões no lado direito
          _dragOffset = (_dragOffset - details.delta.dx).clamp(0.0, _maxExtent);
          _controller.value = _dragOffset / _maxExtent;
        });
      },
      onHorizontalDragEnd: (details) {
        _isDragging = false;
        final vx = details.primaryVelocity ?? 0.0;
        final shouldOpen = vx < -260 || (vx < 260 && _controller.value > 0.38);
        _animateTo(shouldOpen ? 1.0 : 0.0);
        if (shouldOpen != widget.isOpen) {
          widget.onOpenChanged(shouldOpen);
        }
      },
      onHorizontalDragCancel: () {
        _isDragging = false;
        _animateTo(widget.isOpen ? 1.0 : 0.0);
      },
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final progress = _controller.value;
          final offset = progress * _maxExtent;
          // Aparece logo no início do arrasto para aparecer borrado sob o vidro translúcido do card
          final revealOpacity = (progress * 2.6).clamp(0.0, 1.0);

          return Stack(
            clipBehavior: Clip.none,
            children: [
              // Painel de ações revelado à direita ao deslizar para a esquerda
              if (offset > 0.5)
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Opacity(
                      opacity: revealOpacity,
                      child: SizedBox(
                        width: _maxExtent - 8,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Botão Finalizar (Verde — finaliza e remove da lista)
                            Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  _animateTo(0.0);
                                  widget.onResolve();
                                },
                                child: Container(
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [Color(0xFF047857), Color(0xFF10B981)],
                                    ),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: Colors.white.withOpacity(0.28), width: 1.0),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withOpacity(0.20),
                                        blurRadius: 10,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  child: const Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.task_alt_rounded, color: Colors.white, size: 22),
                                      SizedBox(height: 4),
                                      Text(
                                        'Finalizar',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (widget.showAccept) ...[
                              const SizedBox(width: 6),
                              // Botão Aceitar (Azul — abre e atribui ao usuário logado; oculto se já atribuída a mim)
                              Expanded(
                                child: GestureDetector(
                                  onTap: () {
                                    _animateTo(0.0);
                                    widget.onAccept();
                                  },
                                  child: Container(
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [Color(0xFF255784), Color(0xFF3A75A4)],
                                      ),
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(color: Colors.white.withOpacity(0.28), width: 1.0),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withOpacity(0.20),
                                          blurRadius: 10,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: const Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(Icons.how_to_reg_rounded, color: Colors.white, size: 22),
                                        SizedBox(height: 4),
                                        Text(
                                          'Aceitar',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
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
                      ),
                    ),
                  ),
                ),

              // Card principal que desliza para a esquerda, ficando translúcido com blur sobre os botões
              Transform.translate(
                offset: Offset(-offset, 0),
                child: widget.cardBuilder(progress, child!),
              ),
            ],
          );
        },
        child: widget.child,
      ),
    );
  }
}

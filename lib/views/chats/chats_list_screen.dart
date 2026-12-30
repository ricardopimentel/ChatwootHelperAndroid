import 'dart:async';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import '../../core/constants/app_colors.dart';
import '../../core/motion/expressive_motion.dart';
import '../../core/services/home_search_bridge.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/audio_feedback_service.dart';
import '../../core/storage/conversations_cache_service.dart';
import '../../core/storage/storage_service.dart';
import '../../core/theme/app_liquid_glass.dart';
import '../../models/conversation.dart';
import '../../models/reminder.dart';
import '../../services/chatwoot_service.dart';
import '../../services/reminder_service.dart';
import '../../widgets/auto_hide_scroll_header.dart';
import '../../widgets/frosted_modal_shell.dart';
import '../../widgets/liquid_segmented_control.dart';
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
  final _scrollController = ScrollController();
  final _headerController = ScrollHeaderVisibilityController();
  bool _isSearchVisible = false;
  bool _isUserScrolling = false;
  List<Conversation>? _pendingSilentConversations;
  String _lastRenderedFingerprint = '';
  DateTime? _lastMentionsFetchAt;
  bool _hasSyncedFcmOnce = false;
  Map<int, int> _reminderCountByContact = {};
  List<Conversation> _conversations = [];
  List<Conversation> _openConversationsCache = [];
  List<Conversation> _resolvedConversationsCache = [];

  // Busca profunda estilo Extensão
  Timer? _searchDebounceTimer;
  List<Conversation> _apiSearchResults = [];
  String _lastSearchQuery = '';
  int _searchPage = 1;
  bool _isSearchingApi = false;
  int _searchRequestSeq = 0;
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
    _scrollController.addListener(_onListScroll);
    HomeSearchBridge.chatsToggleTick.addListener(_onExternalSearchToggle);
    ReminderService.remindersNotifier.addListener(_rebuildReminderCounts);
    _rebuildReminderCounts();
    _loadConversations();
    _pollingTimer = Timer.periodic(const Duration(seconds: 12), (_) => _loadConversations(silent: true));
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _searchDebounceTimer?.cancel();
    _scrollController.removeListener(_onListScroll);
    _scrollController.dispose();
    _headerController.dispose();
    HomeSearchBridge.chatsToggleTick.removeListener(_onExternalSearchToggle);
    ReminderService.remindersNotifier.removeListener(_rebuildReminderCounts);
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _rebuildReminderCounts() {
    final map = <int, int>{};
    for (final r in ReminderService.remindersNotifier.value) {
      if (!r.isCompleted) {
        map[r.contactId] = (map[r.contactId] ?? 0) + 1;
      }
    }
    if (mounted) {
      setState(() => _reminderCountByContact = map);
    } else {
      _reminderCountByContact = map;
    }
  }

  String _conversationsFingerprint(List<Conversation> list) {
    final sb = StringBuffer()..write(list.length)..write('|')..write(_mineCount)..write('|');
    for (final c in list) {
      sb
        ..write(c.id)
        ..write(':')
        ..write(c.unreadCount)
        ..write(':')
        ..write(c.assigneeId ?? -1)
        ..write(':')
        ..write(c.status)
        ..write(':')
        ..write(c.lastActivityAt?.millisecondsSinceEpoch ?? 0)
        ..write(':')
        ..write(c.lastMessageContent.hashCode)
        ..write(';');
    }
    return sb.toString();
  }

  void _onListScroll() {
    _headerController.handleScroll(_scrollController, forceVisible: _isSearchVisible);
  }

  void _onExternalSearchToggle() {
    if (!mounted) return;
    _toggleSearchVisibility();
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
      HomeSearchBridge.chatsSearchOpen.value = _isSearchVisible;
      if (_isSearchVisible) {
        _headerController.show();
        Future.delayed(const Duration(milliseconds: 150), () {
          if (mounted) _searchFocusNode.requestFocus();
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

    // Sincroniza o token FCM apenas uma vez na abertura (não a cada polling de 12s)
    if (!_hasSyncedFcmOnce) {
      _hasSyncedFcmOnce = true;
      NotificationService.autoSyncToken();
    }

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

        final nextFingerprint = _conversationsFingerprint(targetList);
        final bool changed = !silent || _isLoading || nextFingerprint != _lastRenderedFingerprint;

        if (changed) {
          _lastRenderedFingerprint = nextFingerprint;
          if (silent && _isUserScrolling) {
            // Adia o rebuild para o fim da rolagem para evitar engasgo durante o fling
            _pendingSilentConversations = targetList;
          } else {
            _pendingSilentConversations = null;
            setState(() {
              _conversations = targetList;
              _isLoading = false;
            });
          }
          // Salva cache offline apenas quando realmente houve alteração
          ConversationsCacheService.saveConversations(mappedOpenList);
        } else if (_isLoading) {
          setState(() => _isLoading = false);
        }
        _maybeTriggerSwipeHint(targetList);

        // Carrega menções no máximo a cada 60s em polling silencioso (evita rajadas na rede/UI)
        final now = DateTime.now();
        if (!silent || _lastMentionsFetchAt == null || now.difference(_lastMentionsFetchAt!).inSeconds >= 60) {
          _lastMentionsFetchAt = now;
          _loadUserMentions();
        }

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

  Map<int, Conversation> _buildKnownConversationsMap() {
    final map = <int, Conversation>{};
    for (final c in _openConversationsCache) {
      map[c.id] = c;
    }
    for (final c in _resolvedConversationsCache) {
      map[c.id] = c;
    }
    for (final c in _conversations) {
      map[c.id] = c;
    }
    return map;
  }

  // Realiza busca no servidor Chatwoot via API (mensagens V2, conversas V1/V2 e contatos)
  Future<void> _performApiSearch(String query, int reqSeq) async {
    if (_accountId == null) {
      if (mounted && reqSeq == _searchRequestSeq) {
        setState(() => _isSearchingApi = false);
      }
      return;
    }
    try {
      final q = query.trim();
      final knownMap = _buildKnownConversationsMap();

      // Busca conversas/mensagens (V2 + V1) e contatos em paralelo
      final results = await Future.wait<dynamic>([
        ChatwootService.searchConversationsApi(
          accountId: _accountId!,
          query: q,
          page: 1,
          knownConversations: knownMap,
        ),
        ChatwootService.searchContactsApi(
          accountId: _accountId!,
          query: q,
          page: 1,
        ),
      ]);

      if (!mounted || reqSeq != _searchRequestSeq) return;

      final convs = results[0] as List<Conversation>;
      final contacts = results[1] as List<Map<String, dynamic>>;

      final Map<int, Conversation> newMap = {};
      for (final c in convs) {
        newMap[c.id] = c;
      }

      // Busca conversas dos contatos correspondentes em paralelo
      if (contacts.isNotEmpty) {
        final contactConvsLists = await Future.wait(
          contacts.take(15).map((contact) async {
            final cid = contact['id'] is int
                ? contact['id'] as int
                : int.tryParse(contact['id']?.toString() ?? '');
            if (cid == null) return <Conversation>[];
            try {
              return await ChatwootService.getContactConversations(
                accountId: _accountId!,
                contactId: cid,
              );
            } catch (_) {
              return <Conversation>[];
            }
          }),
        );

        if (!mounted || reqSeq != _searchRequestSeq) return;

        for (final list in contactConvsLists) {
          for (final c in list) {
            newMap.putIfAbsent(c.id, () => c);
          }
        }
      }

      if (mounted && reqSeq == _searchRequestSeq) {
        setState(() {
          _apiSearchResults = newMap.values.toList();
          _searchPage = 1;
          _hasMoreSearchResults = _apiSearchResults.isNotEmpty;
          _isSearchingApi = false;
        });
      }
    } catch (_) {
      if (mounted && reqSeq == _searchRequestSeq) {
        setState(() => _isSearchingApi = false);
      }
    }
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
        knownConversations: _buildKnownConversationsMap(),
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
            int added = 0;
            for (final c in moreConvs) {
              if (!existingMap.containsKey(c.id)) added++;
              existingMap[c.id] = existingMap.containsKey(c.id)
                  ? existingMap[c.id]!.copyWith(
                      searchMatchSnippet: existingMap[c.id]!.searchMatchSnippet ?? c.searchMatchSnippet,
                      searchMatchMessageId: existingMap[c.id]!.searchMatchMessageId ?? c.searchMatchMessageId,
                      isApiSearchMatch: existingMap[c.id]!.isApiSearchMatch || c.isApiSearchMatch,
                    )
                  : c;
            }
            _apiSearchResults = existingMap.values.toList();
            if (added == 0) _hasMoreSearchResults = false;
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
      _searchDebounceTimer?.cancel();
      _searchRequestSeq++;
      _apiSearchResults = [];
      _lastSearchQuery = '';
      _searchPage = 1;
      _isSearchingApi = false;
      _hasMoreSearchResults = true;
      _searchCategory = 'all';
      setState(() {});
      return;
    }

    // Dispara busca na API se o termo tiver 2+ caracteres
    if (query.length >= 2 && query != _lastSearchQuery) {
      _lastSearchQuery = query;
      _apiSearchResults = [];
      _searchPage = 1;
      _hasMoreSearchResults = true;
      _isSearchingApi = true;
      final reqSeq = ++_searchRequestSeq;
      _searchDebounceTimer?.cancel();
      _searchDebounceTimer = Timer(const Duration(milliseconds: 300), () {
        _performApiSearch(query, reqSeq);
      });
    } else if (query.length < 2) {
      _searchDebounceTimer?.cancel();
      _searchRequestSeq++;
      _apiSearchResults = [];
      _isSearchingApi = false;
    }

    setState(() {});
  }

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dateDay = DateTime(dateTime.year, dateTime.month, dateTime.day);
    final dayDiff = today.difference(dateDay).inDays;

    if (dayDiff == 0) {
      final difference = now.difference(dateTime);
      if (difference.inHours >= 1) {
        return 'há ${difference.inHours}h';
      } else if (difference.inMinutes >= 1) {
        return 'há ${difference.inMinutes}m';
      } else {
        return 'agora';
      }
    } else if (dayDiff == 1) {
      return 'Ontem';
    } else if (dateTime.year == now.year) {
      return DateFormat('dd/MM').format(dateTime);
    } else {
      return DateFormat('dd/MM/yy').format(dateTime);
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
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'C';
    final first = parts[0].characters.first;
    if (parts.length == 1) return first.toUpperCase();
    final second = parts[1].characters.first;
    return '$first$second'.toUpperCase();
  }

  static const List<List<Color>> _iosAvatarGradients = [
    [Color(0xFF38BDF8), Color(0xFF0A84FF)],
    [Color(0xFFA78BFA), Color(0xFF6D28D9)],
    [Color(0xFF34D399), Color(0xFF059669)],
    [Color(0xFFFB7185), Color(0xFFE11D48)],
    [Color(0xFFFBBF24), Color(0xFFD97706)],
    [Color(0xFF60A5FA), Color(0xFF2563EB)],
    [Color(0xFF2DD4BF), Color(0xFF0D9488)],
  ];

  LinearGradient _avatarGradientFor(String seed) {
    final hash = seed.codeUnits.fold<int>(0, (acc, c) => (acc * 31 + c) & 0x7FFFFFFF);
    final pair = _iosAvatarGradients[hash % _iosAvatarGradients.length];
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: pair,
    );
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
        int? matchingMsgId = item.searchMatchMessageId;

        // 1. Prioriza o trecho exato retornado pelo endpoint V2 /search/messages ou hidratação da API
        if (item.searchMatchSnippet != null && item.searchMatchSnippet!.trim().isNotEmpty) {
          matchingMsgContent = item.searchMatchSnippet!.trim();
        }

        // 2. Fallback local na última mensagem ou lista inline de mensagens
        if (matchingMsgContent == null && lastMsgMatch && item.lastMessageContent.isNotEmpty) {
          matchingMsgContent = item.lastMessageContent;
        }

        if (matchingMsgContent == null && item.messageContents != null) {
          for (final c in item.messageContents!.reversed) {
            final norm = _normalizeSearch(c);
            if (norm.contains(normalizedQuery)) {
              matchingMsgContent = c;
              break;
            }
          }
        }

        final bool isContactMatch = nameMatch || phoneMatch || emailMatch || idMatch || channelMatch;

        // 3. NUNCA descarta conversas retornadas pela busca q= do servidor Chatwoot!
        if (matchingMsgContent == null && !isContactMatch && item.isApiSearchMatch) {
          matchingMsgContent = 'Mensagem com "$rawQuery" encontrada nesta conversa';
        }

        // Classificação exata estilo Extensão Chatwoot
        if (isContactMatch) {
          contactsMatches.add(item.copyWith(
            searchMatchType: 'contact',
          ));
        }

        if (matchingMsgContent != null) {
          messagesMatches.add(item.copyWith(
            searchMatchType: 'message',
            searchMatchSnippet: matchingMsgContent,
            searchMatchMessageId: matchingMsgId,
          ));
        }
      }

      contactsMatches.sort((a, b) => b.lastActivityAt.compareTo(a.lastActivityAt));
      messagesMatches.sort((a, b) => b.lastActivityAt.compareTo(a.lastActivityAt));
    }

    final totalSearchMatches = contactsMatches.length + messagesMatches.length;

    final topPadding = MediaQuery.of(context).padding.top;
    final bool hasInboxFilterChip =
        _hasMultipleInboxes && _selectedInboxId != null && _inboxMap.containsKey(_selectedInboxId);
    final topHeaderHeight = topPadding +
        106.0 +
        (_isSearchVisible ? 48.0 : 0.0) +
        (hasInboxFilterChip ? 34.0 : 0.0);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // 1. Lista Fluida iOS 26 isolada em RepaintBoundary para 120 FPS constantes
          Positioned.fill(
            child: RepaintBoundary(
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification is ScrollStartNotification) {
                    _isUserScrolling = true;
                  } else if (notification is ScrollEndNotification) {
                    _isUserScrolling = false;
                    final pending = _pendingSilentConversations;
                    if (pending != null && mounted) {
                      _pendingSilentConversations = null;
                      setState(() {
                        _conversations = pending;
                        _isLoading = false;
                      });
                    }
                  }
                  return false;
                },
                child: RefreshIndicator(
              onRefresh: _loadConversations,
              color: const Color(0xFF6BA5D4),
              backgroundColor: const Color(0xFF141821),
              edgeOffset: topHeaderHeight,
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(color: Color(0xFF6BA5D4), strokeWidth: 2.5),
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
                                        style: TextStyle(color: AppColors.textMuted, fontSize: 13.5),
                                      ),
                                    )
                                  : ListView.builder(
                                      controller: _scrollController,
                                      padding: EdgeInsets.fromLTRB(0, topHeaderHeight + 4, 0, 114),
                                      itemCount: _conversations.length,
                                      itemBuilder: (context, index) {
                                        return _buildConversationCard(
                                          _conversations[index],
                                          searchQuery: '',
                                          showDivider: index < _conversations.length - 1,
                                        );
                                      },
                                    )
                          // Visualização de Busca Estilo Extensão
                          : totalSearchMatches == 0
                              ? Center(
                                  child: _isSearchingApi
                                      ? Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const SizedBox(
                                              width: 28,
                                              height: 28,
                                              child: CircularProgressIndicator(
                                                color: Color(0xFF6BA5D4),
                                                strokeWidth: 2.5,
                                              ),
                                            ),
                                            const SizedBox(height: 14),
                                            const Text(
                                              'Buscando conversas e mensagens...',
                                              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: Colors.white),
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              'Pesquisando "$rawQuery" em todo o histórico.',
                                              style: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                                            ),
                                          ],
                                        )
                                      : Column(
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
                                  controller: _scrollController,
                                  padding: EdgeInsets.fromLTRB(0, topHeaderHeight + 4, 0, 114),
                                  children: [
                                    // Banner de Pesquisa estilo Extensão
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 16),
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: Container(
                                          margin: const EdgeInsets.only(bottom: 10),
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: Colors.white.withOpacity(0.10),
                                            borderRadius: BorderRadius.circular(18),
                                            border: Border.all(color: Colors.white.withOpacity(0.16)),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(Icons.search_rounded, size: 14, color: Color(0xFF6BA5D4)),
                                              const SizedBox(width: 6),
                                              Text(
                                                '"$rawQuery"',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: Colors.white,
                                                ),
                                              ),
                                              if (_isSearchingApi) ...[
                                                const SizedBox(width: 8),
                                                const SizedBox(
                                                  width: 11,
                                                  height: 11,
                                                  child: CircularProgressIndicator(
                                                    color: Color(0xFF6BA5D4),
                                                    strokeWidth: 1.8,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),

                                    // Aba TODOS: Seções Categorizadas Contatos e Mensagens
                                    if (_searchCategory == 'all') ...[
                                      // Seção Contatos
                                      if (contactsMatches.isNotEmpty) ...[
                                        GestureDetector(
                                          onTap: () => setState(() => _isContactsCollapsed = !_isContactsCollapsed),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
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
                                          ...contactsMatches.asMap().entries.map(
                                                (e) => _buildConversationCard(
                                                  e.value,
                                                  searchQuery: rawQuery,
                                                  showDivider: e.key < contactsMatches.length - 1,
                                                ),
                                              ),
                                      ],

                                      // Seção Mensagens
                                      if (messagesMatches.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        GestureDetector(
                                          onTap: () => setState(() => _isMessagesCollapsed = !_isMessagesCollapsed),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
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
                                          ...messagesMatches.asMap().entries.map(
                                                (e) => _buildConversationCard(
                                                  e.value,
                                                  searchQuery: rawQuery,
                                                  showDivider: e.key < messagesMatches.length - 1,
                                                ),
                                              ),
                                      ],
                                    ] else if (_searchCategory == 'contacts') ...[
                                      ...contactsMatches.asMap().entries.map(
                                            (e) => _buildConversationCard(
                                              e.value,
                                              searchQuery: rawQuery,
                                              showDivider: e.key < contactsMatches.length - 1,
                                            ),
                                          ),
                                    ] else if (_searchCategory == 'messages') ...[
                                      ...messagesMatches.asMap().entries.map(
                                            (e) => _buildConversationCard(
                                              e.value,
                                              searchQuery: rawQuery,
                                              showDivider: e.key < messagesMatches.length - 1,
                                            ),
                                          ),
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
            ),
          ),

          // 2a. Fundo OLED superior: mantém o título sempre legível e encolhe junto com a pílula
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: PinnedHeaderTopFade(
              controller: _headerController,
              expandedHeight: topHeaderHeight + 22,
              collapsedHeight: topPadding + 68 + (_isSearchVisible ? 48.0 : 0.0) + (hasInboxFilterChip ? 34.0 : 0.0),
            ),
          ),

          // 2b. Barra superior FIXA (Título + Todas ▾ + "+") e SOMENTE a pílula de filtros encolhe até sumir
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LiquidGlassBatch(
              child: Padding(
                padding: EdgeInsets.only(top: topPadding + 6, bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Linha 1 (FIXA): Large Title "Conversas" + Pílulas Liquid Glass (Todas ▾ e +)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          ValueListenableBuilder<bool>(
                            valueListenable: _headerController.isScrolled,
                            builder: (_, isScrolled, __) => AnimatedDefaultTextStyle(
                              duration: ExpressiveSprings.fastSpatialDuration,
                              curve: ExpressiveSprings.fastSpatial,
                              style: TextStyle(
                                fontSize: isScrolled ? 21.0 : 28.0,
                                fontWeight: FontWeight.w800,
                                letterSpacing: isScrolled ? -0.3 : -0.7,
                                color: Colors.white,
                              ),
                              child: const Text('Conversas'),
                            ),
                          ),
                          const Spacer(),
                          ExpressiveButtonGroup(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_hasMultipleInboxes) ...[
                                  _buildInboxSelectorButton(groupIndex: 0),
                                  const SizedBox(width: 8),
                                ],
                                // Botão circular Liquid Glass "+" (Nova Mensagem)
                                ExpressiveGroupItem(
                                  index: 1,
                                  pushDistance: 6.0,
                                  pressedScaleX: 1.08,
                                  pressedScaleY: 0.92,
                                  onTap: _openNewConversationSheet,
                                  child: SizedBox(
                                    width: 36,
                                    height: 36,
                                    child: AppLiquidGlass.pill(
                                      cornerRadius: 18,
                                      blur: 0.0,
                                      color: const Color(0x78255784),
                                      interactiveTouch: true,
                                      withShadow: false,
                                      child: const Center(
                                        child: Icon(
                                          Icons.add_rounded,
                                          size: 21,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Linha 2 (Opcional): Campo de Busca Liquid Glass expandido ao tocar na bolha inferior
                    AnimatedSize(
                      duration: ExpressiveSprings.defaultSpatialDuration,
                      curve: ExpressiveSprings.safeSpatial,
                      alignment: Alignment.topCenter,
                      child: _isSearchVisible
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                              child: TextField(
                                controller: _searchController,
                                focusNode: _searchFocusNode,
                                onChanged: _onSearchChanged,
                                style: const TextStyle(fontSize: 13.5, color: Colors.white),
                                decoration: InputDecoration(
                                  isDense: true,
                                  filled: true,
                                  fillColor: Colors.white.withOpacity(0.11),
                                  hintText: 'Pesquisar nome, telefone ou mensagem...',
                                  hintStyle: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.55)),
                                  prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Color(0xFF6BA5D4)),
                                  suffixIcon: _searchController.text.isNotEmpty
                                      ? IconButton(
                                          icon: const Icon(Icons.clear_rounded, size: 17, color: Colors.white70),
                                          onPressed: () {
                                            _searchController.clear();
                                            _onSearchChanged('');
                                          },
                                        )
                                      : null,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(20),
                                    borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(20),
                                    borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(20),
                                    borderSide: const BorderSide(color: Color(0xFF3A75A4), width: 1.2),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),

                    // Linha 3: Pílula de filtros (encolhe suavemente até sumir ao rolar para cima)
                    CollapsibleFilterPill(
                      controller: _headerController,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                        child: SizedBox(
                          height: 38,
                          width: double.infinity,
                          child: _buildSegmentedFilterCapsule(
                            rawQuery: rawQuery,
                            totalSearchMatches: totalSearchMatches,
                            contactsCount: contactsMatches.length,
                            messagesCount: messagesMatches.length,
                          ),
                        ),
                      ),
                    ),

                    // Chip compacto de Caixa de Entrada ativa (quando filtrada)
                    if (hasInboxFilterChip)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: GestureDetector(
                          onTap: () {
                            HapticFeedback.lightImpact();
                            setState(() => _selectedInboxId = null);
                            _loadConversations();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withOpacity(0.18),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFF34D399).withOpacity(0.55), width: 0.9),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF34D399),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _inboxMap[_selectedInboxId]!,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF34D399),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                const Icon(Icons.close_rounded, size: 14, color: Color(0xFF34D399)),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentedFilterCapsule({
    required String rawQuery,
    required int totalSearchMatches,
    required int contactsCount,
    required int messagesCount,
  }) {
    final bool isSearchMode = rawQuery.isNotEmpty;

    if (isSearchMode) {
      final keys = const ['all', 'contacts', 'messages'];
      final selectedIdx = keys.indexOf(_searchCategory).clamp(0, keys.length - 1);
      return LiquidSegmentedControl(
        selectedIndex: selectedIdx,
        onChanged: (idx) => setState(() => _searchCategory = keys[idx]),
        items: [
          LiquidSegmentItem(label: 'Todos ($totalSearchMatches)'),
          LiquidSegmentItem(label: 'Contatos ($contactsCount)'),
          LiquidSegmentItem(label: 'Mensagens ($messagesCount)'),
        ],
      );
    }

    final List<String> keys = ['progress'];
    final List<LiquidSegmentItem> items = [const LiquidSegmentItem(label: 'Em Progresso')];

    if (_mineCount > 0) {
      keys.add('mine');
      items.add(LiquidSegmentItem(label: 'Minhas ($_mineCount)'));
    }
    if (_userMentions.isNotEmpty) {
      keys.add('mentions');
      items.add(LiquidSegmentItem(label: 'Menções (${_userMentions.length})'));
    }
    keys.add('resolved');
    items.add(const LiquidSegmentItem(label: 'Concluídas'));

    final selectedIdx = keys.indexOf(_activeFilter);
    return LiquidSegmentedControl(
      selectedIndex: selectedIdx >= 0 ? selectedIdx : 0,
      onChanged: (idx) {
        final nextKey = keys[idx];
        if (_activeFilter != nextKey) {
          setState(() => _activeFilter = nextKey);
          _loadConversations();
        }
      },
      items: items,
    );
  }

  Widget _buildInboxSelectorButton({int groupIndex = 0}) {
    final isFiltered = _selectedInboxId != null;
    final selectedName = isFiltered ? _inboxMap[_selectedInboxId] : null;

    return ExpressiveGroupItem(
      index: groupIndex,
      pushDistance: 6.0,
      pressedScaleX: 1.05,
      pressedScaleY: 0.94,
      onTap: _showInboxSelectionSheet,
      child: SizedBox(
        height: 36,
        child: AppLiquidGlass.pill(
          cornerRadius: 18,
          blur: 0.0,
          color: isFiltered ? const Color(0x4210B981) : const Color(0x36181D27),
          interactiveTouch: true,
          withShadow: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(
                  Icons.all_inbox_rounded,
                  size: 16,
                  color: isFiltered ? const Color(0xFF34D399) : Colors.white.withOpacity(0.92),
                ),
                const SizedBox(width: 5),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 88),
                  child: Text(
                    selectedName ?? 'Todas',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: Colors.white.withOpacity(0.75),
                ),
              ],
            ),
          ),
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

  Widget _buildConversationCard(
    Conversation conv, {
    required String searchQuery,
    bool showDivider = true,
  }) {
    final contact = conv.contact;
    final timeStr = conv.lastActivityAt != null ? _formatTime(conv.lastActivityAt) : '';
    final displayName = contact.name.trim().isNotEmpty
        ? contact.name.trim()
        : (contact.phoneNumber?.trim().isNotEmpty == true ? contact.phoneNumber!.trim() : 'Contato');
    final initials = _getInitials(displayName);
    final inbox = conv.inboxName ?? (_inboxMap[conv.inboxId] ?? '');
    final assignee = conv.assigneeName;
    final bool isUnread = conv.unreadCount > 0;

    // Mostra o telefone compacto apenas quando a busca bateu no telefone (e não no nome)
    final bool showPhoneForSearch = searchQuery.isNotEmpty &&
        contact.phoneNumber != null &&
        contact.phoneNumber!.isNotEmpty &&
        displayName != contact.phoneNumber!.trim();

    // Subtítulo: Se veio de correspondência de mensagem, mostra 💬 "trecho"
    final bool isSnippet = conv.searchMatchSnippet != null && conv.searchMatchSnippet!.isNotEmpty;
    final String messageDisplay = isSnippet
        ? (conv.searchMatchSnippet!.startsWith('Mensagem com "')
            ? '💬 ${conv.searchMatchSnippet!}'
            : '💬 "${conv.searchMatchSnippet!}"')
        : _cleanMessagePreview(conv.lastMessageContent);

    final rowContent = Material(
      color: Colors.transparent,
      child: InkWell(
        splashColor: Colors.white.withOpacity(0.06),
        highlightColor: Colors.white.withOpacity(0.05),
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
              builder: (_) => ChatDetailScreen(
                conversation: conv,
                targetMessageId: conv.searchMatchMessageId,
              ),
            ),
          );
          _loadConversations();
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 11, 16, 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Ponto azul iOS de não lida à esquerda do avatar
                  SizedBox(
                    width: 14,
                    child: Center(
                      child: AnimatedOpacity(
                        duration: ExpressiveSprings.defaultEffectsDuration,
                        opacity: isUnread ? 1.0 : 0.0,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF3A75A4),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF3A75A4).withOpacity(0.75),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),

                  // Avatar 52px estilo iOS com gradiente harmônico e iniciais seguras em Unicode
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: _avatarGradientFor(displayName),
                      border: Border.all(
                        color: Colors.white.withOpacity(0.14),
                        width: 0.8,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: (contact.thumbnail != null && contact.thumbnail!.isNotEmpty)
                        ? CachedNetworkImage(
                            imageUrl: contact.thumbnail!,
                            fit: BoxFit.cover,
                            memCacheWidth: 160,
                            memCacheHeight: 160,
                            fadeInDuration: Duration.zero,
                            fadeOutDuration: Duration.zero,
                            placeholder: (_, __) => Center(
                              child: Text(
                                initials,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: Colors.white),
                              ),
                            ),
                            errorWidget: (_, __, ___) => Center(
                              child: Text(
                                initials,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: Colors.white),
                              ),
                            ),
                          )
                        : Center(
                            child: Text(
                              initials,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: Colors.white),
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),

                  // Conteúdo Principal (Hierarquia iOS 26 limpa)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Linha 1: Nome limpo + Data curta inteligente
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Expanded(
                              child: RichText(
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                text: TextSpan(
                                  children: [
                                    _buildHighlightedText(
                                      text: displayName,
                                      query: searchQuery,
                                      baseStyle: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: isUnread ? FontWeight.w700 : FontWeight.w600,
                                        letterSpacing: -0.2,
                                        color: Colors.white,
                                      ),
                                      highlightStyle: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                        backgroundColor: const Color(0xFF3A75A4).withOpacity(0.55),
                                      ),
                                    ),
                                    if (showPhoneForSearch)
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: ' · ',
                                            style: TextStyle(color: Colors.white.withOpacity(0.38), fontSize: 12),
                                          ),
                                          _buildHighlightedText(
                                            text: contact.phoneNumber!,
                                            query: searchQuery,
                                            baseStyle: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w400,
                                              color: Colors.white.withOpacity(0.45),
                                            ),
                                            highlightStyle: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                              backgroundColor: const Color(0xFF3A75A4).withOpacity(0.55),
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
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isUnread ? FontWeight.w600 : FontWeight.w400,
                                color: isUnread ? const Color(0xFF6BA5D4) : Colors.white.withOpacity(0.45),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),

                        // Linha 2: Preview da mensagem (até 2 linhas) + Badge azul iOS
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: RichText(
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                text: TextSpan(
                                  children: [
                                    if (conv.hasUnreadMentions)
                                      const TextSpan(
                                        text: '🔒 ',
                                        style: TextStyle(fontSize: 13, color: Color(0xFFF59E0B)),
                                      ),
                                    if (searchQuery.isEmpty)
                                      ..._buildFormattedPreviewSpans(
                                        messageDisplay,
                                        TextStyle(
                                          fontSize: 13.5,
                                          height: 1.32,
                                          color: isSnippet
                                              ? Colors.white.withOpacity(0.85)
                                              : isUnread
                                                  ? Colors.white.withOpacity(0.90)
                                                  : Colors.white.withOpacity(0.54),
                                          fontWeight: isUnread ? FontWeight.w500 : FontWeight.w400,
                                        ),
                                      )
                                    else
                                      _buildHighlightedText(
                                        text: messageDisplay,
                                        query: searchQuery,
                                        baseStyle: TextStyle(
                                          fontSize: 13.5,
                                          height: 1.32,
                                          color: isSnippet
                                              ? Colors.white.withOpacity(0.85)
                                              : isUnread
                                                  ? Colors.white.withOpacity(0.90)
                                                  : Colors.white.withOpacity(0.54),
                                          fontWeight: isUnread ? FontWeight.w500 : FontWeight.w400,
                                        ),
                                        highlightStyle: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                          backgroundColor: const Color(0xFF3A75A4).withOpacity(0.55),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            if (isUnread) ...[
                              const SizedBox(width: 8),
                              Container(
                                constraints: const BoxConstraints(minWidth: 21, minHeight: 21),
                                padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [Color(0xFF255784), Color(0xFF3A75A4)],
                                  ),
                                  borderRadius: BorderRadius.circular(11),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFF255784).withOpacity(0.45),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Text(
                                  '${conv.unreadCount}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 5),

                        // Linha 3: Metadados minimalistas com micro-pontos (lookup O(1) sem ValueListenableBuilder por linha)
                        Builder(
                          builder: (_) {
                            final reminderCount = _reminderCountByContact[contact.id] ?? 0;
                            final hasReminder = reminderCount > 0;
                            final hasAssignee = assignee != null && assignee.trim().isNotEmpty;
                            final isResolved = conv.status == 'resolved';

                            if (inbox.isEmpty && !hasAssignee && !hasReminder && !isResolved) {
                              return const SizedBox.shrink();
                            }

                            final List<Widget> metaItems = [];

                            void addDotSeparator() {
                              if (metaItems.isNotEmpty) {
                                metaItems.add(
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 5),
                                    child: Text(
                                      '·',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white.withOpacity(0.28),
                                      ),
                                    ),
                                  ),
                                );
                              }
                            }

                            if (inbox.isNotEmpty) {
                              metaItems.add(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFF34D399),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      inbox.toUpperCase(),
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white.withOpacity(0.48),
                                        letterSpacing: 0.35,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            if (hasAssignee) {
                              addDotSeparator();
                              metaItems.add(
                                Text(
                                  assignee.trim().split(RegExp(r'\s+')).first,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFFC4B5FD),
                                  ),
                                ),
                              );
                            }

                            if (hasReminder) {
                              addDotSeparator();
                              metaItems.add(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.bookmark_rounded,
                                      size: 11.5,
                                      color: Color(0xFFFBBF24),
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      reminderCount > 1
                                          ? 'Lembretes ($reminderCount)'
                                          : 'Lembrete',
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFFFBBF24),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            if (isResolved) {
                              addDotSeparator();
                              metaItems.add(
                                Text(
                                  'Concluída',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white.withOpacity(0.40),
                                  ),
                                ),
                              );
                            }

                            return Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              runSpacing: 2,
                              children: metaItems,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Divisor fino estilo iOS alinhado ao texto (inicia após o avatar)
            if (showDivider)
              Container(
                margin: const EdgeInsets.only(left: 86, right: 16),
                height: 0.55,
                color: Colors.white.withOpacity(0.09),
              ),
          ],
        ),
      ),
    );

    final bool showAccept = _userId == null || conv.assigneeId != _userId;

    return _SwipeableConversationTile(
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
      cardBuilder: (swipeProgress, child) => _buildFluidRowSurface(
        swipeProgress: swipeProgress,
        child: child,
      ),
      child: rowContent,
    );
  }

  /// Superfície fluida sem borda para a lista iOS 26 (transparente sobre o preto OLED em repouso;
  /// vidro translúcido suave somente durante o gesto de deslizar para a esquerda).
  Widget _buildFluidRowSurface({
    required Widget child,
    double swipeProgress = 0.0,
  }) {
    final t = swipeProgress.clamp(0.0, 1.0);
    if (t <= 0.01) {
      return child;
    }

    final radius = lerpDouble(0.0, 16.0, t)!;
    final rightOpacity = lerpDouble(1.0, 0.52, t)!;
    return ClipRRect(
      borderRadius: BorderRadius.horizontal(right: Radius.circular(radius)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12.0 * t, sigmaY: 12.0 * t),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                const Color(0xFF0A0D14).withOpacity(0.92),
                const Color(0xFF0A0D14).withOpacity(rightOpacity),
              ],
            ),
          ),
          child: child,
        ),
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
    // Ao deslizar, o lado direito mais escuro do card fica transparente com blur, revelando os botões por baixo.
    // Em repouso (t == 0), usa LiquidGlassLite (zero shader / zero backdrop read) para manter 60/120 FPS no scroll.
    final leftOpacity = lerpDouble(isHighlighted ? 0.90 : 0.84, isHighlighted ? 0.72 : 0.66, t)!;
    final rightOpacity = lerpDouble(isHighlighted ? 0.95 : 0.92, isHighlighted ? 0.42 : 0.36, t)!;

    final inner = Container(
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
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isHighlighted ? 0.34 : 0.28),
            blurRadius: isHighlighted ? 18 : 14,
            offset: Offset(0, isHighlighted ? 6 : 4),
          ),
        ],
      ),
      child: child,
    );

    if (t > 0.01) {
      final blurSigma = lerpDouble(10.0, 16.0, t)!;
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: AppLiquidGlass.cardLite(
            cornerRadius: 16,
            color: Colors.transparent,
            borderTint: borderColor ?? Colors.white.withOpacity(lerpDouble(0.30, 0.55, t)!),
            child: inner,
          ),
        ),
      );
    }

    return AppLiquidGlass.cardLite(
      cornerRadius: 16,
      color: Colors.transparent,
      borderTint: borderColor ?? (isHighlighted ? const Color(0xCCFFFFFF) : const Color(0x70FFFFFF)),
      child: inner,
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
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 6, 10, 6),
                        child: SizedBox(
                          width: _maxExtent - 16,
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
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: Colors.white.withOpacity(0.24), width: 0.9),
                                    ),
                                    child: const Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(Icons.task_alt_rounded, color: Colors.white, size: 21),
                                        SizedBox(height: 3),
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
                                // Botão Aceitar (Azul iOS — abre e atribui ao usuário logado; oculto se já atribuída a mim)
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
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(color: Colors.white.withOpacity(0.24), width: 0.9),
                                      ),
                                      child: const Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.how_to_reg_rounded, color: Colors.white, size: 21),
                                          SizedBox(height: 3),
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

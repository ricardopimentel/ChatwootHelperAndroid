import 'dart:async';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_colors.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/audio_feedback_service.dart';
import '../../core/storage/conversations_cache_service.dart';
import '../../core/storage/storage_service.dart';
import '../../models/conversation.dart';
import '../../models/reminder.dart';
import '../../services/chatwoot_service.dart';
import '../../services/reminder_service.dart';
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
              color: const Color(0xFF38BDF8),
              backgroundColor: const Color(0xFF1E293B),
              edgeOffset: topHeaderHeight,
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(color: Color(0xFF38BDF8), strokeWidth: 2.5),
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
                                      padding: EdgeInsets.fromLTRB(10, topHeaderHeight + 10, 10, 95),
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
                                  padding: EdgeInsets.fromLTRB(10, topHeaderHeight + 10, 10, 95),
                                  children: [
                                    // Banner de Pesquisa estilo Extensão
                                    Container(
                                      margin: const EdgeInsets.only(bottom: 12),
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1E293B).withOpacity(0.7),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.search, size: 14, color: Color(0xFF38BDF8)),
                                          const SizedBox(width: 6),
                                          Text(
                                            '"$rawQuery"',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFF38BDF8),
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
                                                  if (_isLoadingMoreSearch)
                                                    const SizedBox(
                                                      width: 14,
                                                      height: 14,
                                                      child: CircularProgressIndicator(color: Color(0xFF38BDF8), strokeWidth: 2),
                                                    )
                                                  else
                                                    const Icon(Icons.history_rounded, size: 16, color: Color(0xFF38BDF8)),
                                                  const SizedBox(width: 6),
                                                  Text(
                                                    _isLoadingMoreSearch ? 'Carregando mais antigas...' : 'Carregar mensagens mais antigas',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w600,
                                                      color: Color(0xFF38BDF8),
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
                      // Título "Conversas" + Ícone de Lupa + Seletor de Caixa de Entrada
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        child: Row(
                          children: [
                            const Text(
                              'Conversas',
                              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
                            ),
                            const Spacer(),
                            // Ícone de Lupa à esquerda do seletor de caixas de entrada
                            GestureDetector(
                              onTap: _toggleSearchVisibility,
                              behavior: HitTestBehavior.opaque,
                              child: Container(
                                width: 36,
                                height: 36,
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
                                  border: Border.all(
                                    color: _isSearchVisible
                                        ? const Color(0xFF38BDF8)
                                        : Colors.white.withOpacity(0.24),
                                    width: 1.0,
                                  ),
                                  boxShadow: [
                                    BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 8, offset: const Offset(0, 2)),
                                  ],
                                ),
                                child: Icon(
                                  _isSearchVisible ? Icons.search_off_rounded : Icons.search_rounded,
                                  size: 19,
                                  color: _isSearchVisible ? const Color(0xFF38BDF8) : Colors.white,
                                ),
                              ),
                            ),
                            if (_hasMultipleInboxes) ...[
                              const SizedBox(width: 8),
                              _buildInboxSelectorButton(),
                            ],
                          ],
                        ),
                      ),
                      // Barra de Pesquisa Animada (Aparece e some com animação suave)
                      AnimatedSize(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeInOutCubic,
                        child: _isSearchVisible
                            ? AnimatedOpacity(
                                duration: const Duration(milliseconds: 200),
                                opacity: _isSearchVisible ? 1.0 : 0.0,
                                curve: Curves.easeIn,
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
                                        borderSide: const BorderSide(color: Color(0xFF38BDF8), width: 1.2),
                                      ),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      // Chips de Filtro / Categorias de Busca estilo Extensão
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                        child: Row(
                          children: [
                            if (_hasMultipleInboxes && _selectedInboxId != null && _inboxMap.containsKey(_selectedInboxId)) ...[
                              GestureDetector(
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
                              _buildSearchCategoryChip('Todos ($totalSearchMatches)', 'all'),
                              const SizedBox(width: 8),
                              _buildSearchCategoryChip('Contatos (${contactsMatches.length})', 'contacts'),
                              const SizedBox(width: 8),
                              _buildSearchCategoryChip('Mensagens (${messagesMatches.length})', 'messages'),
                            ] else ...[
                              _buildFilterChip('Em Progresso', 'progress'),
                              if (_mineCount > 0) ...[
                                const SizedBox(width: 8),
                                _buildFilterChip('Minhas ($_mineCount)', 'mine'),
                              ],
                              if (_userMentions.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                _buildFilterChip(
                                  'Menções (@) (${_userMentions.length})',
                                  'mentions',
                                  isMention: true,
                                ),
                              ],
                              const SizedBox(width: 8),
                              _buildFilterChip('Concluídas', 'resolved'),
                            ],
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

  Widget _buildSearchCategoryChip(String label, String key) {
    final isSelected = _searchCategory == key;
    return GestureDetector(
      onTap: () => setState(() => _searchCategory = key),
      child: Container(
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

  Widget _buildFilterChip(String label, String key, {bool isMention = false}) {
    final isSelected = _activeFilter == key;

    return GestureDetector(
      onTap: () {
        if (_activeFilter != key) {
          setState(() => _activeFilter = key);
          _loadConversations();
        }
      },
      child: Container(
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
  Widget _buildInboxSelectorButton() {
    final isFiltered = _selectedInboxId != null;
    final selectedName = isFiltered ? _inboxMap[_selectedInboxId] : null;

    return GestureDetector(
      onTap: _showInboxSelectionSheet,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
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
              size: 19,
              color: Colors.white,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: Text(
                selectedName ?? 'Todas as Caixas',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 17,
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

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.35),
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
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.10),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.all_inbox_rounded, color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Caixas de Entrada',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Selecione uma caixa para filtrar conversas',
                                style: TextStyle(fontSize: 12, color: Colors.white70),
                              ),
                            ],
                          ),
                        ),
                        if (_selectedInboxId != null)
                          TextButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              setState(() => _selectedInboxId = null);
                              _loadConversations();
                            },
                            child: const Text('Limpar', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Divider(color: Colors.white.withOpacity(0.10), height: 1),
                    const SizedBox(height: 8),

                    // Opção: Todas as Caixas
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

                    // Lista de caixas individuais
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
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
      padding: EdgeInsets.fromLTRB(10, topHeaderHeight + 10, 10, 95),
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

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF131D31).withOpacity(0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white.withOpacity(0.08),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.12),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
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
                      backgroundColor: const Color(0xFF2563EB),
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
                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              ),
                              if (conv.inboxName != null) ...[
                                const Text(' • ', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F2744),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.4)),
                                  ),
                                  child: Text(
                                    conv.inboxName!,
                                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: Color(0xFF38BDF8)),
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
                    borderRadius: BorderRadius.circular(10),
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
                  children: const [
                    Icon(Icons.arrow_forward_rounded, size: 12, color: Color(0xFF38BDF8)),
                    SizedBox(width: 4),
                    Text(
                      'Abrir e focar na mensagem',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF38BDF8)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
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

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: conv.unreadCount > 0
            ? const Color(0xFF1E293B).withOpacity(0.60)
            : const Color(0xFF131D31).withOpacity(0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: conv.unreadCount > 0
              ? const Color(0xFF38BDF8).withOpacity(0.45)
              : Colors.white.withOpacity(0.08),
          width: conv.unreadCount > 0 ? 1.2 : 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.12),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () async {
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
              MaterialPageRoute(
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
                CircleAvatar(
                  radius: 20,
                  backgroundColor: const Color(0xFF2563EB),
                  backgroundImage: (contact.thumbnail != null && contact.thumbnail!.isNotEmpty)
                      ? CachedNetworkImageProvider(contact.thumbnail!)
                      : null,
                  child: (contact.thumbnail == null || contact.thumbnail!.isEmpty)
                      ? Text(
                          initials,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Colors.white),
                        )
                      : null,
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
                                    highlightStyle: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF38BDF8),
                                      backgroundColor: Color(0x332563EB),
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
                                          highlightStyle: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF38BDF8),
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
                                  _buildHighlightedText(
                                    text: messageDisplay,
                                    query: searchQuery,
                                    baseStyle: TextStyle(
                                      fontSize: 12,
                                      color: isSnippet
                                          ? const Color(0xFFE2E8F0)
                                          : conv.unreadCount > 0
                                              ? Colors.white
                                              : const Color(0xFF94A3B8),
                                      fontWeight: isSnippet
                                          ? FontWeight.w500
                                          : conv.unreadCount > 0
                                              ? FontWeight.w500
                                              : FontWeight.w400,
                                    ),
                                    highlightStyle: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF38BDF8),
                                      backgroundColor: Color(0x332563EB),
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
                                color: const Color(0xFF2563EB),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${conv.unreadCount}',
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.white),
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
                                    color: const Color(0xFF38BDF8).withOpacity(0.15),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: const Color(0xFF38BDF8).withOpacity(0.55),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.bookmark_rounded,
                                        size: 11,
                                        color: Color(0xFF38BDF8),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        contactReminders.length > 1
                                            ? 'LEMBRETE (${contactReminders.length})'
                                            : 'LEMBRETE',
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF38BDF8),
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
                                    color: const Color(0xFF64748B).withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: const Color(0xFF64748B).withOpacity(0.5)),
                                  ),
                                  child: const Text(
                                    'CONCLUÍDA',
                                    style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.bold, color: Color(0xFF94A3B8)),
                                  ),
                                ),

                              // Rótulo da Caixa de Entrada
                              if (inbox.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981).withOpacity(0.12),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: const Color(0xFF10B981).withOpacity(0.5)),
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
                                    color: const Color(0xFF8B5CF6).withOpacity(0.15),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: const Color(0xFF8B5CF6).withOpacity(0.5)),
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
      ),
    );
  }
}

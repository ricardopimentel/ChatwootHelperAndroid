import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/services/share_intent_service.dart';
import '../../core/storage/conversations_cache_service.dart';
import '../../core/storage/storage_service.dart';
import '../../models/contact.dart';
import '../../models/conversation.dart';
import '../../services/chatwoot_service.dart';
import '../chats/chat_detail_screen.dart';

class ShareTargetScreen extends StatefulWidget {
  final List<SharedMediaItem> sharedItems;

  const ShareTargetScreen({super.key, required this.sharedItems});

  @override
  State<ShareTargetScreen> createState() => _ShareTargetScreenState();
}

class _ShareTargetScreenState extends State<ShareTargetScreen> {
  final _searchController = TextEditingController();
  List<Conversation> _allConversations = [];
  List<Conversation> _filteredConversations = [];
  List<Map<String, dynamic>> _inboxes = [];
  Map<int, String> _inboxNameMap = {};
  int? _selectedInboxId; // null = Todas as Caixas
  bool _isLoading = true;
  int? _accountId;
  bool _hasPromptedInbox = false;

  @override
  void initState() {
    super.initState();
    _loadData();
    _searchController.addListener(_applyFilter);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    // 1. Carrega do cache local
    final cached = await ConversationsCacheService.getCachedConversations();
    if (cached.isNotEmpty && mounted) {
      setState(() {
        _allConversations = cached;
        _applyFilter();
        _isLoading = false;
      });
    }

    _accountId = await StorageService.getAccountId();
    if (_accountId != null) {
      // Carrega Caixas de Entrada
      try {
        final ibs = await ChatwootService.getInboxes(_accountId!);
        final Map<int, String> map = {};
        for (final ib in ibs) {
          final id = ib['id'] is int ? ib['id'] as int : int.tryParse(ib['id']?.toString() ?? '');
          final name = ib['name']?.toString() ?? 'Caixa';
          if (id != null) map[id] = name;
        }

        if (mounted) {
          setState(() {
            _inboxes = ibs;
            _inboxNameMap = map;
          });

          // Se tiver mais de uma caixa de entrada e ainda não perguntou, exibe o seletor inicial
          if (_inboxes.length > 1 && !_hasPromptedInbox) {
            _hasPromptedInbox = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _showInboxPickerModal();
            });
          }
        }
      } catch (_) {}

      // Carrega conversas online
      try {
        final online = await ChatwootService.getConversations(
          accountId: _accountId!,
          status: 'open',
          assigneeType: 'all',
        );
        if (mounted && online.isNotEmpty) {
          setState(() {
            _allConversations = online;
            _applyFilter();
            _isLoading = false;
          });
          ConversationsCacheService.saveConversations(online);
        }
      } catch (_) {}
    }

    if (mounted) setState(() => _isLoading = false);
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

  void _showInboxPickerModal() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.35),
      isScrollControlled: true,
      builder: (ctx) {
        return ClipRRect(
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
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.25),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          const Icon(Icons.inbox_rounded, color: Colors.white, size: 20),
                          const SizedBox(width: 8),
                          const Text(
                            'Escolha a Caixa de Entrada',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                          ),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Filtre os contatos pela caixa de entrada correspondente:',
                        style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.65)),
                      ),
                      const SizedBox(height: 12),
                      Divider(color: Colors.white.withOpacity(0.12), height: 1),

                      // Opção: Todas as Caixas
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: _selectedInboxId == null ? Colors.white.withOpacity(0.22) : Colors.white.withOpacity(0.08),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _selectedInboxId == null ? Colors.white.withOpacity(0.40) : Colors.white.withOpacity(0.15),
                              width: 1.0,
                            ),
                          ),
                          child: const Icon(Icons.all_inbox_rounded, color: Colors.white, size: 20),
                        ),
                        title: const Text('Todas as Caixas', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14)),
                        subtitle: Text('${_allConversations.length} conversas disponíveis', style: TextStyle(color: Colors.white.withOpacity(0.60), fontSize: 11)),
                        trailing: _selectedInboxId == null ? const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20) : null,
                        onTap: () {
                          setState(() {
                            _selectedInboxId = null;
                            _applyFilter();
                          });
                          Navigator.pop(ctx);
                        },
                      ),
                      Divider(color: Colors.white.withOpacity(0.10), height: 1),

                      // Lista de Caixas de Entrada
                      for (final ib in _inboxes) ...[
                        Builder(builder: (_) {
                          final id = ib['id'] is int ? ib['id'] as int : int.tryParse(ib['id']?.toString() ?? '');
                          final name = ib['name']?.toString() ?? 'Caixa';
                          final channelType = ib['channel_type']?.toString().split('::').last ?? 'Canal';
                          final isSel = _selectedInboxId == id;
                          final count = _allConversations.where((c) => c.inboxId == id).length;
                          final color = _getInboxColor(name);

                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: isSel ? color.withOpacity(0.30) : Colors.white.withOpacity(0.08),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isSel ? color.withOpacity(0.70) : Colors.white.withOpacity(0.15),
                                  width: 1.0,
                                ),
                              ),
                              child: Icon(
                                channelType.toLowerCase().contains('whatsapp') ? Icons.chat_rounded : Icons.inbox_rounded,
                                color: Colors.white,
                                size: 19,
                              ),
                            ),
                            title: Text(name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14)),
                            subtitle: Text('$channelType • $count conversas', style: TextStyle(color: Colors.white.withOpacity(0.60), fontSize: 11)),
                            trailing: isSel ? Icon(Icons.check_circle_rounded, color: color, size: 20) : null,
                            onTap: () {
                              setState(() {
                                _selectedInboxId = id;
                                _applyFilter();
                              });
                              Navigator.pop(ctx);
                            },
                          );
                        }),
                        Divider(color: Colors.white.withOpacity(0.10), height: 1),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _applyFilter() {
    final query = _searchController.text.trim().toLowerCase();
    setState(() {
      _filteredConversations = _allConversations.where((c) {
        // 1. Filtro de Caixa de Entrada
        if (_selectedInboxId != null && c.inboxId != _selectedInboxId) {
          return false;
        }

        // 2. Filtro de Busca por Texto
        if (query.isNotEmpty) {
          final name = c.contact.name.toLowerCase();
          final phone = (c.contact.phoneNumber ?? '').toLowerCase();
          final email = (c.contact.email ?? '').toLowerCase();
          final lastMsg = c.lastMessageContent.toLowerCase();
          final inboxName = (_inboxNameMap[c.inboxId] ?? c.inboxName ?? '').toLowerCase();
          final match = name.contains(query) || phone.contains(query) || email.contains(query) || lastMsg.contains(query) || inboxName.contains(query);
          if (!match) return false;
        }

        return true;
      }).toList();
    });
  }

  Widget _buildContactAvatar(Contact contact) {
    final initials = contact.name.trim().isNotEmpty
        ? contact.name.trim().split(' ').where((e) => e.isNotEmpty).take(2).map((e) => e.characters.first.toUpperCase()).join()
        : '?';

    Widget fallback = CircleAvatar(
      radius: 20,
      backgroundColor: const Color(0xFF2563EB),
      child: Text(
        initials,
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );

    if (contact.thumbnail != null && contact.thumbnail!.isNotEmpty) {
      return ClipOval(
        child: SizedBox(
          width: 40,
          height: 40,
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

  bool get _hasMultipleInboxes {
    final inboxIdsWithConvs = <int>{};
    for (final c in _allConversations) {
      if (c.inboxId != null) inboxIdsWithConvs.add(c.inboxId!);
    }
    return inboxIdsWithConvs.length > 1;
  }

  void _selectConversation(Conversation conv) {
    ShareIntentService.clearSharedMedia();

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => ChatDetailScreen(
          conversation: conv,
          initialSharedMedia: widget.sharedItems,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: AppBar(
              backgroundColor: const Color(0xFF0F172A).withOpacity(0.45),
              elevation: 0,
              title: const Text(
                'Enviar para...',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Container(color: Colors.white.withOpacity(0.15), height: 1),
              ),
              actions: [
                if (_hasMultipleInboxes)
                  IconButton(
                    icon: const Icon(Icons.filter_list_rounded, color: Colors.white),
                    tooltip: 'Filtrar Caixa de Entrada',
                    onPressed: _showInboxPickerModal,
                  ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () {
                    ShareIntentService.clearSharedMedia();
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          // Background gradiente suave translúcido estilo Frosted Glass
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0xFF0F172A).withOpacity(0.88),
                    const Color(0xFF0A0F1D).withOpacity(0.94),
                    const Color(0xFF050811).withOpacity(0.98),
                  ],
                  stops: const [0.0, 0.45, 1.0],
                ),
              ),
            ),
          ),
          Column(
            children: [
              // 1. Preview da mídia compartilhada em Vidro Líquido
              _buildSharedPreviewCard(),

              // 2. Chips Seletor de Caixas de Entrada (se houver mais de uma)
              if (_hasMultipleInboxes)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    children: [
                      _buildInboxChip(
                        label: 'Todas',
                        count: _allConversations.length,
                        isSelected: _selectedInboxId == null,
                        onTap: () {
                          setState(() {
                            _selectedInboxId = null;
                            _applyFilter();
                          });
                        },
                      ),
                      for (final ib in _inboxes) ...[
                        const SizedBox(width: 8),
                        Builder(builder: (_) {
                          final id = ib['id'] is int ? ib['id'] as int : int.tryParse(ib['id']?.toString() ?? '');
                          final name = ib['name']?.toString() ?? 'Caixa';
                          final count = _allConversations.where((c) => c.inboxId == id).length;
                          return _buildInboxChip(
                            label: name,
                            count: count,
                            isSelected: _selectedInboxId == id,
                            onTap: () {
                              setState(() {
                                _selectedInboxId = id;
                                _applyFilter();
                              });
                            },
                          );
                        }),
                      ],
                    ],
                  ),
                ),

              // 3. Campo de busca de contatos translúcido
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
                child: Container(
                  height: 42,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: Colors.white.withOpacity(0.18), width: 1.0),
                  ),
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: _selectedInboxId != null
                          ? 'Buscar em ${_inboxNameMap[_selectedInboxId] ?? 'esta caixa'}...'
                          : 'Buscar contato ou conversa...',
                      hintStyle: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 12.5),
                      prefixIcon: Icon(Icons.search_rounded, color: Colors.white.withOpacity(0.60), size: 18),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: Icon(Icons.clear_rounded, size: 16, color: Colors.white.withOpacity(0.70)),
                              onPressed: () {
                                _searchController.clear();
                                _applyFilter();
                              },
                            )
                          : null,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
              ),

              // 4. Lista de Conversas
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)))
                    : _filteredConversations.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.search_off_rounded, size: 44, color: Colors.white.withOpacity(0.40)),
                                const SizedBox(height: 8),
                                const Text(
                                  'Nenhuma conversa encontrada',
                                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 14, fontWeight: FontWeight.w600),
                                ),
                                if (_selectedInboxId != null) ...[
                                  const SizedBox(height: 6),
                                  TextButton(
                                    onPressed: () {
                                      setState(() {
                                        _selectedInboxId = null;
                                        _applyFilter();
                                      });
                                    },
                                    child: const Text('Mostrar todas as caixas de entrada', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12)),
                                  ),
                                ],
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: _filteredConversations.length,
                            separatorBuilder: (_, __) => Divider(height: 1, color: Colors.white.withOpacity(0.08)),
                            itemBuilder: (context, index) {
                              final conv = _filteredConversations[index];
                              final contact = conv.contact;
                              final inboxName = _inboxNameMap[conv.inboxId] ?? conv.inboxName;
                              final badgeColor = inboxName != null ? _getInboxColor(inboxName) : const Color(0xFF38BDF8);

                              return ListTile(
                                onTap: () => _selectConversation(conv),
                                leading: _buildContactAvatar(contact),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        contact.name.isNotEmpty ? contact.name : 'Cliente',
                                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13.5),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (inboxName != null && inboxName.isNotEmpty) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: badgeColor.withOpacity(0.20),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: badgeColor.withOpacity(0.50), width: 0.8),
                                        ),
                                        child: Text(
                                          inboxName.toUpperCase(),
                                          style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: badgeColor),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                subtitle: Text(
                                  contact.phoneNumber ?? conv.lastMessageContent,
                                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: const Icon(Icons.send_rounded, size: 16, color: Color(0xFF38BDF8)),
                              );
                            },
                          ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInboxChip({
    required String label,
    required int count,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final chipColor = label == 'Todas' ? Colors.white : _getInboxColor(label);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? chipColor.withOpacity(0.22) : Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? chipColor.withOpacity(0.55) : Colors.white.withOpacity(0.18),
            width: isSelected ? 1.2 : 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? Colors.white : Colors.white.withOpacity(0.75),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '($count)',
              style: TextStyle(
                fontSize: 10.5,
                color: isSelected ? chipColor : Colors.white.withOpacity(0.50),
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSharedPreviewCard() {
    if (widget.sharedItems.isEmpty) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withOpacity(0.18),
                  const Color(0xFF0F172A).withOpacity(0.48),
                ],
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
              boxShadow: [
                BoxShadow(color: Colors.black.withOpacity(0.20), blurRadius: 14, offset: const Offset(0, 4)),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white.withOpacity(0.20), width: 0.8),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: _buildThumbnail(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.sharedItems.length > 1
                            ? '${widget.sharedItems.length} itens selecionados'
                            : (widget.sharedItems.first.name ?? (widget.sharedItems.first.type == 'text' ? 'Texto compartilhado' : 'Arquivo')),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.sharedItems.first.text != null && widget.sharedItems.first.text!.isNotEmpty
                            ? widget.sharedItems.first.text!
                            : (widget.sharedItems.first.mimeType ?? 'Mídia pronta para envio'),
                        style: TextStyle(color: Colors.white.withOpacity(0.70), fontSize: 11),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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

  Widget _buildThumbnail() {
    final first = widget.sharedItems.first;
    if (first.isImage && first.path != null) {
      return Image.file(
        File(first.path!),
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => const Icon(Icons.image_rounded, color: Color(0xFF38BDF8), size: 22),
      );
    }
    if (first.isVideo) {
      return const Icon(Icons.videocam_rounded, color: Color(0xFF38BDF8), size: 24);
    }
    if (first.isAudio) {
      return const Icon(Icons.mic_rounded, color: Color(0xFF10B981), size: 24);
    }
    if (first.type == 'text') {
      return const Icon(Icons.text_fields_rounded, color: Color(0xFF38BDF8), size: 24);
    }
    return const Icon(Icons.insert_drive_file_rounded, color: Color(0xFF38BDF8), size: 24);
  }
}

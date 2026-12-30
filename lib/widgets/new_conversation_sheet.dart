import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/motion/expressive_motion.dart';
import '../core/storage/storage_service.dart';
import '../models/conversation.dart';
import '../services/chatwoot_service.dart';
import 'frosted_modal_shell.dart';
import 'glass_option_popover.dart';

class NewConversationSheet extends StatefulWidget {
  final int accountId;
  final Map<int, String> inboxesMap;
  final int? initialInboxId;
  final List<Conversation> recentConversations;

  const NewConversationSheet({
    super.key,
    required this.accountId,
    required this.inboxesMap,
    this.initialInboxId,
    this.recentConversations = const [],
  });

  static Future<Conversation?> show(
    BuildContext context, {
    required int accountId,
    required Map<int, String> inboxesMap,
    int? initialInboxId,
    List<Conversation> recentConversations = const [],
  }) {
    return showExpressiveModalBottomSheet<Conversation>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (_) => NewConversationSheet(
        accountId: accountId,
        inboxesMap: inboxesMap,
        initialInboxId: initialInboxId,
        recentConversations: recentConversations,
      ),
    );
  }

  @override
  State<NewConversationSheet> createState() => _NewConversationSheetState();
}

class _NewConversationSheetState extends State<NewConversationSheet> {
  final _searchController = TextEditingController();
  final _phoneController = TextEditingController();
  final _nameController = TextEditingController();
  final _inboxAnchorKey = GlobalKey();

  int _mode = 0; // 0 = Pesquisar contato, 1 = Digitar número
  int? _selectedInboxId;
  String _defaultCountryCode = '+55';

  Timer? _debounce;
  bool _isSearching = false;
  bool _isOpening = false;
  String? _errorMsg;
  List<Map<String, dynamic>> _searchResults = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialInboxId != null && widget.inboxesMap.containsKey(widget.initialInboxId)) {
      _selectedInboxId = widget.initialInboxId;
    } else if (widget.inboxesMap.isNotEmpty) {
      _selectedInboxId = widget.inboxesMap.keys.first;
    }
    _loadDefaults();
  }

  Future<void> _loadDefaults() async {
    _defaultCountryCode = await StorageService.getCountryCode();
    if (widget.inboxesMap.isEmpty) {
      final list = await ChatwootService.getInboxes(widget.accountId);
      if (mounted && list.isNotEmpty) {
        final firstId = list.first['id'] is int
            ? list.first['id'] as int
            : int.tryParse(list.first['id']?.toString() ?? '');
        if (firstId != null) {
          setState(() => _selectedInboxId ??= firstId);
        }
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _phoneController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String raw) {
    final q = raw.trim();
    _debounce?.cancel();
    setState(() => _errorMsg = null);

    if (q.length < 2) {
      setState(() {
        _searchResults = [];
        _isSearching = false;
      });
      return;
    }

    setState(() => _isSearching = true);
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final res = await ChatwootService.searchContactsApi(
        accountId: widget.accountId,
        query: q,
        page: 1,
      );
      if (!mounted) return;
      setState(() {
        _searchResults = res;
        _isSearching = false;
      });
    });
  }

  List<Map<String, dynamic>> _getRecentContactsFallback() {
    final seen = <int>{};
    final out = <Map<String, dynamic>>[];
    for (final c in widget.recentConversations) {
      if (seen.add(c.contact.id)) {
        out.add({
          'id': c.contact.id,
          'name': c.contact.name,
          'phone_number': c.contact.phoneNumber,
          'email': c.contact.email,
          'thumbnail': c.contact.thumbnail,
        });
      }
      if (out.length >= 15) break;
    }
    return out;
  }

  String _getInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'C';
    final first = parts[0].characters.first;
    if (parts.length == 1) return first.toUpperCase();
    return '$first${parts[1].characters.first}'.toUpperCase();
  }

  Future<void> _openConversation({
    int? contactId,
    String? name,
    String? phone,
  }) async {
    if (_isOpening) return;
    if (_selectedInboxId == null) {
      setState(() => _errorMsg = 'Selecione uma caixa de entrada para enviar.');
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _isOpening = true;
      _errorMsg = null;
    });

    final res = await ChatwootService.openOrCreateConversation(
      accountId: widget.accountId,
      inboxId: _selectedInboxId!,
      contactId: contactId,
      name: name,
      phone: phone,
      inboxName: widget.inboxesMap[_selectedInboxId!],
      defaultCountryCode: _defaultCountryCode,
    );

    if (!mounted) return;
    if (res['success'] == true && res['conversation'] is Conversation) {
      Navigator.pop(context, res['conversation'] as Conversation);
    } else {
      setState(() {
        _isOpening = false;
        _errorMsg = res['error']?.toString() ?? 'Não foi possível iniciar a conversa.';
      });
    }
  }

  Future<void> _handleStartByPhone() async {
    final rawPhone = _phoneController.text.trim();
    final digits = rawPhone.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 8) {
      setState(() => _errorMsg = 'Digite um número de telefone válido com DDD.');
      return;
    }
    await _openConversation(
      name: _nameController.text.trim(),
      phone: rawPhone,
    );
  }

  Future<void> _openInboxPopover() async {
    if (_isOpening || widget.inboxesMap.length <= 1) return;
    final picked = await showGlassOptionPopover<int>(
      context: context,
      anchorKey: _inboxAnchorKey,
      selectedValue: _selectedInboxId,
      options: widget.inboxesMap.entries
          .map((e) => GlassPopoverOption<int>(
                value: e.key,
                label: e.value,
                dotColor: const Color(0xFF34D399),
              ))
          .toList(),
    );
    if (picked != null && picked != _selectedInboxId && mounted) {
      setState(() => _selectedInboxId = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasMultipleInboxes = widget.inboxesMap.length > 1;
    final selectedInboxName = _selectedInboxId != null ? (widget.inboxesMap[_selectedInboxId] ?? 'Caixa') : 'Caixa';
    final query = _searchController.text.trim();
    final queryDigits = query.replaceAll(RegExp(r'\D'), '');
    final displayContacts = query.length >= 2 ? _searchResults : _getRecentContactsFallback();

    return FrostedModalShell(
      icon: Icons.chat_bubble_outline_rounded,
      title: 'Nova Mensagem',
      subtitle: 'Pesquise um contato ou digite um número',
      maxHeight: MediaQuery.of(context).size.height * 0.84,
      headerExtra: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExpressiveButtonGroup(
              child: Row(
                children: [
                  Expanded(
                    child: _buildModeTab(
                      index: 0,
                      icon: Icons.person_search_rounded,
                      label: 'Pesquisar Contato',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildModeTab(
                      index: 1,
                      icon: Icons.dialpad_rounded,
                      label: 'Digitar Número',
                    ),
                  ),
                ],
              ),
            ),
            if (hasMultipleInboxes) ...[
              const SizedBox(height: 8),
              ExpressivePressable(
                onTap: _openInboxPopover,
                pressedScale: 0.98,
                child: Container(
                  key: _inboxAnchorKey,
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white.withOpacity(0.18), width: 0.85),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.all_inbox_rounded, size: 16, color: Colors.white.withOpacity(0.75)),
                      const SizedBox(width: 8),
                      Text(
                        'Caixa:',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withOpacity(0.55),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: Color(0xFF34D399),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          selectedInboxName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(Icons.unfold_more_rounded, size: 17, color: Colors.white.withOpacity(0.65)),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_errorMsg != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withOpacity(0.18),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.45)),
                ),
                child: Text(
                  _errorMsg!,
                  style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12),
                ),
              ),
            ],

            if (_isOpening)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                      SizedBox(height: 12),
                      Text('Abrindo conversa...', style: TextStyle(color: Colors.white70, fontSize: 13)),
                    ],
                  ),
                ),
              )
            else if (_mode == 0) ...[
              TextField(
                controller: _searchController,
                onChanged: _onSearchChanged,
                style: const TextStyle(fontSize: 13, color: Colors.white),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white.withOpacity(0.08),
                  hintText: 'Pesquisar por nome, telefone ou e-mail...',
                  hintStyle: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.75)),
                  prefixIcon: const Icon(Icons.search, size: 18, color: Colors.white),
                  suffixIcon: query.isNotEmpty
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
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                ),
              ),
              const SizedBox(height: 10),

              if (queryDigits.length >= 8) ...[
                GestureDetector(
                  onTap: () => _openConversation(phone: query),
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)]),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withOpacity(0.28)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.send_rounded, color: Colors.white, size: 17),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Iniciar conversa com "$query"',
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              if (_isSearching)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 22),
                  child: Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.2)),
                )
              else if (displayContacts.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 22),
                  child: Center(
                    child: Text(
                      query.length >= 2
                          ? 'Nenhum contato encontrado para "$query".'
                          : 'Digite o nome ou telefone para buscar contatos.',
                      style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12.5),
                    ),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 6),
                  child: Text(
                    query.length >= 2 ? 'CONTATOS ENCONTRADOS (${displayContacts.length})' : 'CONTATOS RECENTES',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white.withOpacity(0.60),
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: displayContacts.length,
                    separatorBuilder: (_, __) => Divider(height: 1, color: Colors.white.withOpacity(0.08)),
                    itemBuilder: (_, idx) {
                      final c = displayContacts[idx];
                      final cid = c['id'] is int ? c['id'] as int : int.tryParse(c['id']?.toString() ?? '');
                      final name = (c['name']?.toString().trim().isNotEmpty == true)
                          ? c['name'].toString().trim()
                          : (c['phone_number']?.toString() ?? 'Contato');
                      final phone = c['phone_number']?.toString() ?? '';
                      final email = c['email']?.toString() ?? '';
                      final thumb = c['thumbnail']?.toString() ?? '';
                      final subtitle = phone.isNotEmpty ? phone : email;

                      return ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        leading: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withOpacity(0.14),
                            border: Border.all(color: Colors.white.withOpacity(0.24)),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: thumb.isNotEmpty
                              ? CachedNetworkImage(
                                  imageUrl: thumb,
                                  fit: BoxFit.cover,
                                  memCacheWidth: 120,
                                  memCacheHeight: 120,
                                  fadeInDuration: Duration.zero,
                                  fadeOutDuration: Duration.zero,
                                  errorWidget: (_, __, ___) => Center(
                                    child: Text(_getInitials(name), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                  ),
                                )
                              : Center(
                                  child: Text(_getInitials(name), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                ),
                        ),
                        title: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                        subtitle: subtitle.isNotEmpty
                            ? Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5),
                              )
                            : null,
                        trailing: Icon(Icons.chevron_right_rounded, color: Colors.white.withOpacity(0.55), size: 20),
                        onTap: () => _openConversation(
                          contactId: cid,
                          name: name,
                          phone: phone,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ] else ...[
              TextField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                autofocus: true,
                style: const TextStyle(fontSize: 14, color: Colors.white),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white.withOpacity(0.08),
                  labelText: 'Número de telefone (com DDD)',
                  labelStyle: TextStyle(color: Colors.white.withOpacity(0.75), fontSize: 12.5),
                  hintText: 'Ex: 63 99999-0000 ou $_defaultCountryCode...',
                  hintStyle: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12.5),
                  prefixIcon: const Icon(Icons.phone_outlined, size: 18, color: Colors.white),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withOpacity(0.20)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withOpacity(0.20)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withOpacity(0.45), width: 1.2),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                style: const TextStyle(fontSize: 13.5, color: Colors.white),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white.withOpacity(0.08),
                  labelText: 'Nome do contato (opcional)',
                  labelStyle: TextStyle(color: Colors.white.withOpacity(0.75), fontSize: 12.5),
                  hintText: 'Se for um número novo, salva com este nome',
                  hintStyle: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                  prefixIcon: const Icon(Icons.person_outline_rounded, size: 18, color: Colors.white),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withOpacity(0.20)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withOpacity(0.20)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withOpacity(0.45), width: 1.2),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Código de país padrão: $_defaultCountryCode (alterável em Ajustes)',
                style: const TextStyle(fontSize: 11, color: Color(0xFFCBD5E1)),
              ),
            ],
          ],
        ),
      ),
      footer: (!_isOpening && _mode == 1)
          ? SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                onPressed: _handleStartByPhone,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF255784),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: const Icon(Icons.send_rounded, size: 18),
                label: const Text(
                  'Iniciar Conversa',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
            )
          : null,
    );
  }

  Widget _buildModeTab({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final isSelected = _mode == index;
    return ExpressiveGroupItem(
      index: index,
      pushDistance: 6.0,
      pressedScaleX: 1.05,
      pressedScaleY: 0.95,
      onTap: () {
        setState(() {
          _mode = index;
          _errorMsg = null;
        });
      },
      child: AnimatedContainer(
        duration: ExpressiveSprings.defaultEffectsDuration,
        curve: ExpressiveSprings.defaultEffects,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: isSelected
              ? const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)])
              : null,
          color: isSelected ? null : Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? Colors.white.withOpacity(0.35) : Colors.white.withOpacity(0.18),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

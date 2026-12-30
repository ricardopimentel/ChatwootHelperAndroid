import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import '../../core/constants/app_colors.dart';
import '../../core/motion/expressive_motion.dart';
import '../../core/services/home_search_bridge.dart';
import '../../core/services/mass_sender_bridge.dart';
import '../../core/storage/storage_service.dart';
import '../../core/theme/app_liquid_glass.dart';
import '../../models/contact.dart';
import '../../models/conversation.dart';
import '../../models/reminder.dart';
import '../../services/chatwoot_service.dart';
import '../../services/reminder_service.dart';
import '../../widgets/auto_hide_scroll_header.dart';
import '../../widgets/frosted_modal_shell.dart';
import '../../widgets/liquid_segmented_control.dart';
import '../../widgets/reminder_editor_sheet.dart';
import '../chats/chat_detail_screen.dart';

class RemindersScreen extends StatefulWidget {
  const RemindersScreen({super.key});

  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _scrollController = ScrollController();
  final _headerController = ScrollHeaderVisibilityController();
  bool _isSearchVisible = false;
  bool _isSyncing = false;
  int? _currentUserId;

  // Filtros combináveis
  String _visibilityFilter = 'all'; // 'all', 'private', 'shared'
  final Set<String> _selectedLabels = {};
  int? _filterByContactId;
  String? _filterByContactName;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onListScroll);
    HomeSearchBridge.remindersToggleTick.addListener(_onExternalSearchToggle);
    _init();
  }

  void _onListScroll() {
    _headerController.handleScroll(_scrollController, forceVisible: _isSearchVisible);
  }

  void _onExternalSearchToggle() {
    if (!mounted) return;
    _toggleSearchVisibility();
  }

  Future<void> _init() async {
    _currentUserId = await StorageService.getUserId();
    await ReminderService.getCachedReminders();
    if (mounted) setState(() {});
    await _syncFromChatwoot();
  }

  Future<void> _syncFromChatwoot() async {
    if (!mounted) return;
    setState(() => _isSyncing = true);
    await ReminderService.syncReminders();
    if (mounted) setState(() => _isSyncing = false);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onListScroll);
    _scrollController.dispose();
    _headerController.dispose();
    HomeSearchBridge.remindersToggleTick.removeListener(_onExternalSearchToggle);
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _toggleSearchVisibility() {
    HapticFeedback.lightImpact();
    setState(() {
      _isSearchVisible = !_isSearchVisible;
      HomeSearchBridge.remindersSearchOpen.value = _isSearchVisible;
      if (_isSearchVisible) {
        _headerController.show();
        Future.delayed(const Duration(milliseconds: 150), () {
          if (mounted) _searchFocusNode.requestFocus();
        });
      } else {
        _searchFocusNode.unfocus();
        if (_searchController.text.isNotEmpty) {
          _searchController.clear();
        }
      }
    });
  }

  List<String> _extractAvailableLabels(List<Reminder> all) {
    final set = <String>{};
    for (final r in all) {
      set.addAll(r.allLabels);
    }
    final list = set.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  List<Reminder> _applyFilters(List<Reminder> all) {
    final query = _searchController.text.trim().toLowerCase();

    return all.where((r) {
      // 1. Filtro de Visibilidade (Todos / Meus / Equipe)
      if (_visibilityFilter == 'private' && !r.isPrivate) return false;
      if (_visibilityFilter == 'shared' && !r.isShared) return false;

      // 2. Filtro por Contato Específico
      if (_filterByContactId != null && r.contactId != _filterByContactId) return false;

      // 4. Filtro por Labels (OR entre selecionadas)
      if (_selectedLabels.isNotEmpty) {
        final remLabelsLower = r.allLabels.map((e) => e.toLowerCase()).toSet();
        final matchesAny = _selectedLabels.any((sel) => remLabelsLower.contains(sel.toLowerCase()));
        if (!matchesAny) return false;
      }

      // 5. Busca textual por Contato, Título, Label ou Descrição
      if (query.isNotEmpty) {
        final inContact = r.contactName.toLowerCase().contains(query) ||
            (r.contactPhone ?? '').toLowerCase().contains(query);
        final inTitle = r.title.toLowerCase().contains(query);
        final inDesc = r.description.toLowerCase().contains(query);
        final inLabels = r.allLabels.any((l) => l.toLowerCase().contains(query));
        if (!inContact && !inTitle && !inDesc && !inLabels) return false;
      }

      return true;
    }).toList();
  }

  Future<void> _openContactChat(Reminder item) async {
    final accountId = await StorageService.getAccountId();
    if (accountId == null || accountId <= 0 || !mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator(color: Colors.white)),
    );

    Conversation? targetConv;
    try {
      final convs = await ChatwootService.getContactConversations(
        accountId: accountId,
        contactId: item.contactId,
      );
      if (convs.isNotEmpty) {
        final active = convs.where((c) => c.status == 'open' || c.status == 'pending').toList();
        targetConv = active.isNotEmpty ? active.first : convs.first;
      }
    } catch (_) {}

    if (!mounted) return;
    Navigator.pop(context); // fecha loading

    if (targetConv != null) {
      await Navigator.push(
        context,
        ExpressivePageRoute(builder: (_) => ChatDetailScreen(conversation: targetConv!)),
      );
      _syncFromChatwoot();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Nenhuma conversa encontrada para ${item.contactName}.'),
          backgroundColor: const Color(0xFF255784),
        ),
      );
    }
  }

  Future<void> _exportFilteredCsv(List<Reminder> filtered) async {
    if (filtered.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nenhum lembrete na lista filtrada para exportar.')),
      );
      return;
    }

    try {
      final file = await ReminderService.exportFilteredToCsvFile(filtered);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('CSV exportado (${filtered.length} lembretes):\n${file.path}'),
          backgroundColor: const Color(0xFF10B981),
          duration: const Duration(seconds: 5),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao exportar CSV: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  void _sendFilteredToMassSender(List<Reminder> filtered) {
    if (filtered.isEmpty) return;

    // Deduplica contatos por contactId (mantendo apenas 1 envio por cliente)
    final seenContactIds = <int>{};
    final seenPhones = <String>{};
    final List<MassSenderTarget> targets = [];
    int skippedNoPhone = 0;

    for (final r in filtered) {
      if (!seenContactIds.add(r.contactId)) continue;
      final phone = (r.contactPhone ?? '').trim();
      final digits = phone.replaceAll(RegExp(r'\D'), '');
      if (digits.isEmpty) {
        skippedNoPhone++;
        continue;
      }
      if (!seenPhones.add(digits)) continue;

      targets.add(MassSenderTarget(
        contactId: r.contactId,
        name: r.contactName,
        phone: phone,
        reminderTitle: r.title,
        reminderDescription: r.description,
      ));
    }

    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Os contatos filtrados não possuem número de telefone cadastrado.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
      return;
    }

    final parts = <String>[];
    if (_selectedLabels.isNotEmpty) parts.add('Labels: ${_selectedLabels.join(', ')}');
    if (_searchController.text.trim().isNotEmpty) parts.add('Busca: "${_searchController.text.trim()}"');
    if (_filterByContactName != null) parts.add('Contato: $_filterByContactName');
    final sourceLabel = parts.isNotEmpty
        ? 'Lembretes Filtrados (${parts.join(' • ')})'
        : 'Lembretes Filtrados (${targets.length} contatos)';

    MassSenderBridge.sendTargetsToMassSender(
      targets: targets,
      sourceLabel: sourceLabel,
    );

    if (skippedNoPhone > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${targets.length} contatos enviados para Disparos ($skippedNoPhone sem telefone ignorados).',
          ),
          backgroundColor: const Color(0xFF255784),
        ),
      );
    }
  }

  void _openLabelFilterModal(List<String> availableLabels) {
    showExpressiveModalBottomSheet<void>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => FrostedModalShell(
          icon: Icons.label_outline_rounded,
          title: 'Filtrar por Labels',
          subtitle: _selectedLabels.isEmpty
              ? 'Selecione uma ou mais etiquetas'
              : '${_selectedLabels.length} selecionada(s)',
          maxHeight: MediaQuery.of(ctx).size.height * 0.65,
          headerTrailing: _selectedLabels.isNotEmpty
              ? TextButton(
                  onPressed: () {
                    setState(() => _selectedLabels.clear());
                    setModalState(() {});
                  },
                  child: const Text('Limpar', style: TextStyle(color: Color(0xFFF87171), fontSize: 12.5, fontWeight: FontWeight.w600)),
                )
              : null,
          onClose: () => Navigator.pop(ctx),
          body: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
            child: availableLabels.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text(
                        'Nenhuma label encontrada nos seus lembretes.',
                        style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
                      ),
                    ),
                  )
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: availableLabels.map((label) {
                      final isSel = _selectedLabels.contains(label);
                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            if (isSel) {
                              _selectedLabels.remove(label);
                            } else {
                              _selectedLabels.add(label);
                            }
                          });
                          setModalState(() {});
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: isSel ? const Color(0xFF255784) : Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: isSel ? const Color(0xFF3A75A4) : Colors.white.withOpacity(0.18),
                            ),
                          ),
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final bool hasContactChip = _filterByContactId != null;
    final headerHeight = topPadding +
        106.0 +
        (_isSearchVisible ? 48.0 : 0.0) +
        (hasContactChip ? 34.0 : 0.0);

    return ValueListenableBuilder<List<Reminder>>(
      valueListenable: ReminderService.remindersNotifier,
      builder: (context, allReminders, _) {
        final availableLabels = _extractAvailableLabels(allReminders);
        final filtered = _applyFilters(allReminders);
        final uniqueContactCount = filtered.map((r) => r.contactId).toSet().length;

        return Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            children: [
              // 1. Lista Fluida de Lembretes isolada em RepaintBoundary para 120 FPS
              RepaintBoundary(
                child: RefreshIndicator(
                color: const Color(0xFF6BA5D4),
                backgroundColor: const Color(0xFF141821),
                edgeOffset: headerHeight + 4,
                onRefresh: _syncFromChatwoot,
                child: filtered.isEmpty
                    ? ListView(
                        controller: _scrollController,
                        padding: EdgeInsets.fromLTRB(24, headerHeight + 48, 24, 120),
                        children: [
                          Icon(Icons.alarm_off_rounded, size: 52, color: Colors.white.withOpacity(0.22)),
                          const SizedBox(height: 12),
                          Text(
                            allReminders.isEmpty
                                ? 'Nenhum lembrete sincronizado.'
                                : 'Nenhum lembrete encontrado com estes filtros.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white70),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            allReminders.isEmpty
                                ? 'Toque no botão + ou no sino dentro de uma conversa para vincular um lembrete ao contato.'
                                : 'Tente limpar a busca ou alterar as labels selecionadas.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: Colors.white.withOpacity(0.45)),
                          ),
                        ],
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        padding: EdgeInsets.fromLTRB(0, headerHeight + 4, 0, 120),
                        itemCount: filtered.length + 1,
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return _buildBatchActionBar(filtered, uniqueContactCount);
                          }
                          final item = filtered[index - 1];
                          return _buildReminderCard(
                            item,
                            showDivider: index < filtered.length,
                          );
                        },
                      ),
                ),
              ),

              // 2a. Fundo OLED superior fixo (encolhe suavemente junto com a pílula de filtros)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: PinnedHeaderTopFade(
                  controller: _headerController,
                  expandedHeight: headerHeight + 22,
                  collapsedHeight: topPadding + 68 + (_isSearchVisible ? 48.0 : 0.0) + (hasContactChip ? 34.0 : 0.0),
                ),
              ),

              // 2b. Barra superior FIXA (Título + Labels + Sync + "+") e SOMENTE a pílula de filtros encolhe até sumir
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LiquidGlassBatch(
                  child: Padding(
                    padding: EdgeInsets.only(top: topPadding + 6, bottom: 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Linha 1 (FIXA): Large Title "Lembretes" + Pílulas flutuantes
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
                                  child: const Text('Lembretes'),
                                ),
                              ),
                            if (_isSyncing) ...[
                              const SizedBox(width: 10),
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF6BA5D4)),
                              ),
                            ],
                            const Spacer(),
                            ExpressiveButtonGroup(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildHeaderIconBtn(
                                    groupIndex: 0,
                                    icon: Icons.label_outline_rounded,
                                    isActive: _selectedLabels.isNotEmpty,
                                    badgeCount: _selectedLabels.length,
                                    tooltip: 'Filtrar por Labels',
                                    onTap: () => _openLabelFilterModal(availableLabels),
                                  ),
                                  const SizedBox(width: 8),
                                  _buildHeaderIconBtn(
                                    groupIndex: 1,
                                    icon: Icons.sync_rounded,
                                    isActive: false,
                                    tooltip: 'Sincronizar com Chatwoot',
                                    onTap: _syncFromChatwoot,
                                  ),
                                  const SizedBox(width: 8),
                                  // Botão circular Liquid Glass "+" (Novo Lembrete)
                                  ExpressiveGroupItem(
                                    index: 2,
                                    pushDistance: 6.0,
                                    pressedScaleX: 1.08,
                                    pressedScaleY: 0.92,
                                    onTap: () async {
                                      HapticFeedback.lightImpact();
                                      final saved = await ReminderEditorSheet.show(context);
                                      if (saved == true) {
                                        _syncFromChatwoot();
                                      }
                                    },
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

                      // Linha 2 (Opcional): Campo de Busca expandido pela bolha inferior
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
                                  onChanged: (_) => setState(() {}),
                                  style: const TextStyle(fontSize: 13.5, color: Colors.white),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white.withOpacity(0.11),
                                    hintText: 'Filtrar por contato, título, label ou descrição...',
                                    hintStyle: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.55)),
                                    prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Color(0xFF6BA5D4)),
                                    suffixIcon: _searchController.text.isNotEmpty
                                        ? IconButton(
                                            icon: const Icon(Icons.clear_rounded, size: 17, color: Colors.white70),
                                            onPressed: () {
                                              _searchController.clear();
                                              setState(() {});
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
                          child: LiquidSegmentedControl(
                            selectedIndex: _visibilityFilter == 'private'
                                ? 1
                                : (_visibilityFilter == 'shared' ? 2 : 0),
                            onChanged: (idx) {
                              const keys = ['all', 'private', 'shared'];
                              setState(() => _visibilityFilter = keys[idx]);
                            },
                            items: const [
                              LiquidSegmentItem(label: 'Todos'),
                              LiquidSegmentItem(label: 'Meus'),
                              LiquidSegmentItem(label: 'Equipe'),
                            ],
                          ),
                        ),
                      ),

                      // Chip compacto de Contato filtrado (quando ativo)
                      if (hasContactChip)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: GestureDetector(
                            onTap: () {
                              HapticFeedback.lightImpact();
                              setState(() {
                                _filterByContactId = null;
                                _filterByContactName = null;
                              });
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
                                    _filterByContactName ?? 'Contato',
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
      },
    );
  }

  Widget _buildBatchActionBar(List<Reminder> filtered, int uniqueContactCount) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF14171F),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.08), width: 0.8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${filtered.length} ${filtered.length == 1 ? 'lembrete' : 'lembretes'}',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white),
                ),
                Text(
                  '$uniqueContactCount ${uniqueContactCount == 1 ? 'contato único' : 'contatos únicos'}',
                  style: TextStyle(fontSize: 11.5, color: Colors.white.withOpacity(0.48)),
                ),
              ],
            ),
          ),
          // Exportar CSV Filtrado
          OutlinedButton.icon(
            onPressed: () => _exportFilteredCsv(filtered),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.white.withOpacity(0.07),
              side: BorderSide(color: Colors.white.withOpacity(0.14)),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 34),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.file_download_outlined, size: 16),
            label: const Text('CSV', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          // Enviar Mensagem em Massa para Filtrados
          ElevatedButton.icon(
            onPressed: () => _sendFilteredToMassSender(filtered),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF255784),
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(0, 34),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.send_time_extension_rounded, size: 15),
            label: Text('Disparar ($uniqueContactCount)', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _buildReminderCard(Reminder item, {bool showDivider = true}) {
    final dateFmt = DateFormat('dd/MM · HH:mm');
    final canDelete = item.canDeleteBy(_currentUserId);
    final labelsToShow = item.allLabels;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        splashColor: Colors.white.withOpacity(0.06),
        highlightColor: Colors.white.withOpacity(0.05),
        onTap: () => _openContactChat(item),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 11, 10, 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Indicador sutil de atraso + Checkbox Liquid Glass
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: AppLiquidGlass.checkbox(
                      value: item.isCompleted,
                      onChanged: (_) => ReminderService.toggleReminder(item),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Linha 1: Título do lembrete + Atrasado / Data curta
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Expanded(
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                  color: item.isCompleted ? Colors.white.withOpacity(0.42) : Colors.white,
                                  decoration: item.isCompleted ? TextDecoration.lineThrough : null,
                                ),
                              ),
                            ),
                            if (item.reminderDate != null) ...[
                              const SizedBox(width: 8),
                              Text(
                                dateFmt.format(item.reminderDate!),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: item.isCompleted
                                      ? const Color(0xFF34D399)
                                      : (item.isOverdue ? const Color(0xFFF87171) : const Color(0xFFFBBF24)),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),

                        // Linha 2: Contato (toque para filtrar) + micro-ponto de visibilidade
                        GestureDetector(
                          onTap: () => setState(() {
                            _filterByContactId = item.contactId;
                            _filterByContactName = item.contactName;
                          }),
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  item.contactName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF6BA5D4),
                                  ),
                                ),
                              ),
                              if (item.isOverdue && !item.isCompleted) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEF4444).withOpacity(0.20),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: const Text(
                                    'ATRASADO',
                                    style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Color(0xFFF87171)),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),

                        // Linha 3: Descrição
                        if (item.description.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            item.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.32,
                              color: item.isCompleted
                                  ? Colors.white.withOpacity(0.32)
                                  : Colors.white.withOpacity(0.56),
                            ),
                          ),
                        ],

                        // Linha 4: Metadados minimalistas com micro-pontos + labels
                        const SizedBox(height: 5),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: item.isShared ? const Color(0xFF34D399) : Colors.white.withOpacity(0.35),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  item.isShared ? 'EQUIPE' : 'INDIVIDUAL',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: item.isShared ? const Color(0xFF34D399) : Colors.white.withOpacity(0.45),
                                    letterSpacing: 0.35,
                                  ),
                                ),
                              ],
                            ),
                            if (item.isShared && item.createdByName.isNotEmpty) ...[
                              Text('·', style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.28))),
                              Text(
                                item.createdByName.split(' ').first,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFC4B5FD),
                                ),
                              ),
                            ],
                            ...labelsToShow.map((l) {
                              final isSelectedLabel = _selectedLabels.contains(l);
                              return GestureDetector(
                                onTap: () {
                                  setState(() {
                                    if (isSelectedLabel) {
                                      _selectedLabels.remove(l);
                                    } else {
                                      _selectedLabels.add(l);
                                    }
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: isSelectedLabel
                                        ? const Color(0xFF255784).withOpacity(0.65)
                                        : Colors.white.withOpacity(0.08),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '#$l',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: isSelectedLabel ? Colors.white : Colors.white.withOpacity(0.70),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Ações discretas: Editar / Excluir
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(Icons.edit_outlined, size: 18, color: Colors.white.withOpacity(0.45)),
                        padding: const EdgeInsets.all(6),
                        constraints: const BoxConstraints(),
                        tooltip: 'Editar Lembrete',
                        onPressed: () async {
                          final saved = await ReminderEditorSheet.show(
                            context,
                            editingReminder: item,
                            initialContact: Contact(
                              id: item.contactId,
                              name: item.contactName,
                              phoneNumber: item.contactPhone,
                              email: item.contactEmail,
                              thumbnail: item.contactAvatar,
                            ),
                          );
                          if (saved == true) _syncFromChatwoot();
                        },
                      ),
                      if (canDelete)
                        IconButton(
                          icon: Icon(Icons.delete_outline_rounded, size: 18, color: const Color(0xFFF87171).withOpacity(0.85)),
                          padding: const EdgeInsets.all(6),
                          constraints: const BoxConstraints(),
                          tooltip: 'Excluir Lembrete',
                          onPressed: () async {
                            final confirm = await showExpressiveDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                backgroundColor: const Color(0xFF14171F),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                                title: const Text('Excluir Lembrete?', style: TextStyle(color: Colors.white, fontSize: 16)),
                                content: Text(
                                  'Remover "${item.title}" do contato ${item.contactName}?',
                                  style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('Excluir', style: TextStyle(color: Colors.white)),
                                  ),
                                ],
                              ),
                            );
                            if (confirm == true) {
                              await ReminderService.deleteReminder(item);
                            }
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),

            // Divisor fino estilo iOS alinhado ao texto
            if (showDivider)
              Container(
                margin: const EdgeInsets.only(left: 50, right: 16),
                height: 0.55,
                color: Colors.white.withOpacity(0.09),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderIconBtn({
    required IconData icon,
    required bool isActive,
    required String tooltip,
    required VoidCallback onTap,
    int badgeCount = 0,
    int groupIndex = 0,
  }) {
    return ExpressiveGroupItem(
      index: groupIndex,
      pushDistance: 6.0,
      pressedScaleX: 1.08,
      pressedScaleY: 0.92,
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            SizedBox(
              width: 36,
              height: 36,
              child: AppLiquidGlass.pill(
                cornerRadius: 18,
                blur: 0.0,
                color: isActive ? const Color(0x78255784) : const Color(0x36181D27),
                interactiveTouch: true,
                withShadow: false,
                child: Center(
                  child: Icon(
                    icon,
                    color: Colors.white.withOpacity(isActive ? 1.0 : 0.90),
                    size: 18,
                  ),
                ),
              ),
            ),
            if (badgeCount > 0)
              Positioned(
                top: -3,
                right: -3,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3A75A4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFrostedCard({
    required Widget child,
    EdgeInsetsGeometry? padding,
    Color? borderColor,
    double borderWidth = 1.0,
  }) {
    return AppLiquidGlass.cardLite(
      cornerRadius: 18,
      color: const Color(0x660F172A),
      borderTint: borderColor,
      child: padding != null ? Padding(padding: padding, child: child) : child,
    );
  }
}

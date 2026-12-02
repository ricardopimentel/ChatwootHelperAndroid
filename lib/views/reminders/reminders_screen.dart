import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../core/constants/app_colors.dart';
import '../../core/motion/expressive_motion.dart';
import '../../core/services/mass_sender_bridge.dart';
import '../../core/storage/storage_service.dart';
import '../../models/contact.dart';
import '../../models/conversation.dart';
import '../../models/reminder.dart';
import '../../services/chatwoot_service.dart';
import '../../services/reminder_service.dart';
import '../../widgets/frosted_modal_shell.dart';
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
    _init();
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
    final headerHeight = topPadding + (_isSearchVisible ? 156.0 : 106.0);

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
              // 1. Lista de Lembretes com Pull-to-Refresh
              RefreshIndicator(
                color: Colors.white,
                backgroundColor: const Color(0xFF0F172A),
                edgeOffset: headerHeight + 8,
                onRefresh: _syncFromChatwoot,
                child: filtered.isEmpty
                    ? ListView(
                        padding: EdgeInsets.fromLTRB(20, headerHeight + 48, 20, 120),
                        children: [
                          Icon(Icons.alarm_off_rounded, size: 52, color: Colors.white.withOpacity(0.25)),
                          const SizedBox(height: 12),
                          Text(
                            allReminders.isEmpty
                                ? 'Nenhum lembrete sincronizado.'
                                : 'Nenhum lembrete encontrado com estes filtros.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: Colors.white70),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            allReminders.isEmpty
                                ? 'Toque no botão + ou no sino dentro de uma conversa para vincular um lembrete ao contato.'
                                : 'Tente limpar a busca ou alterar as labels selecionadas.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: EdgeInsets.fromLTRB(14, headerHeight + 16, 14, 130),
                        itemCount: filtered.length + 1,
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return _buildBatchActionBar(filtered, uniqueContactCount);
                          }
                          final item = filtered[index - 1];
                          return _buildReminderCard(item);
                        },
                      ),
              ),

              // 2. Cabeçalho Glassmorphic Translúcido Flutuante (idêntico à tela de Conversas)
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
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Linha do Título + Ações (Busca, Labels, Sync)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                            child: Row(
                              children: [
                                const Text(
                                  'Lembretes',
                                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
                                ),
                                if (_isSyncing) ...[
                                  const SizedBox(width: 8),
                                  const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  ),
                                ],
                                const Spacer(),
                                ExpressiveButtonGroup(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // Botão + Novo Lembrete (à esquerda, antes da lupa)
                                      _buildHeaderIconBtn(
                                        groupIndex: 0,
                                        icon: Icons.add_rounded,
                                        isActive: true,
                                        tooltip: 'Novo Lembrete',
                                        onTap: () async {
                                          final saved = await ReminderEditorSheet.show(context);
                                          if (saved == true) {
                                            _syncFromChatwoot();
                                          }
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                      // Botão Busca (mesmos ícones e comportamento da tela inicial)
                                      _buildHeaderIconBtn(
                                        groupIndex: 1,
                                        icon: _isSearchVisible ? Icons.search_off_rounded : Icons.search_rounded,
                                        isActive: _isSearchVisible || _searchController.text.isNotEmpty,
                                        tooltip: 'Buscar por contato, título, label ou descrição',
                                        onTap: _toggleSearchVisibility,
                                      ),
                                      const SizedBox(width: 6),
                                      // Botão Filtro de Labels
                                      _buildHeaderIconBtn(
                                        groupIndex: 2,
                                        icon: Icons.label_outline_rounded,
                                        isActive: _selectedLabels.isNotEmpty,
                                        badgeCount: _selectedLabels.length,
                                        tooltip: 'Filtrar por Labels',
                                        onTap: () => _openLabelFilterModal(availableLabels),
                                      ),
                                      const SizedBox(width: 6),
                                      // Botão Sincronizar
                                      _buildHeaderIconBtn(
                                        groupIndex: 3,
                                        icon: Icons.sync_rounded,
                                        isActive: false,
                                        tooltip: 'Sincronizar com Chatwoot',
                                        onTap: _syncFromChatwoot,
                                      ),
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
                                        onChanged: (_) => setState(() {}),
                                        style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                                        decoration: InputDecoration(
                                          isDense: true,
                                          filled: true,
                                          fillColor: Colors.white.withOpacity(0.08),
                                          hintText: 'Filtrar por contato, título, label ou descrição...',
                                          hintStyle: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.85)),
                                          prefixIcon: const Icon(Icons.search, size: 18, color: Colors.white),
                                          suffixIcon: _searchController.text.isNotEmpty
                                              ? IconButton(
                                                  icon: const Icon(Icons.clear, size: 16, color: Colors.white),
                                                  onPressed: () {
                                                    _searchController.clear();
                                                    setState(() {});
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

                          const SizedBox(height: 6),

                          // Linha de Chips: Todos, Meus, Equipe + Contato filtrado (com física de empurrar vizinhos)
                          SizedBox(
                            height: 34,
                            child: ExpressiveButtonGroup(
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                children: [
                                  _buildFilterChip('Todos', _visibilityFilter == 'all',
                                      () => setState(() => _visibilityFilter = 'all'),
                                      groupIndex: 0),
                                  const SizedBox(width: 6),
                                  _buildFilterChip('Meus', _visibilityFilter == 'private',
                                      () => setState(() => _visibilityFilter = 'private'),
                                      groupIndex: 1),
                                  const SizedBox(width: 6),
                                  _buildFilterChip('Equipe', _visibilityFilter == 'shared',
                                      () => setState(() => _visibilityFilter = 'shared'),
                                      groupIndex: 2),
                                  if (_filterByContactId != null) ...[
                                    const SizedBox(width: 8),
                                    ExpressiveGroupItem(
                                      index: 3,
                                      pushDistance: 7.0,
                                      onTap: () => setState(() {
                                        _filterByContactId = null;
                                        _filterByContactName = null;
                                      }),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF10B981).withOpacity(0.22),
                                          borderRadius: BorderRadius.circular(18),
                                          border: Border.all(color: const Color(0xFF10B981).withOpacity(0.65)),
                                        ),
                                        child: Row(
                                          children: [
                                            Text(
                                              _filterByContactName ?? 'Contato',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF34D399),
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            const Icon(Icons.close_rounded, size: 13, color: Color(0xFF34D399)),
                                          ],
                                        ),
                                      ),
                                    ),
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
      },
    );
  }

  Widget _buildBatchActionBar(List<Reminder> filtered, int uniqueContactCount) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _buildFrostedCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${filtered.length} ${filtered.length == 1 ? 'lembrete' : 'lembretes'}',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
                  Text(
                    '$uniqueContactCount ${uniqueContactCount == 1 ? 'contato único' : 'contatos únicos'}',
                    style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                  ),
                ],
              ),
            ),
            // Exportar CSV Filtrado
            OutlinedButton.icon(
              onPressed: () => _exportFilteredCsv(filtered),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: Colors.white.withOpacity(0.08),
                side: BorderSide(color: Colors.white.withOpacity(0.24)),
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
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                minimumSize: const Size(0, 34),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.send_time_extension_rounded, size: 15),
              label: Text('Disparar ($uniqueContactCount)', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReminderCard(Reminder item) {
    final dateFmt = DateFormat('dd/MM/yyyy • HH:mm');
    final canDelete = item.canDeleteBy(_currentUserId);
    final labelsToShow = item.allLabels;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _buildFrostedCard(
        borderColor: item.isOverdue ? const Color(0xFFEF4444).withOpacity(0.55) : null,
        borderWidth: item.isOverdue ? 1.2 : 1.0,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => _openContactChat(item),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 10, 10, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    value: item.isCompleted,
                    activeColor: const Color(0xFF3A75A4),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                    onChanged: (_) => ReminderService.toggleReminder(item),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Linha 1: Contato + Selo Visibilidade
                        Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () => setState(() {
                                  _filterByContactId = item.contactId;
                                  _filterByContactName = item.contactName;
                                }),
                                child: Row(
                                  children: [
                                    Icon(Icons.person_rounded, size: 14, color: Colors.white.withOpacity(0.75)),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        item.contactName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                    if (item.contactPhone != null && item.contactPhone!.isNotEmpty) ...[
                                      const SizedBox(width: 5),
                                      Text(
                                        item.contactPhone!,
                                        style: const TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8)),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: item.isShared
                                    ? const Color(0xFF10B981).withOpacity(0.16)
                                    : Colors.white.withOpacity(0.10),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: item.isShared
                                      ? const Color(0xFF10B981).withOpacity(0.50)
                                      : Colors.white.withOpacity(0.22),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    item.isShared ? Icons.groups_rounded : Icons.lock_outline_rounded,
                                    size: 10,
                                    color: item.isShared ? const Color(0xFF34D399) : Colors.white.withOpacity(0.85),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    item.isShared ? 'Equipe' : 'Individual',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: item.isShared ? const Color(0xFF34D399) : Colors.white.withOpacity(0.85),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),

                      // Linha 2: Título
                      Text(
                        item.title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: item.isCompleted ? const Color(0xFF94A3B8) : Colors.white,
                          decoration: item.isCompleted ? TextDecoration.lineThrough : null,
                        ),
                      ),

                      // Linha 3: Descrição
                      if (item.description.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          item.description,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: item.isCompleted ? const Color(0xFF64748B) : const Color(0xFFCBD5E1),
                          ),
                        ),
                      ],
                      // Linha 4: Data/Hora do Alarme (se definido) + Autor (se compartilhado)
                      if (item.reminderDate != null || (item.isShared && item.createdByName.isNotEmpty)) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            if (item.reminderDate != null) ...[
                              Icon(
                                Icons.access_time_rounded,
                                size: 12.5,
                                color: item.isCompleted
                                    ? const Color(0xFF34D399)
                                    : (item.isOverdue ? const Color(0xFFF87171) : const Color(0xFFFBBF24)),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                dateFmt.format(item.reminderDate!),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: item.isCompleted
                                      ? const Color(0xFF34D399)
                                      : (item.isOverdue ? const Color(0xFFF87171) : const Color(0xFFFBBF24)),
                                ),
                              ),
                              if (item.isOverdue) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEF4444).withOpacity(0.22),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: const Text(
                                    'ATRASADO',
                                    style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Color(0xFFF87171)),
                                  ),
                                ),
                              ],
                            ],
                            if (item.isShared && item.createdByName.isNotEmpty) ...[
                              if (item.reminderDate != null) const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  item.reminderDate != null
                                      ? '• ${item.createdByName.split(' ').first}'
                                      : 'por ${item.createdByName.split(' ').first}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8)),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],

                      // Linha 5: Labels
                      if (labelsToShow.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 5,
                          runSpacing: 4,
                          children: labelsToShow.map((l) {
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
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  gradient: isSelectedLabel
                                      ? const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)])
                                      : null,
                                  color: isSelectedLabel ? null : Colors.white.withOpacity(0.10),
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: isSelectedLabel
                                        ? Colors.white.withOpacity(0.35)
                                        : Colors.white.withOpacity(0.20),
                                  ),
                                ),
                                child: Text(
                                  '#$l',
                                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Colors.white),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),

                // Ações: Editar / Excluir
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF94A3B8)),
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
                        icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFF87171)),
                        padding: const EdgeInsets.all(6),
                        constraints: const BoxConstraints(),
                        tooltip: 'Excluir Lembrete',
                        onPressed: () async {
                          final confirm = await showExpressiveDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              backgroundColor: const Color(0xFF131D31),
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
        ),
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
      pushDistance: 6.5,
      pressedScaleX: 1.08,
      pressedScaleY: 0.92,
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: ExpressiveSprings.defaultEffectsDuration,
            curve: ExpressiveSprings.defaultEffects,
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              gradient: isActive
                  ? const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)])
                  : null,
              color: isActive ? null : Colors.white.withOpacity(0.10),
              shape: BoxShape.circle,
              border: Border.all(
                color: isActive ? Colors.white.withOpacity(0.35) : Colors.white.withOpacity(0.22),
              ),
            ),
            child: AnimatedSwitcher(
              duration: ExpressiveSprings.fastSpatialDuration,
              switchInCurve: ExpressiveSprings.fastSpatial,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, anim) => ScaleTransition(scale: anim, child: child),
              child: Icon(icon, key: ValueKey(icon), color: Colors.white, size: 18),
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
                  border: Border.all(color: Colors.white.withOpacity(0.40), width: 0.8),
                ),
                child: Text(
                  '$badgeCount',
                  style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, bool isSelected, VoidCallback onTap, {int groupIndex = 0}) {
    return ExpressiveGroupItem(
      index: groupIndex,
      pushDistance: 7.5,
      pressedScaleX: 1.07,
      pressedScaleY: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: ExpressiveSprings.defaultEffectsDuration,
        curve: ExpressiveSprings.defaultEffects,
        padding: const EdgeInsets.symmetric(horizontal: 13),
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
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: Colors.white,
          ),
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
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withOpacity(0.18),
                const Color(0xFF0F172A).withOpacity(0.48),
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: borderColor ?? Colors.white.withOpacity(0.24),
              width: borderWidth,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.20),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

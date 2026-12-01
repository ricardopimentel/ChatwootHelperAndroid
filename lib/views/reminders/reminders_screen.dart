import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/constants/app_colors.dart';
import '../../core/services/mass_sender_bridge.dart';
import '../../core/storage/storage_service.dart';
import '../../models/contact.dart';
import '../../models/conversation.dart';
import '../../models/reminder.dart';
import '../../services/chatwoot_service.dart';
import '../../services/reminder_service.dart';
import '../../widgets/reminder_editor_sheet.dart';
import '../chats/chat_detail_screen.dart';

class RemindersScreen extends StatefulWidget {
  const RemindersScreen({super.key});

  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  final _searchController = TextEditingController();
  bool _isSearchVisible = false;
  bool _isSyncing = false;
  int? _currentUserId;

  // Filtros combináveis
  String _statusFilter = 'pending'; // 'pending', 'overdue', 'today', 'completed', 'all'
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
    _searchController.dispose();
    super.dispose();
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
      // 1. Filtro de Status
      if (_statusFilter == 'pending' && r.isCompleted) return false;
      if (_statusFilter == 'overdue' && !r.isOverdue) return false;
      if (_statusFilter == 'today' && (!r.isToday || r.isCompleted)) return false;
      if (_statusFilter == 'completed' && !r.isCompleted) return false;

      // 2. Filtro de Visibilidade
      if (_visibilityFilter == 'private' && !r.isPrivate) return false;
      if (_visibilityFilter == 'shared' && !r.isShared) return false;

      // 3. Filtro por Contato Específico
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
      builder: (_) => const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8))),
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
        MaterialPageRoute(builder: (_) => ChatDetailScreen(conversation: targetConv!)),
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
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.45),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withOpacity(0.16),
                    const Color(0xFF0F172A).withOpacity(0.84),
                  ],
                ),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
                border: Border.all(color: Colors.white.withOpacity(0.22)),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.label_outline_rounded, color: Color(0xFF38BDF8), size: 20),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Filtrar por Labels',
                            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                        ),
                        if (_selectedLabels.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              setState(() => _selectedLabels.clear());
                              setModalState(() {});
                            },
                            child: const Text('Limpar', style: TextStyle(color: Color(0xFFF87171))),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (availableLabels.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          'Nenhuma label encontrada nos seus lembretes.',
                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                        ),
                      )
                    else
                      Wrap(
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
                                gradient: isSel
                                    ? const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)])
                                    : null,
                                color: isSel ? null : Colors.white.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: isSel ? const Color(0xFF38BDF8) : Colors.white.withOpacity(0.18),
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
                  ],
                ),
              ),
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
                color: const Color(0xFF38BDF8),
                backgroundColor: const Color(0xFF131D31),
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
                        padding: EdgeInsets.fromLTRB(12, headerHeight + 10, 12, 130),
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
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
                                  ),
                                ],
                                const Spacer(),
                                // Botão Busca
                                _buildHeaderIconBtn(
                                  icon: _isSearchVisible ? Icons.close_rounded : Icons.search_rounded,
                                  isActive: _isSearchVisible || _searchController.text.isNotEmpty,
                                  tooltip: 'Buscar por contato, título, label ou descrição',
                                  onTap: () {
                                    setState(() {
                                      _isSearchVisible = !_isSearchVisible;
                                      if (!_isSearchVisible) _searchController.clear();
                                    });
                                  },
                                ),
                                const SizedBox(width: 6),
                                // Botão Filtro de Labels
                                _buildHeaderIconBtn(
                                  icon: Icons.label_outline_rounded,
                                  isActive: _selectedLabels.isNotEmpty,
                                  badgeCount: _selectedLabels.length,
                                  tooltip: 'Filtrar por Labels',
                                  onTap: () => _openLabelFilterModal(availableLabels),
                                ),
                                const SizedBox(width: 6),
                                // Botão Sincronizar
                                _buildHeaderIconBtn(
                                  icon: Icons.sync_rounded,
                                  isActive: false,
                                  tooltip: 'Sincronizar com Chatwoot',
                                  onTap: _syncFromChatwoot,
                                ),
                                const SizedBox(width: 6),
                                // Botão + Novo Lembrete no topo
                                _buildHeaderIconBtn(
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
                              ],
                            ),
                          ),

                          // Campo de busca expansível
                          if (_isSearchVisible)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                              child: TextField(
                                controller: _searchController,
                                autofocus: true,
                                onChanged: (_) => setState(() {}),
                                style: const TextStyle(fontSize: 13, color: Colors.white),
                                decoration: InputDecoration(
                                  hintText: 'Filtrar por contato, título, label ou descrição...',
                                  hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                  prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Color(0xFF38BDF8)),
                                  suffixIcon: _searchController.text.isNotEmpty
                                      ? IconButton(
                                          icon: const Icon(Icons.clear_rounded, size: 16, color: Colors.white70),
                                          onPressed: () {
                                            _searchController.clear();
                                            setState(() {});
                                          },
                                        )
                                      : null,
                                  filled: true,
                                  fillColor: Colors.white.withOpacity(0.10),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(18),
                                    borderSide: BorderSide(color: Colors.white.withOpacity(0.22)),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(18),
                                    borderSide: BorderSide(color: Colors.white.withOpacity(0.22)),
                                  ),
                                ),
                              ),
                            ),

                          const SizedBox(height: 6),

                          // Linha de Chips de Status + Visibilidade + Contato filtrado
                          SizedBox(
                            height: 34,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              children: [
                                _buildFilterChip('Pendentes', _statusFilter == 'pending',
                                    () => setState(() => _statusFilter = 'pending')),
                                const SizedBox(width: 6),
                                _buildFilterChip('Atrasados', _statusFilter == 'overdue',
                                    () => setState(() => _statusFilter = 'overdue')),
                                const SizedBox(width: 6),
                                _buildFilterChip('Hoje', _statusFilter == 'today',
                                    () => setState(() => _statusFilter = 'today')),
                                const SizedBox(width: 6),
                                _buildFilterChip('Concluídos', _statusFilter == 'completed',
                                    () => setState(() => _statusFilter = 'completed')),
                                const SizedBox(width: 6),
                                _buildFilterChip('Todos', _statusFilter == 'all',
                                    () => setState(() => _statusFilter = 'all')),
                                const SizedBox(width: 10),
                                // Divisor visual
                                Container(
                                  width: 1,
                                  margin: const EdgeInsets.symmetric(vertical: 6),
                                  color: Colors.white.withOpacity(0.22),
                                ),
                                const SizedBox(width: 10),
                                _buildVisibilityFilterChip('Meus', 'private'),
                                const SizedBox(width: 6),
                                _buildVisibilityFilterChip('Equipe', 'shared'),
                                if (_filterByContactId != null) ...[
                                  const SizedBox(width: 8),
                                  GestureDetector(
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
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            const Color(0xFF255784).withOpacity(0.32),
            const Color(0xFF131D31).withOpacity(0.70),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.30)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${filtered.length} ${filtered.length == 1 ? 'lembrete' : 'lembretes'}',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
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
              side: BorderSide(color: Colors.white.withOpacity(0.28)),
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
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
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

  Widget _buildReminderCard(Reminder item) {
    final dateFmt = DateFormat('dd/MM/yyyy • HH:mm');
    final canDelete = item.canDeleteBy(_currentUserId);
    final labelsToShow = item.allLabels;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF131D31).withOpacity(0.62),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: item.isOverdue
              ? const Color(0xFFEF4444).withOpacity(0.50)
              : Colors.white.withOpacity(0.10),
          width: item.isOverdue ? 1.2 : 0.9,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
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
                                  const Icon(Icons.person_rounded, size: 14, color: Color(0xFF38BDF8)),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      item.contactName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF38BDF8),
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
                                  : const Color(0xFF255784).withOpacity(0.40),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: item.isShared
                                    ? const Color(0xFF10B981).withOpacity(0.50)
                                    : const Color(0xFF38BDF8).withOpacity(0.35),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  item.isShared ? Icons.groups_rounded : Icons.lock_outline_rounded,
                                  size: 10,
                                  color: item.isShared ? const Color(0xFF34D399) : const Color(0xFF7DD3FC),
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  item.isShared ? 'Equipe' : 'Individual',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: item.isShared ? const Color(0xFF34D399) : const Color(0xFF7DD3FC),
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
                                  color: isSelectedLabel
                                      ? const Color(0xFF3A75A4)
                                      : const Color(0xFF255784).withOpacity(0.45),
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: isSelectedLabel
                                        ? const Color(0xFF38BDF8)
                                        : const Color(0xFF38BDF8).withOpacity(0.25),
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
                          final confirm = await showDialog<bool>(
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
    );
  }

  Widget _buildHeaderIconBtn({
    required IconData icon,
    required bool isActive,
    required String tooltip,
    required VoidCallback onTap,
    int badgeCount = 0,
  }) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        GestureDetector(
          onTap: onTap,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              gradient: isActive
                  ? const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)])
                  : null,
              color: isActive ? null : Colors.white.withOpacity(0.10),
              shape: BoxShape.circle,
              border: Border.all(
                color: isActive ? const Color(0xFF38BDF8) : Colors.white.withOpacity(0.22),
              ),
            ),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
        ),
        if (badgeCount > 0)
          Positioned(
            top: -3,
            right: -3,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: const Color(0xFF38BDF8),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$badgeCount',
                style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF0B1120)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildFilterChip(String label, bool isSelected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: isSelected
              ? const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)])
              : null,
          color: isSelected ? null : Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? const Color(0xFF38BDF8).withOpacity(0.75) : Colors.white.withOpacity(0.18),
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

  Widget _buildVisibilityFilterChip(String label, String value) {
    final isSelected = _visibilityFilter == value;
    return GestureDetector(
      onTap: () {
        setState(() {
          _visibilityFilter = isSelected ? 'all' : value;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF10B981).withOpacity(0.24) : Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? const Color(0xFF10B981) : Colors.white.withOpacity(0.18),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? const Color(0xFF34D399) : Colors.white.withOpacity(0.85),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../core/storage/storage_service.dart';
import '../models/contact.dart';
import '../models/reminder.dart';
import '../services/chatwoot_service.dart';
import '../services/reminder_service.dart';

class ReminderEditorSheet extends StatefulWidget {
  final Contact? initialContact;
  final Reminder? editingReminder;

  const ReminderEditorSheet({
    super.key,
    this.initialContact,
    this.editingReminder,
  });

  static Future<bool?> show(
    BuildContext context, {
    Contact? initialContact,
    Reminder? editingReminder,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.45),
      builder: (_) => ReminderEditorSheet(
        initialContact: initialContact,
        editingReminder: editingReminder,
      ),
    );
  }

  @override
  State<ReminderEditorSheet> createState() => _ReminderEditorSheetState();
}

class _ReminderEditorSheetState extends State<ReminderEditorSheet> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _labelInputController = TextEditingController();
  final _contactSearchController = TextEditingController();

  int? _selectedContactId;
  String _selectedContactName = '';
  String? _selectedContactPhone;
  String? _selectedContactEmail;
  String? _selectedContactAvatar;

  bool _enableAlarm = false;
  DateTime _selectedDate = DateTime.now().add(const Duration(hours: 1));
  String _visibility = Reminder.visibilityPrivate;
  final List<String> _selectedLabels = [];
  List<String> _suggestedLabels = [];

  bool _isSaving = false;
  bool _isSearchingContacts = false;
  List<Map<String, dynamic>> _contactSearchResults = [];
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _suggestedLabels = List<String>.from(ReminderService.accountLabelsNotifier.value);

    if (widget.editingReminder != null) {
      final r = widget.editingReminder!;
      _selectedContactId = r.contactId;
      _selectedContactName = r.contactName;
      _selectedContactPhone = r.contactPhone;
      _selectedContactEmail = r.contactEmail;
      _selectedContactAvatar = r.contactAvatar;
      _titleController.text = r.title;
      _descController.text = r.description;
      _enableAlarm = r.hasAlarm;
      _selectedDate = r.reminderDate ?? DateTime.now().add(const Duration(hours: 1));
      _visibility = r.visibility;
      _selectedLabels.addAll(r.labels);
    } else if (widget.initialContact != null) {
      final c = widget.initialContact!;
      _selectedContactId = c.id;
      _selectedContactName = c.name;
      _selectedContactPhone = c.phoneNumber;
      _selectedContactEmail = c.email;
      _selectedContactAvatar = c.thumbnail;
    }

    _loadAccountLabels();
  }

  Future<void> _loadAccountLabels() async {
    final accountId = await StorageService.getAccountId();
    if (accountId == null || accountId <= 0) return;
    final raw = await ChatwootService.getAccountLabels(accountId);
    final titles = raw
        .map((l) => (l['title'] ?? l['name'] ?? '').toString().trim())
        .where((t) => t.isNotEmpty && t.toLowerCase() != ReminderService.reminderIndexLabel)
        .toSet()
        .toList()
      ..sort();
    if (mounted) {
      setState(() => _suggestedLabels = titles);
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _titleController.dispose();
    _descController.dispose();
    _labelInputController.dispose();
    _contactSearchController.dispose();
    super.dispose();
  }

  void _onSearchContactChanged(String query) {
    _searchDebounce?.cancel();
    final q = query.trim();
    if (q.length < 2) {
      setState(() {
        _contactSearchResults = [];
        _isSearchingContacts = false;
      });
      return;
    }
    setState(() => _isSearchingContacts = true);
    _searchDebounce = Timer(const Duration(milliseconds: 350), () async {
      final accountId = await StorageService.getAccountId();
      if (accountId == null || accountId <= 0) {
        if (mounted) setState(() => _isSearchingContacts = false);
        return;
      }
      final results = await ChatwootService.searchContactsApi(accountId: accountId, query: q);
      if (mounted) {
        setState(() {
          _contactSearchResults = results.take(8).toList();
          _isSearchingContacts = false;
        });
      }
    });
  }

  void _addCustomLabel() {
    final val = _labelInputController.text.trim();
    if (val.isEmpty) return;
    if (!_selectedLabels.any((l) => l.toLowerCase() == val.toLowerCase())) {
      setState(() => _selectedLabels.add(val));
    }
    _labelInputController.clear();
  }

  void _applyQuickTime(Duration offset, {int? fixedHour}) {
    final now = DateTime.now();
    DateTime target = now.add(offset);
    if (fixedHour != null) {
      target = DateTime(target.year, target.month, target.day, fixedHour, 0);
    }
    setState(() => _selectedDate = target);
  }

  Future<void> _pickDateTime() async {
    final now = DateTime.now();
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _selectedDate.isBefore(now) ? now : _selectedDate,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365 * 2)),
    );
    if (pickedDate == null || !mounted) return;

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selectedDate),
    );
    if (pickedTime == null || !mounted) return;

    setState(() {
      _selectedDate = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime.hour,
        pickedTime.minute,
      );
    });
  }

  Future<void> _save() async {
    if (_selectedContactId == null || _selectedContactId! <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecione um contato do Chatwoot para vincular o lembrete.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
      return;
    }
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Digite um título para o lembrete.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);

    final existing = widget.editingReminder;
    final reminder = Reminder(
      id: existing?.id ?? 'rem_${const Uuid().v4()}',
      contactId: _selectedContactId!,
      contactName: _selectedContactName.isNotEmpty ? _selectedContactName : 'Cliente',
      contactPhone: _selectedContactPhone,
      contactEmail: _selectedContactEmail,
      contactAvatar: _selectedContactAvatar,
      contactLabels: existing?.contactLabels ?? const [],
      title: title,
      description: _descController.text.trim(),
      labels: List<String>.from(_selectedLabels),
      reminderDate: _enableAlarm ? _selectedDate : null,
      visibility: _visibility,
      createdById: existing?.createdById ?? 0,
      createdByName: existing?.createdByName ?? '',
      isCompleted: existing?.isCompleted ?? false,
      completedAt: existing?.completedAt,
      createdAt: existing?.createdAt ?? DateTime.now(),
      updatedAt: DateTime.now(),
    );

    final ok = await ReminderService.saveReminder(reminder);
    if (!mounted) return;
    setState(() => _isSaving = false);

    if (ok) {
      Navigator.pop(context, true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Erro ao salvar lembrete no Chatwoot. Verifique sua conexão.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final isLockedContact = widget.initialContact != null || widget.editingReminder != null;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.90),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withOpacity(0.16),
                  const Color(0xFF0F172A).withOpacity(0.82),
                ],
              ),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(color: Colors.white.withOpacity(0.22), width: 1.0),
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.30),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF255784), Color(0xFF3A75A4)],
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.alarm_add_rounded, color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.editingReminder != null ? 'Editar Lembrete' : 'Novo Lembrete no Contato',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                              const Text(
                                'Sincronizado automaticamente entre App e Extensão',
                                style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // 1. Contato Vinculado
                    const Text(
                      'Contato Vinculado',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                    ),
                    const SizedBox(height: 6),
                    if (_selectedContactId != null && _selectedContactId! > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.45)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.person_rounded, color: Color(0xFF38BDF8), size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _selectedContactName,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  if (_selectedContactPhone != null && _selectedContactPhone!.isNotEmpty)
                                    Text(
                                      _selectedContactPhone!,
                                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                                    ),
                                ],
                              ),
                            ),
                            if (!isLockedContact)
                              IconButton(
                                icon: const Icon(Icons.swap_horiz_rounded, color: Colors.white70, size: 20),
                                tooltip: 'Trocar contato',
                                onPressed: () => setState(() {
                                  _selectedContactId = null;
                                  _selectedContactName = '';
                                  _selectedContactPhone = null;
                                }),
                              ),
                          ],
                        ),
                      )
                    else ...[
                      TextField(
                        controller: _contactSearchController,
                        onChanged: _onSearchContactChanged,
                        style: const TextStyle(fontSize: 13.5, color: Colors.white),
                        decoration: InputDecoration(
                          hintText: 'Buscar contato por nome ou telefone...',
                          hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                          prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 19),
                          suffixIcon: _isSearchingContacts
                              ? const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
                                  ),
                                )
                              : null,
                          filled: true,
                          fillColor: Colors.white.withOpacity(0.08),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                          ),
                        ),
                      ),
                      if (_contactSearchResults.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(top: 6),
                          constraints: const BoxConstraints(maxHeight: 160),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A).withOpacity(0.92),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white.withOpacity(0.16)),
                          ),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: _contactSearchResults.length,
                            separatorBuilder: (_, __) => Divider(height: 1, color: Colors.white.withOpacity(0.08)),
                            itemBuilder: (_, idx) {
                              final c = _contactSearchResults[idx];
                              final cid = c['id'] is int ? c['id'] as int : int.tryParse(c['id']?.toString() ?? '0') ?? 0;
                              final cname = (c['name'] ?? 'Cliente').toString();
                              final cphone = c['phone_number']?.toString();
                              final cemail = c['email']?.toString();
                              final cthumb = c['thumbnail']?.toString();
                              return ListTile(
                                dense: true,
                                leading: const Icon(Icons.person_outline_rounded, color: Color(0xFF38BDF8), size: 18),
                                title: Text(cname, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                                subtitle: cphone != null && cphone.isNotEmpty
                                    ? Text(cphone, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5))
                                    : null,
                                onTap: () {
                                  setState(() {
                                    _selectedContactId = cid;
                                    _selectedContactName = cname;
                                    _selectedContactPhone = cphone;
                                    _selectedContactEmail = cemail;
                                    _selectedContactAvatar = cthumb;
                                    _contactSearchResults = [];
                                    _contactSearchController.clear();
                                  });
                                },
                              );
                            },
                          ),
                        ),
                    ],
                    const SizedBox(height: 14),

                    // 2. Visibilidade (Individual vs Compartilhado)
                    const Text(
                      'Visibilidade do Lembrete',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: _buildVisibilityOption(
                            value: Reminder.visibilityPrivate,
                            icon: Icons.lock_outline_rounded,
                            label: 'Individual',
                            subtitle: 'Só você vê',
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _buildVisibilityOption(
                            value: Reminder.visibilityShared,
                            icon: Icons.groups_rounded,
                            label: 'Compartilhado',
                            subtitle: 'Outros agentes veem',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // 3. Título e Descrição
                    const Text(
                      'Título do Lembrete',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _titleController,
                      style: const TextStyle(fontSize: 13.5, color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Ex: Retornar sobre matrícula, Enviar boleto...',
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                        filled: true,
                        fillColor: Colors.white.withOpacity(0.08),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    const Text(
                      'Descrição / Observações',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _descController,
                      maxLines: 3,
                      style: const TextStyle(fontSize: 13, color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Detalhes adicionais para lembrar no retorno...',
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                        filled: true,
                        fillColor: Colors.white.withOpacity(0.08),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 4. Alarme Opcional (desabilitado por padrão)
                    InkWell(
                      onTap: () => setState(() => _enableAlarm = !_enableAlarm),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: _enableAlarm
                              ? const Color(0xFF255784).withOpacity(0.32)
                              : Colors.white.withOpacity(0.06),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: _enableAlarm
                                ? const Color(0xFF38BDF8).withOpacity(0.60)
                                : Colors.white.withOpacity(0.16),
                          ),
                        ),
                        child: Row(
                          children: [
                            Checkbox(
                              value: _enableAlarm,
                              activeColor: const Color(0xFF3A75A4),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                              onChanged: (v) => setState(() => _enableAlarm = v == true),
                            ),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Adicionar alarme',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    'Opcional: receber notificação em data e hora marcada',
                                    style: TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8)),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              _enableAlarm ? Icons.notifications_active_rounded : Icons.notifications_off_outlined,
                              size: 18,
                              color: _enableAlarm ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ),
                      ),
                    ),
                    if (_enableAlarm) ...[
                      const SizedBox(height: 10),
                      const Text(
                        'Data e Horário do Alarme',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                      ),
                      const SizedBox(height: 6),
                      InkWell(
                        onTap: _pickDateTime,
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.white.withOpacity(0.20)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.event_rounded, size: 18, color: Color(0xFF38BDF8)),
                              const SizedBox(width: 10),
                              Text(
                                DateFormat('dd/MM/yyyy • HH:mm').format(_selectedDate),
                                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Colors.white),
                              ),
                              const Spacer(),
                              const Text('Alterar', style: TextStyle(fontSize: 12, color: Color(0xFF38BDF8), fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _buildQuickChip('+30 min', () => _applyQuickTime(const Duration(minutes: 30))),
                            const SizedBox(width: 6),
                            _buildQuickChip('+1 hora', () => _applyQuickTime(const Duration(hours: 1))),
                            const SizedBox(width: 6),
                            _buildQuickChip('+3 horas', () => _applyQuickTime(const Duration(hours: 3))),
                            const SizedBox(width: 6),
                            _buildQuickChip('Amanhã 09h', () => _applyQuickTime(const Duration(days: 1), fixedHour: 9)),
                            const SizedBox(width: 6),
                            _buildQuickChip('+2 dias 09h', () => _applyQuickTime(const Duration(days: 2), fixedHour: 9)),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),

                    // 5. Labels / Etiquetas
                    const Text(
                      'Labels / Etiquetas',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _labelInputController,
                            onSubmitted: (_) => _addCustomLabel(),
                            style: const TextStyle(fontSize: 13, color: Colors.white),
                            decoration: InputDecoration(
                              hintText: 'Adicionar label (ex: financeiro, retorno)...',
                              hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              filled: true,
                              fillColor: Colors.white.withOpacity(0.08),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: _addCustomLabel,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF255784),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          child: const Text('Adicionar', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        ),
                      ],
                    ),
                    if (_selectedLabels.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _selectedLabels.map((label) {
                          return Chip(
                            label: Text(label, style: const TextStyle(fontSize: 11.5, color: Colors.white)),
                            deleteIcon: const Icon(Icons.close_rounded, size: 14, color: Colors.white70),
                            onDeleted: () => setState(() => _selectedLabels.remove(label)),
                            backgroundColor: const Color(0xFF255784).withOpacity(0.75),
                            side: BorderSide(color: const Color(0xFF38BDF8).withOpacity(0.5)),
                            visualDensity: VisualDensity.compact,
                          );
                        }).toList(),
                      ),
                    ],
                    if (_suggestedLabels.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _suggestedLabels
                              .where((s) => !_selectedLabels.any((l) => l.toLowerCase() == s.toLowerCase()))
                              .take(12)
                              .map((s) => Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: GestureDetector(
                                      onTap: () => setState(() => _selectedLabels.add(s)),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withOpacity(0.08),
                                          borderRadius: BorderRadius.circular(14),
                                          border: Border.all(color: Colors.white.withOpacity(0.18)),
                                        ),
                                        child: Text('+ $s', style: const TextStyle(fontSize: 11, color: Color(0xFFCBD5E1))),
                                      ),
                                    ),
                                  ))
                              .toList(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),

                    // Botão Salvar
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton.icon(
                        onPressed: _isSaving ? null : _save,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF255784),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.check_rounded, size: 19),
                        label: Text(
                          _isSaving ? 'Salvando no Chatwoot...' : 'Salvar Lembrete',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                        ),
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

  Widget _buildVisibilityOption({
    required String value,
    required IconData icon,
    required String label,
    required String subtitle,
  }) {
    final selected = _visibility == value;
    return GestureDetector(
      onTap: () => setState(() => _visibility = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          gradient: selected
              ? const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)])
              : null,
          color: selected ? null : Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? const Color(0xFF38BDF8) : Colors.white.withOpacity(0.16),
            width: selected ? 1.2 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: selected ? Colors.white : const Color(0xFF94A3B8)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.white : const Color(0xFFE2E8F0),
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10,
                      color: selected ? Colors.white70 : const Color(0xFF94A3B8),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickChip(String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withOpacity(0.18)),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: Color(0xFFE2E8F0), fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// Sheet em Frosted Glass para visualizar e gerenciar os lembretes de um contato direto de dentro do Chat
class ContactRemindersSheet extends StatefulWidget {
  final Contact contact;

  const ContactRemindersSheet({super.key, required this.contact});

  static Future<void> show(BuildContext context, Contact contact) async {
    final existing = ReminderService.getPendingRemindersForContactSync(contact.id);
    // Se não tem nenhum lembrete em memória, abre o sheet que faz fetch rápido ou já oferece criar
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.45),
      builder: (_) => ContactRemindersSheet(contact: contact),
    );
    if (existing.isEmpty) {
      ReminderService.syncReminders(silent: true);
    }
  }

  @override
  State<ContactRemindersSheet> createState() => _ContactRemindersSheetState();
}

class _ContactRemindersSheetState extends State<ContactRemindersSheet> {
  List<Reminder> _items = [];
  bool _loading = true;
  int? _currentUserId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    _currentUserId = await StorageService.getUserId();
    final list = await ReminderService.getRemindersForContact(widget.contact.id, forceRemote: true);
    if (mounted) {
      setState(() {
        _items = list;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateFmt = DateFormat('dd/MM/yyyy HH:mm');
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.80),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withOpacity(0.16),
                const Color(0xFF0F172A).withOpacity(0.84),
              ],
            ),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: Colors.white.withOpacity(0.22), width: 1.0),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.30),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(colors: [Color(0xFF255784), Color(0xFF3A75A4)]),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.alarm_rounded, color: Colors.white, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Lembretes • ${widget.contact.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: Colors.white),
                            ),
                            Text(
                              widget.contact.phoneNumber ?? 'Contato #${widget.contact.id}',
                              style: const TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton.icon(
                        onPressed: () async {
                          final saved = await ReminderEditorSheet.show(context, initialContact: widget.contact);
                          if (saved == true) _load();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF255784),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('Novo', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 28),
                      child: CircularProgressIndicator(color: Color(0xFF38BDF8), strokeWidth: 2.5),
                    )
                  else if (_items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Column(
                        children: [
                          Icon(Icons.notifications_none_rounded, size: 40, color: Colors.white.withOpacity(0.35)),
                          const SizedBox(height: 8),
                          const Text(
                            'Nenhum lembrete para este contato ainda.',
                            style: TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                          ),
                        ],
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final item = _items[idx];
                          final canDelete = item.canDeleteBy(_currentUserId);
                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.07),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: item.isOverdue
                                    ? const Color(0xFFEF4444).withOpacity(0.45)
                                    : Colors.white.withOpacity(0.14),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Checkbox(
                                  value: item.isCompleted,
                                  activeColor: const Color(0xFF3A75A4),
                                  onChanged: (_) async {
                                    await ReminderService.toggleReminder(item);
                                    _load();
                                  },
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              item.title,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: item.isCompleted ? const Color(0xFF94A3B8) : Colors.white,
                                                decoration: item.isCompleted ? TextDecoration.lineThrough : null,
                                              ),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: item.isShared
                                                  ? const Color(0xFF10B981).withOpacity(0.18)
                                                  : const Color(0xFF38BDF8).withOpacity(0.18),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              item.isShared ? 'Equipe' : 'Individual',
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w700,
                                                color: item.isShared ? const Color(0xFF34D399) : const Color(0xFF38BDF8),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (item.description.isNotEmpty) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          item.description,
                                          style: const TextStyle(fontSize: 12, color: Color(0xFFCBD5E1)),
                                        ),
                                      ],
                                      if (item.reminderDate != null || (item.isShared && item.createdByName.isNotEmpty)) ...[
                                        const SizedBox(height: 5),
                                        Row(
                                          children: [
                                            if (item.reminderDate != null) ...[
                                              Icon(
                                                Icons.access_time_rounded,
                                                size: 12,
                                                color: item.isOverdue ? const Color(0xFFF87171) : const Color(0xFFFBBF24),
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                dateFmt.format(item.reminderDate!),
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: item.isOverdue ? const Color(0xFFF87171) : const Color(0xFFFBBF24),
                                                ),
                                              ),
                                            ],
                                            if (item.isShared && item.createdByName.isNotEmpty) ...[
                                              if (item.reminderDate != null) const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  item.reminderDate != null
                                                      ? '• por ${item.createdByName}'
                                                      : 'por ${item.createdByName}',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8)),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                      if (item.labels.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 4,
                                          runSpacing: 4,
                                          children: item.labels
                                              .map((l) => Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: const Color(0xFF255784).withOpacity(0.55),
                                                      borderRadius: BorderRadius.circular(6),
                                                    ),
                                                    child: Text(l, style: const TextStyle(fontSize: 10, color: Colors.white)),
                                                  ))
                                              .toList(),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Column(
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.edit_outlined, size: 17, color: Color(0xFF38BDF8)),
                                      constraints: const BoxConstraints(),
                                      padding: const EdgeInsets.all(6),
                                      onPressed: () async {
                                        final saved = await ReminderEditorSheet.show(context, editingReminder: item);
                                        if (saved == true) _load();
                                      },
                                    ),
                                    if (canDelete)
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline_rounded, size: 17, color: Color(0xFFF87171)),
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.all(6),
                                        onPressed: () async {
                                          await ReminderService.deleteReminder(item);
                                          _load();
                                        },
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

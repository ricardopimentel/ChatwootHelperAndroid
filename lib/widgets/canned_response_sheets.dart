import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/motion/expressive_motion.dart';
import '../models/canned_response.dart';
import '../services/chatwoot_service.dart';
import 'frosted_modal_shell.dart';

/// Modal para criar, editar ou salvar uma mensagem já enviada como Mensagem Rápida (/).
class SaveCannedResponseSheet extends StatefulWidget {
  final int accountId;
  final String initialContent;
  final String initialShortCode;
  final CannedResponse? editingItem;
  final List<CannedResponse> existingItems;

  const SaveCannedResponseSheet({
    super.key,
    required this.accountId,
    this.initialContent = '',
    this.initialShortCode = '',
    this.editingItem,
    this.existingItems = const [],
  });

  static Future<CannedResponse?> show(
    BuildContext context, {
    required int accountId,
    String initialContent = '',
    String initialShortCode = '',
    CannedResponse? editingItem,
    List<CannedResponse> existingItems = const [],
  }) {
    return showExpressiveModalBottomSheet<CannedResponse>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.32),
      builder: (_) => SaveCannedResponseSheet(
        accountId: accountId,
        initialContent: initialContent,
        initialShortCode: initialShortCode,
        editingItem: editingItem,
        existingItems: existingItems,
      ),
    );
  }

  @override
  State<SaveCannedResponseSheet> createState() => _SaveCannedResponseSheetState();
}

class _SaveCannedResponseSheetState extends State<SaveCannedResponseSheet> {
  late final TextEditingController _shortCodeController;
  late final TextEditingController _contentController;
  final FocusNode _shortCodeFocus = FocusNode();

  bool _isSaving = false;
  String? _errorMessage;

  bool get _isEditing => widget.editingItem != null;

  @override
  void initState() {
    super.initState();
    _shortCodeController = TextEditingController(
      text: widget.editingItem?.shortCode ?? widget.initialShortCode,
    );
    _contentController = TextEditingController(
      text: widget.editingItem?.content ?? widget.initialContent,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _shortCodeFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _shortCodeController.dispose();
    _contentController.dispose();
    _shortCodeFocus.dispose();
    super.dispose();
  }

  String _sanitizeShortCode(String raw) {
    return raw
        .trim()
        .replaceAll(RegExp(r'^/+'), '')
        .replaceAll(RegExp(r'\s+'), '_');
  }

  void _insertVariable(String token) {
    HapticFeedback.selectionClick();
    final text = _contentController.text;
    final sel = _contentController.selection;
    if (sel.isValid && sel.start >= 0 && sel.end >= 0) {
      final newText = text.replaceRange(sel.start, sel.end, token);
      _contentController.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: sel.start + token.length),
      );
    } else {
      final sep = text.isNotEmpty && !text.endsWith(' ') ? ' ' : '';
      final newText = '$text$sep$token';
      _contentController.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
    }
  }

  Future<void> _save() async {
    if (_isSaving) return;
    final shortCode = _sanitizeShortCode(_shortCodeController.text);
    final content = _contentController.text.trim();

    if (shortCode.length < 2) {
      setState(() => _errorMessage = 'Informe um atalho com pelo menos 2 caracteres (ex: boasvindas).');
      return;
    }
    if (content.isEmpty) {
      setState(() => _errorMessage = 'Digite o texto da mensagem rápida.');
      return;
    }

    final duplicate = widget.existingItems.any((item) =>
        item.shortCode.toLowerCase() == shortCode.toLowerCase() &&
        item.id != widget.editingItem?.id);
    if (duplicate) {
      setState(() => _errorMessage = 'Já existe uma mensagem rápida com o atalho "/$shortCode".');
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    final res = _isEditing
        ? await ChatwootService.updateCannedResponse(
            accountId: widget.accountId,
            id: widget.editingItem!.id,
            shortCode: shortCode,
            content: content,
          )
        : await ChatwootService.createCannedResponse(
            accountId: widget.accountId,
            shortCode: shortCode,
            content: content,
          );

    if (!mounted) return;
    if (res.item != null) {
      Navigator.pop(context, res.item);
    } else {
      setState(() {
        _isSaving = false;
        _errorMessage = res.error ?? 'Não foi possível salvar a mensagem rápida.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.of(context).size.height;
    return FrostedModalShell(
      icon: Icons.bolt_rounded,
      title: _isEditing ? 'Editar Mensagem Rápida' : 'Salvar Mensagem Rápida',
      subtitle: 'Digite /atalho no editor de texto para inserir rapidamente',
      maxHeight: screenH * 0.84,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'ATALHO',
              style: TextStyle(
                color: Colors.white.withOpacity(0.65),
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _shortCodeController,
              focusNode: _shortCodeFocus,
              textInputAction: TextInputAction.next,
              style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
              decoration: InputDecoration(
                prefixText: '/ ',
                prefixStyle: const TextStyle(
                  color: Color(0xFF93C5FD),
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
                hintText: 'ex: reingresso, boasvindas, horario',
                hintStyle: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 13),
                filled: true,
                fillColor: Colors.white.withOpacity(0.08),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: Colors.white.withOpacity(0.48), width: 1.2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'TEXTO DA MENSAGEM',
              style: TextStyle(
                color: Colors.white.withOpacity(0.65),
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _contentController,
              minLines: 4,
              maxLines: 8,
              style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.45),
              decoration: InputDecoration(
                hintText: 'Digite o conteúdo completo da mensagem rápida...',
                hintStyle: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 13),
                filled: true,
                fillColor: Colors.white.withOpacity(0.08),
                contentPadding: const EdgeInsets.all(13),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: Colors.white.withOpacity(0.48), width: 1.2),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildVarChip('+ Nome do contato', '{{contact.name}}'),
                  const SizedBox(width: 6),
                  _buildVarChip('+ 1º nome', '{{contact.first_name}}'),
                  const SizedBox(width: 6),
                  _buildVarChip('+ Meu nome', '{{agent.name}}'),
                ],
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withOpacity(0.16),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.45)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded, color: Color(0xFFFCA5A5), size: 17),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(color: Color(0xFFFECACA), fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      footer: SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: _isSaving ? null : _save,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF255784),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14),
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          icon: _isSaving
              ? const SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.bolt_rounded, size: 18),
          label: Text(
            _isSaving
                ? 'Salvando...'
                : (_isEditing ? 'Salvar alterações' : 'Salvar Mensagem Rápida'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }

  Widget _buildVarChip(String label, String token) {
    return InkWell(
      onTap: () => _insertVariable(token),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withOpacity(0.18), width: 0.8),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Color(0xFFCBD5E1),
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Modal para listar, buscar, criar, editar e excluir Mensagens Rápidas (/).
class ManageCannedResponsesSheet extends StatefulWidget {
  final int accountId;

  const ManageCannedResponsesSheet({
    super.key,
    required this.accountId,
  });

  static Future<List<CannedResponse>?> show(
    BuildContext context, {
    required int accountId,
  }) {
    return showExpressiveModalBottomSheet<List<CannedResponse>>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.32),
      builder: (_) => ManageCannedResponsesSheet(accountId: accountId),
    );
  }

  @override
  State<ManageCannedResponsesSheet> createState() => _ManageCannedResponsesSheetState();
}

class _ManageCannedResponsesSheetState extends State<ManageCannedResponsesSheet> {
  final _searchController = TextEditingController();
  List<CannedResponse> _items = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadItems();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    final cached = await ChatwootService.getCachedCannedResponses(widget.accountId);
    if (mounted && cached.isNotEmpty) {
      setState(() {
        _items = cached;
        _isLoading = false;
      });
    }
    final fresh = await ChatwootService.getCannedResponses(accountId: widget.accountId);
    if (mounted) {
      setState(() {
        _items = fresh;
        _isLoading = false;
      });
    }
  }

  String _norm(String s) {
    const withDia = 'ÀÁÂÃÄÅàáâãäåÒÓÔÕÖØòóôõöøÈÉÊËèéêëÇçÌÍÎÏìíîïÙÚÛÜùúûüÿÑñ';
    const withoutDia = 'AAAAAAaaaaaaOOOOOOooooooEEEEeeeeCcIIIIiiiiUUUUuuuuyNn';
    var res = s;
    for (int i = 0; i < withDia.length; i++) {
      res = res.replaceAll(withDia[i], withoutDia[i]);
    }
    return res.toLowerCase().trim();
  }

  Future<void> _openCreateOrEdit({CannedResponse? item}) async {
    final saved = await SaveCannedResponseSheet.show(
      context,
      accountId: widget.accountId,
      editingItem: item,
      existingItems: _items,
    );
    if (saved != null && mounted) {
      setState(() {
        final idx = _items.indexWhere((e) => e.id == saved.id);
        if (idx >= 0) {
          _items[idx] = saved;
        } else {
          _items.insert(0, saved);
        }
      });
      await ChatwootService.saveCachedCannedResponses(widget.accountId, _items);
    }
  }

  Future<void> _confirmDelete(CannedResponse item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131B2E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Excluir Mensagem Rápida', style: TextStyle(color: Colors.white, fontSize: 16)),
        content: Text(
          'Deseja remover o atalho "/${item.shortCode}"?',
          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;
    HapticFeedback.mediumImpact();
    final ok = await ChatwootService.deleteCannedResponse(
      accountId: widget.accountId,
      id: item.id,
    );
    if (!mounted) return;
    if (ok) {
      setState(() => _items.removeWhere((e) => e.id == item.id));
      await ChatwootService.saveCachedCannedResponses(widget.accountId, _items);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Atalho "/${item.shortCode}" removido.'),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível excluir a mensagem rápida.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _norm(_searchController.text);
    final filtered = q.isEmpty
        ? _items
        : _items
            .where((item) => _norm(item.shortCode).contains(q) || _norm(item.content).contains(q))
            .toList();

    return FrostedModalShell(
      icon: Icons.bolt_rounded,
      title: 'Mensagens Rápidas (/)',
      subtitle: '${_items.length} sincronizada${_items.length == 1 ? '' : 's'} com o Chatwoot',
      height: MediaQuery.of(context).size.height * 0.80,
      expandBody: true,
      onClose: () => Navigator.pop(context, _items),
      headerTrailing: TextButton.icon(
        onPressed: () => _openCreateOrEdit(),
        style: TextButton.styleFrom(
          backgroundColor: const Color(0xFF255784),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        icon: const Icon(Icons.add_rounded, size: 15),
        label: const Text('Nova', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      ),
      headerExtra: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: TextField(
          controller: _searchController,
          onChanged: (_) => setState(() {}),
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Filtrar por /atalho ou conteúdo...',
            hintStyle: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 12.5),
            prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Colors.white70),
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
            fillColor: Colors.white.withOpacity(0.08),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
              borderSide: BorderSide(color: Colors.white.withOpacity(0.45)),
            ),
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.2))
          : filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.bolt_rounded, size: 40, color: Colors.white.withOpacity(0.40)),
                        const SizedBox(height: 10),
                        Text(
                          q.isEmpty
                              ? 'Nenhuma mensagem rápida cadastrada ainda.\nToque em "+ Nova" ou selecione uma mensagem enviada na conversa.'
                              : 'Nenhuma mensagem rápida encontrada para "$q".',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white.withOpacity(0.70), fontSize: 13, height: 1.45),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final item = filtered[idx];
                    return Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.07),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white.withOpacity(0.14), width: 0.8),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [Color(0xFF255784), Color(0xFF3A75A4)],
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '/${item.shortCode}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  item.content,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withOpacity(0.88),
                                    fontSize: 12.5,
                                    height: 1.38,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, color: Colors.white70, size: 18),
                            tooltip: 'Editar',
                            onPressed: () => _openCreateOrEdit(item: item),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFFCA5A5), size: 18),
                            tooltip: 'Excluir',
                            onPressed: () => _confirmDelete(item),
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}

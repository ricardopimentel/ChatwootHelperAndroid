import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants/app_colors.dart';
import '../../core/motion/expressive_motion.dart';
import '../../core/network/api_client.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/audio_feedback_service.dart';
import '../../core/storage/storage_service.dart';
import '../../services/chatwoot_service.dart';
import '../../widgets/frosted_modal_shell.dart';
import '../setup_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _url;
  int? _accountId;
  String? _userName;
  String? _userEmail;
  String? _userAvatar;
  bool _isUpdatingAvatar = false;

  // Status do Servidor
  String _serverStatus = 'checking'; // 'online', 'offline', 'checking'
  int? _serverLatencyMs;

  // Notificações
  bool _notifEnabled = true;
  bool _notifSound = true;
  bool _notifVibrate = true;
  bool _notifOnlyMentions = false;
  bool _batteryIgnored = false;
  bool _inboxFilterEnabled = false;
  Set<int> _allowedInboxIds = {};
  List<Map<String, dynamic>> _availableInboxes = [];
  bool _loadingInboxes = false;

  // Gemini
  final _geminiKeyController = TextEditingController();
  bool _obscureGeminiKey = true;
  bool _isTestingGemini = false;
  String? _geminiStatus;

  // Preferências
  final _countryCodeController = TextEditingController(text: '+55');
  bool _autoCompress = true;

  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadAllSettings();
  }

  @override
  void dispose() {
    _geminiKeyController.dispose();
    _countryCodeController.dispose();
    super.dispose();
  }

  Future<void> _showAvatarOptionsSheet() async {
    if (_isUpdatingAvatar) return;
    HapticFeedback.lightImpact();

    await showExpressiveModalBottomSheet<void>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => FrostedModalShell(
        icon: Icons.photo_camera_outlined,
        title: 'Foto de Perfil',
        subtitle: 'Altere ou remova a imagem do seu perfil',
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white.withOpacity(0.20), width: 0.8),
                  ),
                  child: const Icon(Icons.photo_library_outlined, color: Colors.white, size: 19),
                ),
                title: const Text(
                  'Escolher nova foto da galeria',
                  style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'A imagem será ajustada automaticamente para o seu perfil no Chatwoot',
                  style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickAndUploadAvatar();
                },
              ),
              if (_userAvatar != null && _userAvatar!.isNotEmpty) ...[
                Divider(color: Colors.white.withOpacity(0.08), height: 8),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withOpacity(0.16),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.38), width: 0.8),
                    ),
                    child: const Icon(Icons.delete_outline_rounded, color: Color(0xFFF87171), size: 19),
                  ),
                  title: const Text(
                    'Remover foto atual',
                    style: TextStyle(color: Color(0xFFF87171), fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Voltar a exibir apenas as iniciais do seu nome',
                    style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _removeProfileAvatar();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickAndUploadAvatar() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      if (result == null || result.files.single.path == null) return;

      final originalFile = File(result.files.single.path!);
      if (!await originalFile.exists()) return;

      if (mounted) setState(() => _isUpdatingAvatar = true);

      // Otimiza e recorta em formato quadrado 512x512 JPEG para upload rápido e compatível
      File fileToUpload = originalFile;
      try {
        final rawBytes = await originalFile.readAsBytes();
        final decoded = img.decodeImage(rawBytes);
        if (decoded != null) {
          final oriented = img.bakeOrientation(decoded);
          final size = oriented.width < oriented.height ? oriented.width : oriented.height;
          final offsetX = (oriented.width - size) ~/ 2;
          final offsetY = (oriented.height - size) ~/ 2;
          final cropped = img.copyCrop(oriented, x: offsetX, y: offsetY, width: size, height: size);
          final resized = size > 512 ? img.copyResize(cropped, width: 512, height: 512) : cropped;
          final jpgBytes = img.encodeJpg(resized, quality: 88);
          final tempDir = await getTemporaryDirectory();
          final processed = File('${tempDir.path}/profile_avatar_${DateTime.now().millisecondsSinceEpoch}.jpg');
          await processed.writeAsBytes(jpgBytes);
          fileToUpload = processed;
        }
      } catch (_) {
        // Se não conseguir processar localmente, envia o arquivo original
      }

      final oldUrl = _userAvatar;
      final res = await ChatwootService.updateProfileAvatar(fileToUpload);

      if (!mounted) return;
      if (res['success'] == true) {
        final newUrl = (res['avatarUrl'] ?? '').toString().trim();
        if (oldUrl != null && oldUrl.isNotEmpty) {
          try {
            await CachedNetworkImage.evictFromCache(oldUrl);
          } catch (_) {}
        }
        if (newUrl.isNotEmpty) {
          try {
            await CachedNetworkImage.evictFromCache(newUrl);
          } catch (_) {}
          await StorageService.setUserAvatar(newUrl);
        }
        setState(() {
          if (newUrl.isNotEmpty) _userAvatar = newUrl;
          _isUpdatingAvatar = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Foto de perfil atualizada com sucesso!'),
            backgroundColor: Color(0xFF10B981),
          ),
        );
      } else {
        setState(() => _isUpdatingAvatar = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Não foi possível atualizar a foto: ${res['error'] ?? 'tente novamente'}'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isUpdatingAvatar = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao selecionar imagem: $e'),
          backgroundColor: const Color(0xFFEF4444),
        ),
      );
    }
  }

  Future<void> _removeProfileAvatar() async {
    if (mounted) setState(() => _isUpdatingAvatar = true);
    final oldUrl = _userAvatar;
    final ok = await ChatwootService.deleteProfileAvatar();
    if (!mounted) return;
    if (ok) {
      if (oldUrl != null && oldUrl.isNotEmpty) {
        try {
          await CachedNetworkImage.evictFromCache(oldUrl);
        } catch (_) {}
      }
      await StorageService.setUserAvatar('');
      setState(() {
        _userAvatar = null;
        _isUpdatingAvatar = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Foto de perfil removida.'),
          backgroundColor: Color(0xFF10B981),
        ),
      );
    } else {
      setState(() => _isUpdatingAvatar = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível remover a foto de perfil.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
    }
  }

  Future<void> _loadAllSettings() async {
    final url = await StorageService.getUrl();
    final accountId = await StorageService.getAccountId();
    final userName = await StorageService.getUserName();
    final userEmail = await StorageService.getUserEmail();
    final userAvatar = await StorageService.getUserAvatar();
    final geminiKey = await StorageService.getGeminiKey();
    final countryCode = await StorageService.getCountryCode();
    final autoCompress = await StorageService.isAutoCompress();

    final notifEnabled = await NotificationService.isEnabled();
    final notifSound = await NotificationService.isSoundEnabled();
    final notifVibrate = await NotificationService.isVibrateEnabled();
    final notifOnlyMentions = await NotificationService.isOnlyMentions();
    final batteryIgnored = await NotificationService.isBatteryOptimizationIgnored();
    final inboxFilterEnabled = await NotificationService.isInboxFilterEnabled();
    final allowedInboxIds = await NotificationService.getAllowedInboxIds();

    if (mounted) {
      setState(() {
        _url = url;
        _accountId = accountId;
        _userName = userName;
        _userEmail = userEmail;
        _userAvatar = userAvatar;
        if (geminiKey != null) _geminiKeyController.text = geminiKey;
        _countryCodeController.text = countryCode;
        _autoCompress = autoCompress;

        _notifEnabled = notifEnabled;
        _notifSound = notifSound;
        AudioFeedbackService.setSoundEnabled(notifSound);
        _notifVibrate = notifVibrate;
        _notifOnlyMentions = notifOnlyMentions;
        _batteryIgnored = batteryIgnored;
        _inboxFilterEnabled = inboxFilterEnabled;
        _allowedInboxIds = allowedInboxIds;
        _isLoading = false;
      });
      _checkServerStatus();
      _loadAvailableInboxes(accountId);
    }
  }

  Future<void> _loadAvailableInboxes(int? accountId) async {
    if (accountId == null || accountId <= 0) return;
    if (mounted) setState(() => _loadingInboxes = true);
    try {
      final list = await ChatwootService.getInboxes(accountId);
      final map = <int, String>{};
      for (final ibx in list) {
        final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id']?.toString() ?? '');
        final name = ibx['name']?.toString().trim() ?? '';
        if (id != null && id > 0 && name.isNotEmpty) {
          map[id] = name;
        }
      }
      if (map.isNotEmpty) {
        await NotificationService.saveInboxesMap(map);
      }
      if (mounted) {
        setState(() {
          _availableInboxes = list;
          _loadingInboxes = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingInboxes = false);
    }
  }

  String _getInboxFilterSummary() {
    if (!_inboxFilterEnabled) {
      return 'Todas as caixas de entrada';
    }
    if (_allowedInboxIds.isEmpty) {
      return 'Nenhuma caixa selecionada (silenciado)';
    }
    final names = <String>[];
    for (final ibx in _availableInboxes) {
      final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id']?.toString() ?? '');
      if (id != null && _allowedInboxIds.contains(id)) {
        names.add((ibx['name'] ?? 'Caixa #$id').toString());
      }
    }
    if (names.isEmpty) {
      return '${_allowedInboxIds.length} ${_allowedInboxIds.length == 1 ? 'caixa selecionada' : 'caixas selecionadas'}';
    }
    if (names.length <= 2) {
      return names.join(', ');
    }
    return '${names.take(2).join(', ')} +${names.length - 2}';
  }

  Future<void> _openInboxFilterModal() async {
    if (_availableInboxes.isEmpty && _accountId != null) {
      await _loadAvailableInboxes(_accountId);
    }
    if (!mounted) return;

    bool tempFilterEnabled = _inboxFilterEnabled;
    final Set<int> tempSelected = Set<int>.from(_allowedInboxIds);
    // Se acabou de ativar o filtro pela primeira vez e nenhuma estava marcada, pré-seleciona todas para o usuário desmarcar ou escolher
    if (!tempFilterEnabled && tempSelected.isEmpty) {
      for (final ibx in _availableInboxes) {
        final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id']?.toString() ?? '');
        if (id != null && id > 0) tempSelected.add(id);
      }
    }

    await showExpressiveModalBottomSheet<void>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => FrostedModalShell(
          icon: Icons.all_inbox_rounded,
          title: 'Notificações por Caixa',
          subtitle: 'Escolha de quais caixas deseja receber alertas',
          maxHeight: MediaQuery.of(context).size.height * 0.80,
          body: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Opção: Todas as caixas
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(!tempFilterEnabled ? 0.12 : 0.06),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.white.withOpacity(!tempFilterEnabled ? 0.28 : 0.14),
                    ),
                  ),
                  child: SwitchListTile(
                    title: const Text(
                      'Receber de todas as caixas',
                      style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Desative para escolher caixas específicas abaixo',
                      style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                    ),
                    value: !tempFilterEnabled,
                    activeColor: const Color(0xFF3A75A4),
                    activeTrackColor: const Color(0xFF255784),
                    onChanged: (allVal) {
                      setModalState(() => tempFilterEnabled = !allVal);
                    },
                  ),
                ),
                const SizedBox(height: 12),

                if (_loadingInboxes)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5)),
                  )
                else if (_availableInboxes.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Text(
                        'Nenhuma caixa de entrada encontrada para sua conta.',
                        style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 12.5),
                      ),
                    ),
                  )
                else ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6, left: 2, right: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'SUAS CAIXAS DE ENTRADA',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white.withOpacity(0.60),
                            letterSpacing: 0.5,
                          ),
                        ),
                        if (tempFilterEnabled)
                          GestureDetector(
                            onTap: () {
                              setModalState(() {
                                if (tempSelected.length == _availableInboxes.length) {
                                  tempSelected.clear();
                                } else {
                                  for (final ibx in _availableInboxes) {
                                    final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id']?.toString() ?? '');
                                    if (id != null && id > 0) tempSelected.add(id);
                                  }
                                }
                              });
                            },
                            child: Text(
                              tempSelected.length == _availableInboxes.length ? 'Desmarcar todas' : 'Marcar todas',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _availableInboxes.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (_, idx) {
                        final ibx = _availableInboxes[idx];
                        final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id']?.toString() ?? '0') ?? 0;
                        final name = (ibx['name'] ?? 'Caixa #$id').toString();
                        final channel = (ibx['channel_type'] ?? '').toString().replaceAll('Channel::', '');
                        final checked = !tempFilterEnabled || tempSelected.contains(id);

                        return Opacity(
                          opacity: tempFilterEnabled ? 1.0 : 0.55,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(checked && tempFilterEnabled ? 0.11 : 0.05),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.white.withOpacity(checked && tempFilterEnabled ? 0.24 : 0.12),
                              ),
                            ),
                            child: CheckboxListTile(
                              dense: true,
                              value: checked,
                              activeColor: const Color(0xFF3A75A4),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              title: Text(
                                name,
                                style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                              ),
                              subtitle: channel.isNotEmpty
                                  ? Text(channel, style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 10.5))
                                  : null,
                              onChanged: (val) {
                                setModalState(() {
                                  if (!tempFilterEnabled) {
                                    tempFilterEnabled = true;
                                    tempSelected
                                      ..clear()
                                      ..add(id);
                                  } else {
                                    if (val == true) {
                                      tempSelected.add(id);
                                    } else {
                                      tempSelected.remove(id);
                                    }
                                  }
                                });
                              },
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
          footer: SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF255784),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.check_rounded, size: 19),
              label: const Text('Salvar Filtro de Notificações', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
              onPressed: () async {
                await NotificationService.setInboxNotificationFilter(
                  enabled: tempFilterEnabled,
                  inboxIds: tempSelected,
                );
                if (mounted) {
                  setState(() {
                    _inboxFilterEnabled = tempFilterEnabled;
                    _allowedInboxIds = Set<int>.from(tempSelected);
                  });
                }
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Filtro atualizado: ${_getInboxFilterSummary()}'),
                      backgroundColor: const Color(0xFF10B981),
                    ),
                  );
                }
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _checkServerStatus() async {
    if (!mounted) return;
    setState(() {
      _serverStatus = 'checking';
    });
    try {
      final dio = await ApiClient.getInstance();
      final stopwatch = Stopwatch()..start();
      final response = await dio.get('/api/v1/profile');
      stopwatch.stop();
      if (!mounted) return;
      if (response.statusCode == 200) {
        if (response.data is Map) {
          final profileData = response.data as Map<String, dynamic>;
          final avatar = profileData['avatar_url']?.toString() ?? profileData['thumbnail']?.toString();
          if (avatar != null && avatar.isNotEmpty) {
            _userAvatar = avatar;
            StorageService.setUserAvatar(avatar);
          }
        }
        setState(() {
          _serverStatus = 'online';
          _serverLatencyMs = stopwatch.elapsedMilliseconds;
        });
      } else {
        setState(() {
          _serverStatus = 'offline';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _serverStatus = 'offline';
        });
      }
    }
  }

  Future<void> _showEditUrlDialog() async {
    final urlController = TextEditingController(text: _url ?? '');
    final formKey = GlobalKey<FormState>();

    final changed = await showExpressiveModalBottomSheet<bool>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => FrostedModalShell(
        icon: Icons.link_rounded,
        title: 'Alterar URL do Servidor',
        subtitle: 'Informe o endereço da sua instância Chatwoot',
        body: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: urlController,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: 'https://chatwoot.suaempresa.com',
                    hintStyle: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 13),
                    prefixIcon: const Icon(Icons.link_rounded, color: Colors.white, size: 18),
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.08),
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
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'A URL não pode ficar em branco';
                    }
                    final clean = val.trim().toLowerCase();
                    if (!clean.startsWith('http://') && !clean.startsWith('https://')) {
                      return 'A URL deve iniciar com http:// ou https://';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  'Exemplo: https://chatwoot.suaempresa.com',
                  style: TextStyle(color: Colors.white.withOpacity(0.60), fontSize: 11.5),
                ),
              ],
            ),
          ),
        ),
        footer: SizedBox(
          width: double.infinity,
          height: 46,
          child: ElevatedButton.icon(
            onPressed: () {
              if (formKey.currentState?.validate() == true) {
                Navigator.pop(ctx, true);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF255784),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text('Salvar URL', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    );

    if (changed == true) {
      var newUrl = urlController.text.trim();
      if (!newUrl.startsWith('http://') && !newUrl.startsWith('https://')) {
        newUrl = 'https://$newUrl';
      }
      if (newUrl.endsWith('/')) {
        newUrl = newUrl.substring(0, newUrl.length - 1);
      }

      await StorageService.saveUrl(newUrl);
      ApiClient.reset();

      if (mounted) {
        setState(() {
          _url = newUrl;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('URL atualizada para: $newUrl'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
        _checkServerStatus();
      }
    }
  }

  Widget _buildServerStatusBadge() {
    Color dotColor;
    String tooltipText;

    switch (_serverStatus) {
      case 'online':
        dotColor = const Color(0xFF10B981);
        tooltipText = _serverLatencyMs != null ? 'Servidor Conectado (${_serverLatencyMs}ms)' : 'Servidor Conectado';
        break;
      case 'offline':
        dotColor = const Color(0xFFEF4444);
        tooltipText = 'Servidor Offline (Toque para testar)';
        break;
      case 'checking':
      default:
        dotColor = const Color(0xFFF59E0B);
        tooltipText = 'Testando conexão...';
        break;
    }

    return Tooltip(
      message: tooltipText,
      child: InkWell(
        onTap: _checkServerStatus,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: dotColor.withOpacity(0.12),
            shape: BoxShape.circle,
            border: Border.all(color: dotColor.withOpacity(0.35), width: 1.0),
          ),
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dotColor,
              boxShadow: [
                BoxShadow(
                  color: dotColor.withOpacity(0.85),
                  blurRadius: 8,
                  spreadRadius: 2,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _testAndSaveGeminiKey() async {
    final key = _geminiKeyController.text.trim();
    if (key.isEmpty) {
      await StorageService.saveGeminiKey(null);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chave Gemini removida.'), backgroundColor: AppColors.info),
      );
      setState(() => _geminiStatus = null);
      return;
    }

    setState(() => _isTestingGemini = true);
    try {
      final model = GenerativeModel(model: 'gemini-1.5-flash', apiKey: key);
      final response = await model.generateContent([Content.text('Diga ok')]);
      if (response.text != null && response.text!.isNotEmpty) {
        await StorageService.saveGeminiKey(key);
        if (!mounted) return;
        setState(() {
          _isTestingGemini = false;
          _geminiStatus = 'Conectado e validado com sucesso! ✓';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Gemini IA configurado com sucesso!'), backgroundColor: Color(0xFF10B981)),
        );
      } else {
        throw Exception('Sem resposta');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isTestingGemini = false;
        _geminiStatus = 'Erro ao validar a chave. Verifique se está correta.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Falha ao validar a chave do Gemini.'), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _testNotification() async {
    HapticFeedback.mediumImpact();
    String sampleInbox = 'ATENDIMENTO';
    if (_availableInboxes.isNotEmpty) {
      if (_inboxFilterEnabled && _allowedInboxIds.isNotEmpty) {
        final match = _availableInboxes.where((ibx) {
          final id = ibx['id'] is int ? ibx['id'] as int : int.tryParse(ibx['id']?.toString() ?? '');
          return id != null && _allowedInboxIds.contains(id);
        });
        if (match.isNotEmpty) {
          sampleInbox = (match.first['name'] ?? sampleInbox).toString();
        }
      } else {
        sampleInbox = (_availableInboxes.first['name'] ?? sampleInbox).toString();
      }
    }
    await NotificationService.showNotification(
      id: 9999,
      title: 'Cliente Teste',
      body: 'As notificações nativas do Android estão ativas e funcionando perfeitamente! 🔔',
      inboxName: sampleInbox,
      force: true,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Notificação de teste disparada! Verifique a barra de status do celular.'),
        backgroundColor: Color(0xFF10B981),
      ),
    );
  }

  Future<void> _clearCache() async {
    final confirm = await showExpressiveDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Limpar Cache Offline?', style: TextStyle(color: Colors.white, fontSize: 16)),
        content: const Text(
          'Isso apagará o histórico em disco e imagens temporárias. Suas credenciais de login permanecerão intactas e as conversas serão recarregadas da nuvem.',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            child: const Text('Limpar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        final appDir = await getApplicationDocumentsDirectory();
        final cacheDir = Directory('${appDir.path}/chat_cache');
        if (await cacheDir.exists()) {
          await cacheDir.delete(recursive: true);
        }
        final tempDir = await getTemporaryDirectory();
        if (await tempDir.exists()) {
          await for (final file in tempDir.list()) {
            try {
              await file.delete(recursive: true);
            } catch (_) {}
          }
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cache local limpo com sucesso!'), backgroundColor: Color(0xFF10B981)),
        );
      } catch (_) {}
    }
  }

  Future<void> _handleLogout() async {
    final confirm = await showExpressiveDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Desconectar Instância?', style: TextStyle(color: Colors.white, fontSize: 16)),
        content: const Text(
          'Deseja realmente sair? As credenciais e o histórico local deste dispositivo serão removidos.',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            child: const Text('Desconectar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await StorageService.clearAll();
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const SetupScreen()),
        (route) => false,
      );
    }
  }

  Widget _buildSamsungStep(String number, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF38BDF8).withOpacity(0.2),
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  Future<void> _handleEnableInstantNotifications() async {
    HapticFeedback.lightImpact();

    // 1. Tenta a solicitação nativa do sistema
    await NotificationService.requestIgnoreBatteryOptimizations();
    await Future.delayed(const Duration(milliseconds: 800));
    bool ok = await NotificationService.isBatteryOptimizationIgnored();
    if (mounted) setState(() => _batteryIgnored = ok);

    if (ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Entrega instantânea ativada com sucesso! ✓'),
            backgroundColor: Color(0xFF10B981),
          ),
        );
      }
      return;
    }

    // Se no Samsung Galaxy / One UI o sistema não liberou o diálogo automático,
    // exibimos um guia rápido com botão para abrir direto as Configurações do App
    if (!mounted) return;
    showExpressiveModalBottomSheet<void>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.30),
      builder: (ctx) => FrostedModalShell(
        icon: Icons.bolt_rounded,
        title: 'Entrega Instantânea (Samsung)',
        subtitle: 'Libere o app da economia de bateria',
        body: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'No Samsung Galaxy (One UI), para que as mensagens cheguem sem atraso com a tela bloqueada:',
                style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
              ),
              const SizedBox(height: 12),
              _buildSamsungStep('1', 'Toque no botão abaixo para abrir as Configurações do App'),
              _buildSamsungStep('2', 'Role até a opção "Bateria"'),
              _buildSamsungStep('3', 'Selecione "Irrestrito" (Unrestricted)'),
            ],
          ),
        ),
        footer: SizedBox(
          width: double.infinity,
          height: 46,
          child: ElevatedButton.icon(
            icon: const Icon(Icons.settings_suggest_rounded, size: 19),
            label: const Text(
              'Abrir Configurações do Aplicativo',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF255784),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await NotificationService.openAppSettings();
              await Future.delayed(const Duration(seconds: 2));
              final check = await NotificationService.isBatteryOptimizationIgnored();
              if (mounted) setState(() => _batteryIgnored = check);
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Color(0xFF070C18),
        body: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }

    final initials = (_userName != null && _userName!.isNotEmpty)
        ? _userName!.trim().split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join().toUpperCase()
        : 'A';

    final topPadding = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // 1. O corpo rola por trás do cabeçalho translúcido
          ListView(
            padding: EdgeInsets.fromLTRB(14, topPadding + 80, 14, 120),
            children: [
              // 1. Card de Perfil & Instância Conectada estilo iOS Liquid Glass
              _buildFrostedCard(
                padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    GestureDetector(
                      onTap: _isUpdatingAvatar ? null : _showAvatarOptionsSheet,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.white.withOpacity(0.24),
                                  const Color(0xFF0F172A).withOpacity(0.48),
                                ],
                              ),
                              border: Border.all(color: Colors.white.withOpacity(0.35), width: 1.2),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withOpacity(0.20),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: _isUpdatingAvatar
                                ? const Center(
                                    child: SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                                    ),
                                  )
                                : (_userAvatar != null && _userAvatar!.isNotEmpty)
                                    ? CachedNetworkImage(
                                        imageUrl: _userAvatar!,
                                        fit: BoxFit.cover,
                                        placeholder: (_, __) => Center(
                                          child: Text(
                                            initials,
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                                          ),
                                        ),
                                        errorWidget: (_, __, ___) => Center(
                                          child: Text(
                                            initials,
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                                          ),
                                        ),
                                      )
                                    : Center(
                                        child: Text(
                                          initials,
                                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                                        ),
                                      ),
                          ),
                          Positioned(
                            right: -2,
                            bottom: -2,
                            child: Container(
                              width: 21,
                              height: 21,
                              decoration: BoxDecoration(
                                color: const Color(0xFF255784),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white.withOpacity(0.85), width: 1.2),
                              ),
                              child: const Icon(Icons.camera_alt_rounded, size: 11, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _userName ?? 'Atendente Chatwoot',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _userEmail ?? 'Sem e-mail cadastrado',
                            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildServerStatusBadge(),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.link_rounded, size: 14, color: Colors.white.withOpacity(0.70)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: GestureDetector(
                        onTap: _showEditUrlDialog,
                        child: Text(
                          _url ?? 'Não configurado',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500, decoration: TextDecoration.underline),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: _showEditUrlDialog,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white.withOpacity(0.25), width: 0.8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.edit_rounded, size: 11, color: Colors.white),
                            SizedBox(width: 4),
                            Text('Alterar', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                    if (_accountId != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.white.withOpacity(0.20)),
                        ),
                        child: Text(
                          'Conta #$_accountId',
                          style: const TextStyle(fontSize: 10.5, color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 2. Seção: Notificações
          _buildSectionHeader('NOTIFICAÇÕES DO SISTEMA', Icons.notifications_rounded),
          _buildFrostedCard(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Ativar Notificações', style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                  subtitle: const Text('Receba alertas de novas mensagens no Android', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                  value: _notifEnabled,
                  activeColor: const Color(0xFF3A75A4),
activeTrackColor: const Color(0xFF255784),
                  onChanged: (val) async {
                    setState(() => _notifEnabled = val);
                    await NotificationService.setEnabled(val);
                    if (val) await NotificationService.initialize();
                  },
                ),
                Divider(color: Colors.white.withOpacity(0.10), height: 1),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  title: const Row(
                    children: [
                      Text('Entrega Instantânea (Sem Atraso)', style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                      SizedBox(width: 6),
                      Icon(Icons.bolt_rounded, size: 16, color: Color(0xFFF59E0B)),
                    ],
                  ),
                  subtitle: Text(
                    _batteryIgnored
                        ? 'Otimização de bateria desativada. As mensagens chegam instantaneamente mesmo em repouso profundo.'
                        : 'Desative a economia de bateria do Android para receber mensagens em tempo real (como no WhatsApp).',
                    style: TextStyle(
                      color: _batteryIgnored ? const Color(0xFF10B981) : const Color(0xFF94A3B8),
                      fontSize: 11,
                    ),
                  ),
                  trailing: _batteryIgnored
                      ? const Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 22)
                      : ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFF59E0B).withOpacity(0.22),
                            foregroundColor: const Color(0xFFF59E0B),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: BorderSide(color: const Color(0xFFF59E0B).withOpacity(0.50), width: 1.0),
                            ),
                          ),
                          onPressed: _handleEnableInstantNotifications,
                          child: const Text('Ativar', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                        ),
                ),
                Divider(color: Colors.white.withOpacity(0.10), height: 1),
                SwitchListTile(
                  title: const Text('Som de Alerta e Efeitos', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                  subtitle: const Text('Toque exclusivo do Chatwoot e sons de envio/recebimento no chat', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                  value: _notifSound,
                  activeColor: const Color(0xFF3A75A4),
activeTrackColor: const Color(0xFF255784),
                  onChanged: _notifEnabled
                      ? (val) async {
                          setState(() => _notifSound = val);
                          AudioFeedbackService.setSoundEnabled(val);
                          await NotificationService.setSoundEnabled(val);
                        }
                      : null,
                ),
                Divider(color: Colors.white.withOpacity(0.10), height: 1),
                SwitchListTile(
                  title: const Text('Vibração', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                  subtitle: const Text('Vibrar o aparelho na chegada de atendimento', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                  value: _notifVibrate,
                  activeColor: const Color(0xFF3A75A4),
activeTrackColor: const Color(0xFF255784),
                  onChanged: _notifEnabled
                      ? (val) async {
                          setState(() => _notifVibrate = val);
                          await NotificationService.setVibrateEnabled(val);
                        }
                      : null,
                ),
                Divider(color: Colors.white.withOpacity(0.10), height: 1),
                SwitchListTile(
                  title: const Text('Apenas Menções (@)', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                  subtitle: const Text('Notificar apenas quando outro agente me marcar', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                  value: _notifOnlyMentions,
                  activeColor: const Color(0xFF3A75A4),
activeTrackColor: const Color(0xFF255784),
                  onChanged: _notifEnabled
                      ? (val) async {
                          setState(() => _notifOnlyMentions = val);
                          await NotificationService.setOnlyMentions(val);
                        }
                      : null,
                ),
                Divider(color: Colors.white.withOpacity(0.10), height: 1),
                ListTile(
                  enabled: _notifEnabled,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                  leading: Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white.withOpacity(0.20), width: 0.8),
                    ),
                    child: const Icon(Icons.all_inbox_rounded, color: Colors.white, size: 18),
                  ),
                  title: const Text(
                    'Filtrar por Caixa de Entrada',
                    style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    _getInboxFilterSummary(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _inboxFilterEnabled ? Colors.white.withOpacity(0.85) : const Color(0xFF94A3B8),
                      fontSize: 11.5,
                      fontWeight: _inboxFilterEnabled ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                  onTap: _notifEnabled ? _openInboxFilterModal : null,
                ),
                Divider(color: Colors.white.withOpacity(0.10), height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      const Text(
                        'Testar entrega de notificações:',
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                      ),
                      const Spacer(),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.send_rounded, size: 13, color: Colors.white),
                        label: const Text('Testar', style: TextStyle(fontSize: 11.5, color: Colors.white, fontWeight: FontWeight.w600)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white.withOpacity(0.12),
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(color: Colors.white.withOpacity(0.25), width: 0.8),
                          ),
                        ),
                        onPressed: _testNotification,
                      ),
                    ],
                  ),
                ),
                Divider(color: Colors.white.withOpacity(0.10), height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      const Icon(Icons.cloud_done_rounded, size: 16, color: Color(0xFF10B981)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Firebase Push (FCM)',
                          style: TextStyle(color: Color(0xFF10B981), fontSize: 11.5, fontWeight: FontWeight.bold),
                        ),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.sync_rounded, size: 13, color: Colors.white),
                        label: const Text('Sincronizar', style: TextStyle(fontSize: 11, color: Colors.white)),
                        style: TextButton.styleFrom(
                          backgroundColor: Colors.white.withOpacity(0.10),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () async {
                          final fcm = await NotificationService.getFcmToken();
                          if (fcm != null && fcm.isNotEmpty) {
                            final ok = await NotificationService.registerFcmTokenInChatwoot(fcm);
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(ok
                                    ? 'Token FCM registrado com sucesso no Chatwoot!'
                                    : 'Não foi possível registrar o token no Chatwoot. Verifique sua conexão e login.'),
                                backgroundColor: ok ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                              ),
                            );
                          } else {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Token FCM ainda não gerado pelo Firebase.'),
                                backgroundColor: Color(0xFFEF4444),
                              ),
                            );
                          }
                        },
                      ),
                      const SizedBox(width: 6),
                      TextButton.icon(
                        icon: Icon(Icons.copy_rounded, size: 12, color: Colors.white.withOpacity(0.85)),
                        label: Text('Copiar', style: TextStyle(fontSize: 11, color: Colors.white.withOpacity(0.85))),
                        style: TextButton.styleFrom(
                          backgroundColor: Colors.white.withOpacity(0.08),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () async {
                          final token = await NotificationService.getFcmToken();
                          if (token != null) {
                            await Clipboard.setData(ClipboardData(text: token));
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Token FCM copiado!'), backgroundColor: Color(0xFF10B981)),
                            );
                          } else {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Token FCM gerado na inicialização.'), backgroundColor: Color(0xFF38BDF8)),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 3. Seção: Google Gemini (IA)
          _buildSectionHeader('ASSISTENTE INTELIGENTE (GOOGLE GEMINI)', Icons.auto_awesome_rounded),
          _buildFrostedCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Chave de API do Gemini (AI Studio):',
                  style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white.withOpacity(0.18)),
                  ),
                  child: TextField(
                    controller: _geminiKeyController,
                    obscureText: _obscureGeminiKey,
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    decoration: InputDecoration(
                      hintText: 'Cole sua API Key (AIzaSy...)',
                      hintStyle: TextStyle(color: Colors.white.withOpacity(0.40), fontSize: 12),
                      prefixIcon: Icon(Icons.key_rounded, size: 18, color: Colors.white.withOpacity(0.60)),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscureGeminiKey ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                          size: 18,
                          color: Colors.white.withOpacity(0.60),
                        ),
                        onPressed: () => setState(() => _obscureGeminiKey = !_obscureGeminiKey),
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _geminiStatus ?? 'Permite gerar sugestões de respostas nas conversas.',
                        style: TextStyle(
                          fontSize: 11,
                          color: _geminiStatus != null && _geminiStatus!.contains('sucesso')
                              ? const Color(0xFF10B981)
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _isTestingGemini ? null : _testAndSaveGeminiKey,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white.withOpacity(0.18),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: Colors.white.withOpacity(0.35), width: 1.0),
                        ),
                      ),
                      child: _isTestingGemini
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('Salvar Chave', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 4. Seção: Preferências de Envio e Mídia
          _buildSectionHeader('PREFERÊNCIAS DE ATENDIMENTO E MÍDIA', Icons.tune_rounded),
          _buildFrostedCard(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Código de País Padrão', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                            SizedBox(height: 2),
                            Text('Adicionado automaticamente a telefones sem DDD internacional', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 70,
                        height: 36,
                        child: TextField(
                          controller: _countryCodeController,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          decoration: InputDecoration(
                            contentPadding: EdgeInsets.zero,
                            filled: true,
                            fillColor: Colors.white.withOpacity(0.08),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: Colors.white.withOpacity(0.18))),
                            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: Colors.white.withOpacity(0.18))),
                          ),
                          onChanged: (val) => StorageService.setCountryCode(val),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(color: Colors.white.withOpacity(0.10), height: 1),
                SwitchListTile(
                  title: const Text('Compactação Automática de Mídia', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                  subtitle: const Text('Reduz o tamanho de fotos (JPEG 78%) e vídeos (MP4) para envio rápido', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                  value: _autoCompress,
                  activeColor: const Color(0xFF3A75A4),
activeTrackColor: const Color(0xFF255784),
                  onChanged: (val) async {
                    setState(() => _autoCompress = val);
                    await StorageService.setAutoCompress(val);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 5. Seção: Armazenamento e Limpeza de Cache
          _buildSectionHeader('ARMAZENAMENTO & CACHE OFFLINE', Icons.storage_rounded),
          _buildFrostedCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Cache Offline de Conversas e Mídias', style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                      SizedBox(height: 2),
                      Text('Histórico armazenado localmente para consulta sem internet', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  icon: const Icon(Icons.delete_outline_rounded, size: 14),
                  label: const Text('Limpar', style: TextStyle(fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white.withOpacity(0.10),
                    foregroundColor: const Color(0xFFEF4444),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    side: BorderSide(color: const Color(0xFFEF4444).withOpacity(0.5), width: 0.8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _clearCache,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 6. Seção: Sobre o Aplicativo
          _buildSectionHeader('SOBRE O APLICATIVO', Icons.info_outline_rounded),
          _buildFrostedCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.asset(
                    'assets/images/logo.png',
                    width: 46,
                    height: 46,
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Chatwoot Helper Mobile',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Versão 1.0.0 • Compatível com Chatwoot v3 / v4',
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                      ),
                      const SizedBox(height: 4),
                      GestureDetector(
                        onTap: () async {
                          try {
                            final uri = Uri.parse('https://github.com/ricardopimentel/ChatwootExtensao');
                            await launchUrl(uri, mode: LaunchMode.externalApplication);
                          } catch (_) {}
                        },
                        child: const Row(
                          children: [
                            Icon(Icons.code_rounded, size: 12, color: Colors.white70),
                            SizedBox(width: 4),
                            Text('Repositório no GitHub', style: TextStyle(color: Colors.white70, fontSize: 11, decoration: TextDecoration.underline)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // 7. Botão Desconectar (Logout)
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: ElevatedButton.icon(
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text('Desconectar desta Instância'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFEF4444).withOpacity(0.15),
                  foregroundColor: const Color(0xFFEF4444),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: const Color(0xFFEF4444).withOpacity(0.40), width: 1.0),
                  ),
                ),
                onPressed: _handleLogout,
              ),
            ),
          ),
          const SizedBox(height: 120), // Espaço extra para não ficar oculto atrás da barra de navegação flutuante
        ],
      ),

      // 2. Cabeçalho Glassmorphic Translúcido Flutuante idêntico à tela de Conversas
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              padding: EdgeInsets.only(top: topPadding + 8, bottom: 12),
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
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text(
                  'Ajustes',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  ),
);
  }

  Widget _buildFrostedCard({required Widget child, EdgeInsetsGeometry? padding}) {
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
            border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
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

  Widget _buildSectionHeader(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, bottom: 8, top: 4),
      child: Row(
        children: [
          Icon(icon, size: 13, color: Colors.white.withOpacity(0.60)),
          const SizedBox(width: 6),
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white.withOpacity(0.55),
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

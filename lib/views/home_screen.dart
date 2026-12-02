import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/motion/expressive_motion.dart';
import '../core/services/mass_sender_bridge.dart';
import '../core/services/notification_service.dart';
import '../core/services/share_intent_service.dart';
import '../core/storage/conversations_cache_service.dart';
import '../core/storage/storage_service.dart';
import '../models/contact.dart';
import '../models/conversation.dart';
import '../services/chatwoot_service.dart';
import '../services/reminder_service.dart';
import 'chats/chat_detail_screen.dart';
import 'chats/chats_list_screen.dart';
import 'reminders/reminders_screen.dart';
import 'mass_sender/mass_sender_screen.dart';
import 'settings/settings_screen.dart';
import 'share/share_target_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _initShareIntentListener();
    _initNotificationListener();
    MassSenderBridge.switchTabRequestNotifier.addListener(_onTabSwitchRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      NotificationService.initialize().catchError((_) {});
      ReminderService.getCachedReminders().then((_) {
        ReminderService.syncReminders(silent: true);
      }).catchError((_) {});
    });
  }

  @override
  void dispose() {
    MassSenderBridge.switchTabRequestNotifier.removeListener(_onTabSwitchRequest);
    super.dispose();
  }

  void _onTabSwitchRequest() {
    final target = MassSenderBridge.switchTabRequestNotifier.value;
    if (target != null && target >= 0 && target < _pages.length && mounted) {
      setState(() => _currentIndex = target);
      MassSenderBridge.switchTabRequestNotifier.value = null;
    }
  }

  void _initNotificationListener() {
    NotificationService.listenToOpenConversation((conversationId) {
      if (!mounted) return;
      _openConversationById(conversationId);
    });

    NotificationService.listenToOpenContact((contactId) {
      if (!mounted) return;
      _openConversationByContactId(contactId);
    });

    NotificationService.listenToOpenTab((tabIndex) {
      if (!mounted) return;
      if (tabIndex >= 0 && tabIndex < _pages.length) {
        setState(() => _currentIndex = tabIndex);
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initialConvId = await NotificationService.getInitialConversationId();
      if (mounted && initialConvId != null && initialConvId > 0) {
        _openConversationById(initialConvId);
        return;
      }
      final initialContactId = await NotificationService.getInitialContactId();
      if (mounted && initialContactId != null && initialContactId > 0) {
        _openConversationByContactId(initialContactId);
        return;
      }
      final initialTab = await NotificationService.getInitialTab();
      if (mounted && initialTab != null && initialTab >= 0 && initialTab < _pages.length) {
        setState(() => _currentIndex = initialTab);
      }
    });
  }

  Future<void> _openConversationByContactId(int contactId) async {
    if (!mounted) return;
    try {
      final accountId = await StorageService.getAccountId();
      if (accountId == null || accountId <= 0) return;
      final convs = await ChatwootService.getContactConversations(
        accountId: accountId,
        contactId: contactId,
      );
      if (convs.isNotEmpty && mounted) {
        final active = convs.where((c) => c.status == 'open' || c.status == 'pending').toList();
        final targetConv = active.isNotEmpty ? active.first : convs.first;
        Navigator.push(
          context,
          ExpressivePageRoute(
            builder: (_) => ChatDetailScreen(conversation: targetConv),
          ),
        );
      } else if (mounted) {
        // Se não tiver conversa ainda, leva para a aba Lembretes
        setState(() => _currentIndex = 1);
      }
    } catch (_) {}
  }

  Future<void> _openConversationById(int conversationId) async {
    if (!mounted) return;
    try {
      // 1. Tenta recuperar do cache local
      Conversation? targetConv = await ConversationsCacheService.getConversationById(conversationId);

      // 2. Se não estiver no cache, busca na API do Chatwoot
      if (targetConv == null) {
        final accountId = await StorageService.getAccountId();
        if (accountId != null && accountId > 0) {
          targetConv = await ChatwootService.getConversationById(
            accountId: accountId,
            conversationId: conversationId,
          );
        }
      }

      // 3. Fallback: cria conversa temporária para abrir a tela imediatamente sem tela em branco
      if (targetConv == null) {
        final accountId = await StorageService.getAccountId() ?? 1;
        final inboxId = await StorageService.getInboxId() ?? 1;
        targetConv = Conversation(
          id: conversationId,
          accountId: accountId,
          inboxId: inboxId,
          status: 'open',
          contact: Contact(
            id: conversationId,
            name: 'Atendimento #$conversationId',
          ),
          lastActivityAt: DateTime.now(),
        );
      }

      if (!mounted) return;
      Navigator.push(
        context,
        ExpressivePageRoute(
          builder: (_) => ChatDetailScreen(conversation: targetConv!),
        ),
      );
    } catch (_) {}
  }

  void _initShareIntentListener() {
    ShareIntentService.initialize((items) {
      if (!mounted || items.isEmpty) return;
      _openShareTarget(items);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initialMedia = await ShareIntentService.getInitialSharedMedia();
      if (mounted && initialMedia.isNotEmpty) {
        _openShareTarget(initialMedia);
      }
    });
  }

  void _openShareTarget(List<SharedMediaItem> items) {
    ShareTargetScreen.show(context, items);
  }

  final List<Widget> _pages = const [
    ChatsListScreen(),
    RemindersScreen(),
    MassSenderScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1120),
      extendBody: true, // Permite que a lista de conversas deslize por trás da pílula flutuante
      body: Stack(
        children: [
          // Glow azul sutil no topo da página inicial (igual ao design da extensão)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 140,
            child: IgnorePointer(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0.0, -1.0),
                    radius: 1.2,
                    colors: [
                      Color(0x991E40AF),
                      Color(0x440284C7),
                      Color(0x000B1120),
                    ],
                    stops: [0.0, 0.45, 1.0],
                  ),
                ),
              ),
            ),
          ),
          IndexedStack(
            index: _currentIndex,
            children: _pages,
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(32),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: Container(
                height: 64,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withOpacity(0.18),
                      Colors.white.withOpacity(0.06),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(
                    color: Colors.white.withOpacity(0.24),
                    width: 1.0,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.20),
                      blurRadius: 18,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final itemWidth = constraints.maxWidth / 4;
                    const pillWidth = 52.0;
                    const pillHeight = 32.0;
                    const pillTop = 8.0;

                    return Stack(
                      children: [
                        // Pílula com física orgânica de mola M3 Expressive (visual original intacto)
                        AnimatedPositioned(
                          duration: ExpressiveSprings.defaultSpatialDuration,
                          curve: ExpressiveSprings.defaultSpatial,
                          left: (_currentIndex * itemWidth) + ((itemWidth - pillWidth) / 2),
                          top: pillTop,
                          width: pillWidth,
                          height: pillHeight,
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Color(0x4D255784),
                                  Color(0x733A75A4),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: const Color(0x9938BDF8),
                                width: 1.0,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF255784).withOpacity(0.35),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                          ),
                        ),

                        // Linha dos itens de navegação (com física de empurrar vizinhos)
                        ExpressiveButtonGroup(
                          child: Row(
                            children: [
                              _buildNavPillItem(
                                index: 0,
                                icon: Icons.chat_bubble_outline_rounded,
                                activeIcon: Icons.chat_bubble_rounded,
                                label: 'Chats',
                              ),
                              _buildNavPillItem(
                                index: 1,
                                icon: Icons.access_time_rounded,
                                activeIcon: Icons.alarm_rounded,
                                label: 'Lembretes',
                              ),
                              _buildNavPillItem(
                                index: 2,
                                icon: Icons.send_time_extension_outlined,
                                activeIcon: Icons.send_time_extension_rounded,
                                label: 'Disparos',
                              ),
                              _buildNavPillItem(
                                index: 3,
                                icon: Icons.settings_outlined,
                                activeIcon: Icons.settings_rounded,
                                label: 'Ajustes',
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavPillItem({
    required int index,
    required IconData icon,
    required IconData activeIcon,
    required String label,
    int? badgeCount,
  }) {
    final isSelected = _currentIndex == index;

    return Expanded(
      child: ExpressiveGroupItem(
        index: index,
        pushDistance: 6.0,
        pressedScaleX: 1.07,
        pressedScaleY: 0.94,
        onTap: () {
          if (_currentIndex != index) {
            setState(() => _currentIndex = index);
          }
        },
        child: Container(
          color: Colors.transparent,
          height: 64,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                height: 32,
                alignment: Alignment.center,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    AnimatedScale(
                      scale: isSelected ? 1.08 : 1.0,
                      duration: ExpressiveSprings.fastSpatialDuration,
                      curve: ExpressiveSprings.fastSpatial,
                      child: Icon(
                        isSelected ? activeIcon : icon,
                        size: 22,
                        color: isSelected ? const Color(0xFF38BDF8) : Colors.white,
                      ),
                    ),
                    if (badgeCount != null && badgeCount > 0)
                      Positioned(
                        top: -4,
                        right: -10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF38BDF8),
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF38BDF8).withOpacity(0.40),
                                blurRadius: 4,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: Text(
                            badgeCount > 99 ? '99+' : '$badgeCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? const Color(0xFF38BDF8) : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

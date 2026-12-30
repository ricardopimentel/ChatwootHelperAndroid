import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import '../core/motion/expressive_motion.dart';
import '../core/services/home_search_bridge.dart';
import '../core/services/mass_sender_bridge.dart';
import '../core/services/notification_service.dart';
import '../core/services/share_intent_service.dart';
import '../core/storage/conversations_cache_service.dart';
import '../core/storage/storage_service.dart';
import '../core/theme/app_liquid_glass.dart';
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
    final screenW = MediaQuery.of(context).size.width;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    const double searchBtnSize = 56.0;
    const double horizontalMargin = 14.0;
    const double gapBetweenBarAndSearch = 10.0;

    // Largura e alinhamento FIXOS em todas as 4 abas (evita a barra pular/esticar ao trocar de tela)
    final double tabBarWidth =
        (screenW - (horizontalMargin * 2) - searchBtnSize - gapBetweenBarAndSearch).clamp(236.0, 304.0);
    const Alignment tabBarAlignment = Alignment.bottomLeft;
    const EdgeInsets tabBarMargin = EdgeInsets.only(left: horizontalMargin, bottom: 12);

    final ValueNotifier<bool> activeSearchNotifier =
        _currentIndex == 0 ? HomeSearchBridge.chatsSearchOpen : HomeSearchBridge.remindersSearchOpen;

    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: Stack(
        children: [
          // Glow azul sutil estilo iOS 26 no topo do fundo preto OLED
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 170,
            child: IgnorePointer(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0.0, -1.1),
                    radius: 1.25,
                    colors: [
                      Color(0x52255784),
                      Color(0x1C3A75A4),
                      Color(0x00000000),
                    ],
                    stops: [0.0, 0.48, 1.0],
                  ),
                ),
              ),
            ),
          ),

          RepaintBoundary(
            child: IndexedStack(
              index: _currentIndex,
              children: _pages,
            ),
          ),

          // ScrollEdge inferior suave: gradiente puro (blur: 0 evita BackdropFilter extra a 120Hz)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: bottomInset + 96,
            child: const LiquidGlassScrollEdge(
              edge: LiquidGlassEdge.bottom,
              color: Color(0xE8000000),
              blur: 0.0,
              style: LiquidGlassScrollEdgeStyle.soft,
            ),
          ),

          // Barra de navegação oficial LiquidGlassTabBar estilo iOS 26
          // (pressionar e arrastar a pílula líquida entre as abas com lupa e mola)
          ValueListenableBuilder<bool>(
            valueListenable: AppLiquidGlass.refractionEnabled,
            builder: (context, refractionOn, _) {
              final tabBar = LiquidGlassTabBar(
                selectedIndex: _currentIndex,
                onChanged: (idx) {
                  if (_currentIndex != idx) {
                    setState(() => _currentIndex = idx);
                  }
                },
                width: tabBarWidth,
                height: 62,
                margin: tabBarMargin,
                alignment: tabBarAlignment,
                style: LiquidGlassStyle(
                  shape: const LiquidGlassShape.roundedRectangle(cornerRadius: 31),
                  specular: refractionOn ? AppLiquidGlass.crystalSpecular : AppLiquidGlass.frostedUniformRim,
                  glow: refractionOn ? AppLiquidGlass.crystalGlow : null,
                  color: refractionOn ? const Color(0x80181D27) : const Color(0x8A161C26),
                  saturation: 1.18,
                  // Liquid Glass cristalino (blur: 0 evita passe extra de BackdropFilter em toda tela a 120Hz)
                  blur: refractionOn ? 0.0 : 14.0,
                  refractionIndex: 1.22,
                  refractionWidth: 16.0,
                  magnification: 1.04,
                  dispersion: 1.5,
                  shadow: const LiquidGlassShadow(
                    blur: 10,
                    opacity: 0.22,
                    offset: Offset(0, 4),
                    insideGlass: false,
                  ),
                  liteGlass: !refractionOn,
                ),
                itemStyle: const LiquidGlassTabItemStyle(
                  selectedColor: Color(0xFF6BA5D4),
                  unselectedColor: Colors.white,
                  iconSize: 22,
                  underGlassIconSize: 25,
                  labelFontSize: 10.5,
                  underGlassLabelFontSize: 10.5,
                  iconLabelGap: 2,
                  selectedFontWeight: FontWeight.w700,
                  unselectedFontWeight: FontWeight.w500,
                ),
                pillStyle: LiquidGlassTabPillStyle(
                  mode: refractionOn
                      ? LiquidGlassPillMode.impellerOnly
                      : LiquidGlassPillMode.none,
                  animated: true,
                  color: const Color(0x32FFFFFF),
                  refractionIndex: 1.22,
                  refractionWidth: 12.0,
                  magnification: 1.06,
                  dispersion: 1.5,
                  growHeight: 10.0,
                  growWidth: 12.0,
                ),
                items: const [
                  LiquidGlassTabBarItem(
                    icon: Icons.chat_bubble_outline_rounded,
                    selectedIcon: Icons.chat_bubble_rounded,
                    label: 'Chats',
                  ),
                  LiquidGlassTabBarItem(
                    icon: Icons.access_time_rounded,
                    selectedIcon: Icons.alarm_rounded,
                    label: 'Lembretes',
                  ),
                  LiquidGlassTabBarItem(
                    icon: Icons.send_time_extension_outlined,
                    selectedIcon: Icons.send_time_extension_rounded,
                    label: 'Disparos',
                  ),
                  LiquidGlassTabBarItem(
                    icon: Icons.settings_outlined,
                    selectedIcon: Icons.settings_rounded,
                    label: 'Ajustes',
                  ),
                ],
              );

              if (!refractionOn) {
                return Positioned(
                  left: 0,
                  right: 0,
                  bottom: bottomInset + 12,
                  child: Align(
                    alignment: Alignment(tabBarAlignment.x, 0),
                    child: Padding(
                      padding: EdgeInsets.only(left: tabBarMargin.left, right: tabBarMargin.right),
                      child: tabBar,
                    ),
                  ),
                );
              }

              return tabBar;
            },
          ),

          // Bolha contextual flutuante fixa à direita em todas as 4 abas:
          // 0 (Chats) -> Buscar conversas | 1 (Lembretes) -> Buscar lembretes
          // 2 (Disparos) -> Importar CSV ou + Contato Manual (conforme pílula do topo)
          // 3 (Ajustes) -> Alternar tema Liquid/Frosted Glass
          Positioned(
            right: horizontalMargin,
            bottom: bottomInset + 15,
            child: ValueListenableBuilder<bool>(
              valueListenable: AppLiquidGlass.refractionEnabled,
              builder: (context, refractionOn, _) {
                return ValueListenableBuilder<int>(
                  valueListenable: HomeSearchBridge.massSenderInputMode,
                  builder: (context, massSenderMode, _) {
                    return ValueListenableBuilder<bool>(
                      valueListenable: activeSearchNotifier,
                      builder: (context, isSearchOpen, _) {
                        IconData actionIcon;
                        Color iconColor = Colors.white;
                        bool isHighlighted = false;
                        VoidCallback onActionTap;

                        if (_currentIndex == 0 || _currentIndex == 1) {
                          actionIcon = isSearchOpen ? Icons.close_rounded : Icons.search_rounded;
                          isHighlighted = isSearchOpen;
                          iconColor = isSearchOpen ? const Color(0xFF6BA5D4) : Colors.white;
                          onActionTap = () {
                            HapticFeedback.lightImpact();
                            HomeSearchBridge.requestToggleForTab(_currentIndex);
                          };
                        } else if (_currentIndex == 2) {
                          final isManual = massSenderMode == 1;
                          actionIcon = isManual ? Icons.person_add_alt_1_rounded : Icons.upload_file_rounded;
                          onActionTap = () {
                            HapticFeedback.lightImpact();
                            HomeSearchBridge.requestMassSenderPrimaryAction();
                          };
                        } else {
                          actionIcon = refractionOn ? Icons.water_drop_rounded : Icons.blur_on_rounded;
                          isHighlighted = refractionOn;
                          iconColor = refractionOn ? const Color(0xFF6BA5D4) : Colors.white;
                          onActionTap = () {
                            HapticFeedback.selectionClick();
                            AppLiquidGlass.setRefractionEnabled(!refractionOn);
                          };
                        }

                        return LiquidGlassTabBarAction(
                          icon: actionIcon,
                          size: searchBtnSize,
                          foregroundColor: iconColor,
                          onTap: onActionTap,
                          style: LiquidGlassStyle(
                            shape: const LiquidGlassShape.roundedRectangle(cornerRadius: 28),
                            specular: refractionOn ? AppLiquidGlass.crystalSpecular : AppLiquidGlass.frostedUniformRim,
                            glow: refractionOn ? AppLiquidGlass.crystalGlow : null,
                            color: isHighlighted
                                ? const Color(0x78255784)
                                : (refractionOn ? const Color(0x6E1B1F28) : const Color(0x8A161C26)),
                            saturation: 1.15,
                            blur: refractionOn ? 0.0 : 14.0,
                            refractionIndex: 1.18,
                            refractionWidth: 12.0,
                            magnification: 1.04,
                            dispersion: 1.2,
                            shadow: const LiquidGlassShadow(
                              blur: 10,
                              opacity: 0.22,
                              offset: Offset(0, 4),
                              insideGlass: false,
                            ),
                            liteGlass: !refractionOn,
                          ),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

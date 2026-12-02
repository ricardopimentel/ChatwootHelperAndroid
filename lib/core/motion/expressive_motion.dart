import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

/// Curva baseada em simulação real de mola (`SpringSimulation`) do Flutter.
///
/// Use [ExpressiveSprings.fastSpatial], [ExpressiveSprings.defaultSpatial] e
/// [ExpressiveSprings.slowSpatial] apenas em propriedades espaciais (escala,
/// posição, rotação). Para opacidade, cores, blur ou alturas que não aceitam
/// overshoot, use [ExpressiveSprings.defaultEffects] ou [ExpressiveSprings.safeSpatial].
class ExpressiveSpringCurve extends Curve {
  final SpringSimulation _simulation;
  final double _durationSeconds;
  final bool clampOutput;

  ExpressiveSpringCurve({
    required double stiffness,
    required double dampingRatio,
    double mass = 1.0,
    double durationSeconds = 0.62,
    this.clampOutput = false,
  })  : _durationSeconds = durationSeconds,
        _simulation = SpringSimulation(
          SpringDescription.withDampingRatio(
            mass: mass,
            stiffness: stiffness,
            ratio: dampingRatio,
          ),
          0.0,
          1.0,
          0.0,
        );

  @override
  double transformInternal(double t) {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    final val = _simulation.x(t * _durationSeconds);
    return clampOutput ? val.clamp(0.0, 1.0) : val;
  }
}

/// Presets de molas Material 3 Expressive com overshoot elástico e orgânico.
class ExpressiveSprings {
  ExpressiveSprings._();

  // --- Spatial Springs (com overshoot real e perceptível para movimento/escala) ---

  /// Mola rápida: botões, chips, ícones e microinterações com quique ágil.
  static final Curve fastSpatial = ExpressiveSpringCurve(
    stiffness: 780,
    dampingRatio: 0.58,
    durationSeconds: 0.50,
  );
  static const Duration fastSpatialDuration = Duration(milliseconds: 440);

  /// Mola padrão: menus flutuantes, popups, dialogs, pílula de navegação.
  static final Curve defaultSpatial = ExpressiveSpringCurve(
    stiffness: 420,
    dampingRatio: 0.58,
    durationSeconds: 0.66,
  );
  static const Duration defaultSpatialDuration = Duration(milliseconds: 540);

  /// Mola ampla: bottom sheets que sobem de baixo com quique elástico orgânico.
  static final Curve slowSpatial = ExpressiveSpringCurve(
    stiffness: 290,
    dampingRatio: 0.58,
    durationSeconds: 0.76,
  );
  static const Duration slowSpatialDuration = Duration(milliseconds: 620);

  /// Mola espacial segura (sem overshoot) para widgets como AnimatedSize.
  static final Curve safeSpatial = ExpressiveSpringCurve(
    stiffness: 440,
    dampingRatio: 0.94,
    durationSeconds: 0.48,
    clampOutput: true,
  );

  // --- Effects Springs (amortecimento crítico, sem overshoot) ---

  /// Para opacidade, cores, bordas e backdrop.
  static final Curve defaultEffects = ExpressiveSpringCurve(
    stiffness: 1100,
    dampingRatio: 1.0,
    durationSeconds: 0.34,
    clampOutput: true,
  );
  static const Duration defaultEffectsDuration = Duration(milliseconds: 250);

  /// Molas físicas reais para animações interativas (drag-to-dismiss, press, neighbor push).
  static final SpringDescription interactiveSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 380,
    ratio: 0.56,
  );

  static final SpringDescription pressSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 650,
    ratio: 0.52,
  );

  static final SpringDescription neighborSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 480,
    ratio: 0.52,
  );
}

/// Escopo que permite ao cabeçalho de `FrostedModalShell` (e outros sheets)
/// arrastar o modal para baixo com retorno elástico em mola física.
class ExpressiveSheetDragScope extends InheritedWidget {
  final ValueChanged<DragUpdateDetails> onDragUpdate;
  final ValueChanged<DragEndDetails> onDragEnd;

  const ExpressiveSheetDragScope({
    super.key,
    required this.onDragUpdate,
    required this.onDragEnd,
    required super.child,
  });

  static ExpressiveSheetDragScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ExpressiveSheetDragScope>();
  }

  @override
  bool updateShouldNotify(covariant ExpressiveSheetDragScope oldWidget) => false;
}

/// Abre um Modal Bottom Sheet com física Material 3 Expressive real:
/// - Subida de baixo com quique orgânico de mola (overshoot vertical perceptível)
/// - Extensão de base oculta para não abrir fresta durante o quique para cima
/// - Remove top padding do MediaQuery (como o showModalBottomSheet nativo)
/// - Arraste pelo cabeçalho/alça com retorno elástico em mola
Future<T?> showExpressiveModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? barrierColor,
  bool isDismissible = true,
  bool isScrollControlled = true,
  bool enableDrag = true,
  bool haptic = true,
}) {
  if (haptic) {
    HapticFeedback.selectionClick();
  }
  return Navigator.of(context, rootNavigator: false).push<T>(
    _ExpressiveBottomSheetRoute<T>(
      builder: builder,
      barrierColor: barrierColor ?? Colors.black.withOpacity(0.30),
      barrierDismissible: isDismissible,
      enableDrag: enableDrag,
    ),
  );
}

class _ExpressiveBottomSheetRoute<T> extends PopupRoute<T> {
  final WidgetBuilder builder;
  final Color _barrierColor;
  final bool _barrierDismissible;
  final bool enableDrag;

  _ExpressiveBottomSheetRoute({
    required this.builder,
    required Color barrierColor,
    required bool barrierDismissible,
    required this.enableDrag,
  })  : _barrierColor = barrierColor,
        _barrierDismissible = barrierDismissible;

  @override
  Color? get barrierColor => _barrierColor;

  @override
  bool get barrierDismissible => _barrierDismissible;

  @override
  String? get barrierLabel => 'Fechar modal';

  @override
  Duration get transitionDuration => ExpressiveSprings.slowSpatialDuration;

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 240);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _ExpressiveBottomSheetHost(
      animation: animation,
      enableDrag: enableDrag && _barrierDismissible,
      onDismiss: () {
        if (navigator?.canPop() ?? false) {
          navigator!.pop();
        }
      },
      child: builder(context),
    );
  }
}

class _ExpressiveBottomSheetHost extends StatefulWidget {
  final Animation<double> animation;
  final bool enableDrag;
  final VoidCallback onDismiss;
  final Widget child;

  const _ExpressiveBottomSheetHost({
    required this.animation,
    required this.enableDrag,
    required this.onDismiss,
    required this.child,
  });

  @override
  State<_ExpressiveBottomSheetHost> createState() => _ExpressiveBottomSheetHostState();
}

class _ExpressiveBottomSheetHostState extends State<_ExpressiveBottomSheetHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _dragController;
  double _dragOffset = 0.0;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _dragController = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (mounted) {
          setState(() => _dragOffset = _dragController.value);
        }
      });
  }

  @override
  void dispose() {
    _dragController.dispose();
    super.dispose();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!widget.enableDrag || _dismissing) return;
    _dragController.stop();
    final next = _dragOffset + details.delta.dy;
    setState(() {
      if (next < 0) {
        // Resistência elástica (rubber-banding) ao puxar para cima
        _dragOffset = next * 0.25;
      } else {
        _dragOffset = next;
      }
    });
  }

  void _handleDragEnd(DragEndDetails details) {
    if (!widget.enableDrag || _dismissing) return;
    final velocity = details.primaryVelocity ?? 0.0;
    final screenH = MediaQuery.of(context).size.height;

    if (velocity > 620 || _dragOffset > screenH * 0.18) {
      _dismissing = true;
      HapticFeedback.selectionClick();
      widget.onDismiss();
      return;
    }

    // Retorno elástico em mola real para 0 (com quique perceptível)
    final sim = SpringSimulation(
      ExpressiveSprings.interactiveSpring,
      _dragOffset,
      0.0,
      velocity,
    );
    _dragController.animateWith(sim);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    // Remove o padding superior (status bar) exatamente como o showModalBottomSheet nativo
    // para impedir que ListViews dentro do modal ganhem um vão vazio no topo.
    final content = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: ExpressiveSheetDragScope(
        onDragUpdate: _handleDragUpdate,
        onDragEnd: _handleDragEnd,
        child: Material(
          type: MaterialType.transparency,
          child: widget.child,
        ),
      ),
    );

    if (reduceMotion) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: content,
      );
    }

    return AnimatedBuilder(
      animation: widget.animation,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Extensão inferior oculta para cobrir o espaço abaixo da tela durante o quique para cima
          Positioned(
            left: 0,
            right: 0,
            bottom: -72,
            height: 76,
            child: IgnorePointer(
              child: Container(
                color: const Color(0xFF182230).withOpacity(0.92),
              ),
            ),
          ),
          content,
        ],
      ),
      builder: (context, child) {
        final isReversing = widget.animation.status == AnimationStatus.reverse;
        final rawT = widget.animation.value;

        final spatialT = isReversing
            ? Curves.easeInCubic.transform(rawT)
            : ExpressiveSprings.slowSpatial.transform(rawT);
        final fadeT = isReversing
            ? Curves.easeIn.transform(rawT)
            : ExpressiveSprings.defaultEffects.transform(rawT);

        // Movimento vertical REAL com quique de mola (permite dy negativo no overshoot!)
        // Limitamos o overshoot visual a ~5% da altura para ficar elástico e elegante
        final slideFraction = (1.0 - spatialT).clamp(-0.055, 1.0);

        return Align(
          alignment: Alignment.bottomCenter,
          child: FractionalTranslation(
            translation: Offset(0, slideFraction),
            child: Transform.translate(
              offset: Offset(0, _dragOffset),
              child: Opacity(
                opacity: fadeT.clamp(0.0, 1.0),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Abre um Dialog central com física Material 3 Expressive (escala elástica +
/// elevação suave + fade amortecido).
Future<T?> showExpressiveDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String barrierLabel = 'Fechar diálogo',
  bool haptic = true,
}) {
  if (haptic) {
    HapticFeedback.selectionClick();
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor: barrierColor ?? Colors.black.withOpacity(0.40),
    transitionDuration: ExpressiveSprings.defaultSpatialDuration,
    pageBuilder: (ctx, anim1, anim2) => builder(ctx),
    transitionBuilder: (ctx, anim, secondaryAnim, child) {
      if (MediaQuery.disableAnimationsOf(ctx)) {
        return child;
      }
      final isReversing = anim.status == AnimationStatus.reverse;
      final spatial = isReversing
          ? Curves.easeInCubic.transform(anim.value)
          : ExpressiveSprings.defaultSpatial.transform(anim.value);
      final fade = isReversing
          ? Curves.easeIn.transform(anim.value)
          : ExpressiveSprings.defaultEffects.transform(anim.value);

      final scale = 0.80 + (0.20 * spatial);
      final dy = (1.0 - spatial) * 26.0;

      return Opacity(
        opacity: fade.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, dy),
          child: Transform.scale(
            scale: scale,
            child: child,
          ),
        ),
      );
    },
  );
}

/// Abre um menu flutuante ancorado (ex.: menu `⋮` do chat) que nasce do ponto
/// de origem com quique elástico Material 3 Expressive.
Future<T?> showExpressiveAnchoredMenu<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Alignment alignment = Alignment.topRight,
  EdgeInsets? margin,
  Color? barrierColor,
  String barrierLabel = 'Menu de opções',
  bool haptic = true,
}) {
  if (haptic) {
    HapticFeedback.selectionClick();
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: barrierColor ?? Colors.black.withOpacity(0.28),
    transitionDuration: ExpressiveSprings.defaultSpatialDuration,
    pageBuilder: (ctx, anim1, anim2) {
      return SafeArea(
        child: Align(
          alignment: alignment,
          child: Padding(
            padding: margin ?? const EdgeInsets.only(top: 48, right: 12),
            child: builder(ctx),
          ),
        ),
      );
    },
    transitionBuilder: (ctx, anim, secondaryAnim, child) {
      if (MediaQuery.disableAnimationsOf(ctx)) {
        return child;
      }
      final isReversing = anim.status == AnimationStatus.reverse;
      final spatial = isReversing
          ? Curves.easeInCubic.transform(anim.value)
          : ExpressiveSprings.defaultSpatial.transform(anim.value);
      final fade = isReversing
          ? Curves.easeIn.transform(anim.value)
          : ExpressiveSprings.defaultEffects.transform(anim.value);

      final scale = 0.66 + (0.34 * spatial);

      return Opacity(
        opacity: fade.clamp(0.0, 1.0),
        child: Transform.scale(
          scale: scale,
          alignment: alignment,
          child: child,
        ),
      );
    },
  );
}

/// Grupo de botões lado a lado com física de **empurrar vizinhos** estilo
/// Material 3 Expressive: ao pressionar qualquer [ExpressiveGroupItem] dentro
/// do grupo, o botão pressionado reage com mola e desloca suavemente os botões
/// vizinhos da esquerda e da direita, que voltam quicando organicamente ao soltar.
class ExpressiveButtonGroup extends StatefulWidget {
  final Widget child;

  const ExpressiveButtonGroup({
    super.key,
    required this.child,
  });

  @override
  State<ExpressiveButtonGroup> createState() => _ExpressiveButtonGroupState();
}

class _ExpressiveButtonGroupState extends State<ExpressiveButtonGroup> {
  final ValueNotifier<int?> _pressedIndex = ValueNotifier<int?>(null);
  Timer? _releaseTimer;

  void _setPressed(int index) {
    _releaseTimer?.cancel();
    _pressedIndex.value = index;
  }

  void _release(int index, {Duration minHold = const Duration(milliseconds: 110)}) {
    _releaseTimer?.cancel();
    _releaseTimer = Timer(minHold, () {
      if (mounted && _pressedIndex.value == index) {
        _pressedIndex.value = null;
      }
    });
  }

  @override
  void dispose() {
    _releaseTimer?.cancel();
    _pressedIndex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ExpressiveButtonGroupScope(
      pressedIndex: _pressedIndex,
      onPress: _setPressed,
      onRelease: _release,
      child: widget.child,
    );
  }
}

class _ExpressiveButtonGroupScope extends InheritedWidget {
  final ValueNotifier<int?> pressedIndex;
  final void Function(int index) onPress;
  final void Function(int index, {Duration minHold}) onRelease;

  const _ExpressiveButtonGroupScope({
    required this.pressedIndex,
    required this.onPress,
    required this.onRelease,
    required super.child,
  });

  static _ExpressiveButtonGroupScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_ExpressiveButtonGroupScope>();
  }

  @override
  bool updateShouldNotify(covariant _ExpressiveButtonGroupScope oldWidget) => false;
}

/// Item dentro de um [ExpressiveButtonGroup].
/// Mantém 100% da forma visual original do [child], aplicando física de mola
/// no próprio botão e empurrando suavemente os vizinhos laterais.
class ExpressiveGroupItem extends StatefulWidget {
  final int index;
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pushDistance;
  final double pressedScaleX;
  final double pressedScaleY;
  final bool enableHaptic;
  final HitTestBehavior behavior;

  const ExpressiveGroupItem({
    super.key,
    required this.index,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pushDistance = 7.0,
    this.pressedScaleX = 1.07,
    this.pressedScaleY = 0.94,
    this.enableHaptic = true,
    this.behavior = HitTestBehavior.opaque,
  });

  @override
  State<ExpressiveGroupItem> createState() => _ExpressiveGroupItemState();
}

class _ExpressiveGroupItemState extends State<ExpressiveGroupItem>
    with TickerProviderStateMixin {
  late final AnimationController _offsetXController;
  late final AnimationController _scaleXController;
  late final AnimationController _scaleYController;
  _ExpressiveButtonGroupScope? _scope;

  @override
  void initState() {
    super.initState();
    _offsetXController = AnimationController.unbounded(vsync: this, value: 0.0);
    _scaleXController = AnimationController.unbounded(vsync: this, value: 1.0);
    _scaleYController = AnimationController.unbounded(vsync: this, value: 1.0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextScope = _ExpressiveButtonGroupScope.maybeOf(context);
    if (_scope != nextScope) {
      _scope?.pressedIndex.removeListener(_onGroupStateChanged);
      _scope = nextScope;
      _scope?.pressedIndex.addListener(_onGroupStateChanged);
    }
  }

  @override
  void dispose() {
    _scope?.pressedIndex.removeListener(_onGroupStateChanged);
    _offsetXController.dispose();
    _scaleXController.dispose();
    _scaleYController.dispose();
    super.dispose();
  }

  void _springTo(AnimationController ctrl, double target, SpringDescription spring) {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      ctrl.value = target;
      return;
    }
    ctrl.animateWith(SpringSimulation(spring, ctrl.value, target, 0.0));
  }

  void _onGroupStateChanged() {
    if (!mounted) return;
    final pressed = _scope?.pressedIndex.value;
    if (pressed == null) {
      _springTo(_offsetXController, 0.0, ExpressiveSprings.neighborSpring);
      _springTo(_scaleXController, 1.0, ExpressiveSprings.pressSpring);
      _springTo(_scaleYController, 1.0, ExpressiveSprings.pressSpring);
      return;
    }

    if (pressed == widget.index) {
      _springTo(_offsetXController, 0.0, ExpressiveSprings.neighborSpring);
      _springTo(_scaleXController, widget.pressedScaleX, ExpressiveSprings.pressSpring);
      _springTo(_scaleYController, widget.pressedScaleY, ExpressiveSprings.pressSpring);
    } else {
      final diff = widget.index - pressed;
      final absDiff = diff.abs();
      // Vizinho imediato se move pushDistance; 2º vizinho ~45%; 3º vizinho ~20%
      final factor = absDiff == 1 ? 1.0 : (absDiff == 2 ? 0.45 : 0.20);
      final targetDx = (diff > 0 ? 1.0 : -1.0) * widget.pushDistance * factor;
      _springTo(_offsetXController, targetDx, ExpressiveSprings.neighborSpring);
      _springTo(_scaleXController, 0.97, ExpressiveSprings.neighborSpring);
      _springTo(_scaleYController, 1.0, ExpressiveSprings.neighborSpring);
    }
  }

  void _handlePressDown() {
    if (_scope != null) {
      _scope!.onPress(widget.index);
    } else {
      _springTo(_scaleXController, widget.pressedScaleX, ExpressiveSprings.pressSpring);
      _springTo(_scaleYController, widget.pressedScaleY, ExpressiveSprings.pressSpring);
    }
  }

  void _handlePressRelease({Duration minHold = const Duration(milliseconds: 110)}) {
    if (_scope != null) {
      _scope!.onRelease(widget.index, minHold: minHold);
    } else {
      Future.delayed(minHold, () {
        if (!mounted) return;
        _springTo(_scaleXController, 1.0, ExpressiveSprings.pressSpring);
        _springTo(_scaleYController, 1.0, ExpressiveSprings.pressSpring);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: interactive ? (_) => _handlePressDown() : null,
      onTapUp: interactive ? (_) => _handlePressRelease() : null,
      onTapCancel: () => _handlePressRelease(minHold: Duration.zero),
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.enableHaptic) {
                HapticFeedback.selectionClick();
              }
              _handlePressDown();
              _handlePressRelease();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              _handlePressRelease(minHold: Duration.zero);
              widget.onLongPress!();
            },
      child: AnimatedBuilder(
        animation: Listenable.merge([
          _offsetXController,
          _scaleXController,
          _scaleYController,
        ]),
        child: widget.child,
        builder: (context, child) {
          return Transform.translate(
            offset: Offset(_offsetXController.value, 0),
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.diagonal3Values(
                _scaleXController.value,
                _scaleYController.value,
                1.0,
              ),
              child: child,
            ),
          );
        },
      ),
    );
  }
}

/// Wrapper interativo avulso que dá resposta física real de mola ao pressionar e soltar.
class ExpressivePressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final bool enableHaptic;
  final HitTestBehavior behavior;

  const ExpressivePressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.90,
    this.enableHaptic = false,
    this.behavior = HitTestBehavior.opaque,
  });

  @override
  State<ExpressivePressable> createState() => _ExpressivePressableState();
}

class _ExpressivePressableState extends State<ExpressivePressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this, value: 1.0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = target;
      return;
    }
    final sim = SpringSimulation(
      ExpressiveSprings.pressSpring,
      _controller.value,
      target,
      0.0,
    );
    _controller.animateWith(sim);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: (widget.onTap != null || widget.onLongPress != null)
          ? (_) => _animateTo(widget.pressedScale)
          : null,
      onTapUp: (widget.onTap != null || widget.onLongPress != null)
          ? (_) => _animateTo(1.0)
          : null,
      onTapCancel: () => _animateTo(1.0),
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.enableHaptic) {
                HapticFeedback.selectionClick();
              }
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              _animateTo(1.0);
              widget.onLongPress!();
            },
      child: AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (context, child) {
          return Transform.scale(
            scale: _controller.value,
            child: child,
          );
        },
      ),
    );
  }
}

/// Revelação escalonada (stagger) com física espacial para itens de menus e popups.
class ExpressiveStaggerItem extends StatefulWidget {
  final int index;
  final Widget child;
  final Duration stepDelay;
  final double slideOffsetY;

  const ExpressiveStaggerItem({
    super.key,
    required this.index,
    required this.child,
    this.stepDelay = const Duration(milliseconds: 35),
    this.slideOffsetY = 16.0,
  });

  @override
  State<ExpressiveStaggerItem> createState() => _ExpressiveStaggerItemState();
}

class _ExpressiveStaggerItemState extends State<ExpressiveStaggerItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: ExpressiveSprings.defaultSpatialDuration,
    );
    final delayMs = (widget.index.clamp(0, 10)) * widget.stepDelay.inMilliseconds;
    if (delayMs == 0) {
      _controller.forward();
    } else {
      Future.delayed(Duration(milliseconds: delayMs), () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final spatial = ExpressiveSprings.defaultSpatial.transform(_controller.value);
        final fade = ExpressiveSprings.defaultEffects.transform(_controller.value);
        return Opacity(
          opacity: fade.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1.0 - spatial) * widget.slideOffsetY),
            child: child,
          ),
        );
      },
    );
  }
}

/// Transição de página orgânica estilo Material 3 Expressive:
/// deslize lateral espacial suave + leve paralaxe na tela anterior.
class ExpressivePageRoute<T> extends PageRouteBuilder<T> {
  ExpressivePageRoute({
    required WidgetBuilder builder,
    super.settings,
  }) : super(
          transitionDuration: const Duration(milliseconds: 420),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          pageBuilder: (context, animation, secondaryAnimation) => builder(context),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (MediaQuery.disableAnimationsOf(context)) {
              return child;
            }
            final isReversing = animation.status == AnimationStatus.reverse;
            final primaryCurve = isReversing
                ? Curves.easeInCubic
                : ExpressiveSprings.safeSpatial;

            final slideIn = Tween<Offset>(
              begin: const Offset(1.0, 0.0),
              end: Offset.zero,
            ).animate(CurvedAnimation(parent: animation, curve: primaryCurve));

            final scaleIn = Tween<double>(
              begin: 0.985,
              end: 1.0,
            ).animate(CurvedAnimation(parent: animation, curve: primaryCurve));

            final secondarySlide = Tween<Offset>(
              begin: Offset.zero,
              end: const Offset(-0.20, 0.0),
            ).animate(CurvedAnimation(
              parent: secondaryAnimation,
              curve: ExpressiveSprings.safeSpatial,
            ));

            return SlideTransition(
              position: secondarySlide,
              child: SlideTransition(
                position: slideIn,
                child: ScaleTransition(
                  scale: scaleIn,
                  child: child,
                ),
              ),
            );
          },
        );
}

import 'package:flutter/material.dart';
import '../core/motion/expressive_motion.dart';

/// Controla a visibilidade da pílula de filtros (Em Progresso / Minhas / etc.)
/// conforme a direção da rolagem, sem chamar `setState` na tela inteira (120 FPS).
class ScrollHeaderVisibilityController {
  final ValueNotifier<bool> visible = ValueNotifier<bool>(true);
  final ValueNotifier<bool> isScrolled = ValueNotifier<bool>(false);

  double _lastOffset = 0.0;
  double _accumDelta = 0.0;

  /// Atualiza visibilidade a partir do [ScrollController].
  /// Passe [forceVisible] = `true` quando a busca estiver aberta.
  void handleScroll(ScrollController controller, {bool forceVisible = false}) {
    if (!controller.hasClients) return;
    final pos = controller.position;
    final offset = pos.pixels.clamp(0.0, pos.maxScrollExtent);

    final scrolled = offset > 20.0;
    if (scrolled != isScrolled.value) {
      isScrolled.value = scrolled;
    }

    if (forceVisible || offset <= 16.0) {
      if (!visible.value) visible.value = true;
      _accumDelta = 0.0;
      _lastOffset = offset;
      return;
    }

    final delta = offset - _lastOffset;
    _lastOffset = offset;

    if (delta.abs() < 0.5) return;

    if ((delta > 0 && _accumDelta < 0) || (delta < 0 && _accumDelta > 0)) {
      _accumDelta = 0.0;
    }
    _accumDelta += delta;

    // Deslizando a tela para cima (rolando para baixo): encolhe a pílula após 18px
    if (_accumDelta > 18.0 && offset > 40.0) {
      if (visible.value) visible.value = false;
      _accumDelta = 0.0;
    } else if (_accumDelta < -12.0) {
      // Voltando: expande a pílula novamente após 12px
      if (!visible.value) visible.value = true;
      _accumDelta = 0.0;
    }
  }

  void show() {
    if (!visible.value) visible.value = true;
    _accumDelta = 0.0;
  }

  void dispose() {
    visible.dispose();
    isScrolled.dispose();
  }
}

/// Fade OLED superior (preto opaco atrás do título fixo, dissolvendo suavemente abaixo)
/// sem `BackdropFilter` extra (zero custo GPU) e evitando texto sobreposto atrás do título.
class PinnedHeaderTopFade extends StatelessWidget {
  final ScrollHeaderVisibilityController? controller;
  final double expandedHeight;
  final double collapsedHeight;

  const PinnedHeaderTopFade({
    super.key,
    this.controller,
    required this.expandedHeight,
    required this.collapsedHeight,
  });

  Widget _buildGradient(double height) {
    return IgnorePointer(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        curve: ExpressiveSprings.safeSpatial,
        height: height,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF000000),
              Color(0xF5000000),
              Color(0xD8000000),
              Color(0x00000000),
            ],
            stops: [0.0, 0.56, 0.78, 1.0],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = controller;
    if (ctrl == null) {
      return _buildGradient(expandedHeight);
    }
    return ValueListenableBuilder<bool>(
      valueListenable: ctrl.visible,
      builder: (_, isVisible, __) => _buildGradient(isVisible ? expandedHeight : collapsedHeight),
    );
  }
}

/// Animação orgânica da pílula de seleção (ex: Em Progresso / Minhas / Concluídas)
/// ficando pequena até sumir ao rolar para cima, e voltando com mola ao rolar de volta.
/// Não usa `Opacity` para preservar a refração Liquid Glass intacta a 120 FPS.
class CollapsibleFilterPill extends StatelessWidget {
  final ScrollHeaderVisibilityController controller;
  final Widget child;

  const CollapsibleFilterPill({
    super.key,
    required this.controller,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: controller.visible,
      builder: (context, isVisible, staticChild) {
        return ClipRect(
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 280),
            curve: ExpressiveSprings.safeSpatial,
            alignment: Alignment.topCenter,
            heightFactor: isVisible ? 1.0 : 0.0,
            child: IgnorePointer(
              ignoring: !isVisible,
              child: AnimatedScale(
                duration: const Duration(milliseconds: 280),
                curve: isVisible ? ExpressiveSprings.fastSpatial : Curves.easeInCubic,
                scale: isVisible ? 1.0 : 0.0,
                alignment: Alignment.topCenter,
                child: staticChild,
              ),
            ),
          ),
        );
      },
      child: child,
    );
  }
}

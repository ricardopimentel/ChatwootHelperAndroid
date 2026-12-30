import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import '../core/theme/app_liquid_glass.dart';

/// Item exibido dentro do [LiquidSegmentedControl].
class LiquidSegmentItem {
  final String label;
  const LiquidSegmentItem({required this.label});
}

/// Segmented Control estilo iOS 26 com:
/// - Cor azul de destaque fiel aos balões de fala (`#255784` → `#3A75A4`).
/// - Deslize com o dedo entre as abas (efeito arrastar + lupa Liquid Glass viva via `LiquidGlassMotionPill`).
/// - Rolagem elástica com física de mola real (`SpringSimulation`) ao tocar ou soltar.
/// - Suporte automático a rolagem horizontal quando houver muitos segmentos (> 3).
class LiquidSegmentedControl extends StatefulWidget {
  final List<LiquidSegmentItem> items;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final double height;
  final List<Color> activeGradient;

  const LiquidSegmentedControl({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onChanged,
    this.height = 38.0,
    this.activeGradient = const [Color(0xFF255784), Color(0xFF3A75A4)],
  });

  @override
  State<LiquidSegmentedControl> createState() => _LiquidSegmentedControlState();
}

class _LiquidSegmentedControlState extends State<LiquidSegmentedControl>
    with SingleTickerProviderStateMixin {
  late final AnimationController _posController;
  final ScrollController _horizontalScroll = ScrollController();

  bool _isDragging = false;
  bool _isGliding = false;
  double _dragIndex = 0.0;
  int _lastHapticIndex = 0;

  static const SpringDescription _slideSpring = SpringDescription(
    mass: 1.0,
    stiffness: 340.0,
    damping: 26.0,
  );

  @override
  void initState() {
    super.initState();
    final safeIdx = widget.selectedIndex.clamp(0, math.max(0, widget.items.length - 1)).toDouble();
    _dragIndex = safeIdx;
    _lastHapticIndex = safeIdx.round();
    _posController = AnimationController.unbounded(
      vsync: this,
      value: safeIdx,
    );
  }

  @override
  void didUpdateWidget(covariant LiquidSegmentedControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    final maxIdx = math.max(0, widget.items.length - 1);
    final target = widget.selectedIndex.clamp(0, maxIdx).toDouble();

    if (!_isDragging) {
      if ((_posController.value - target).abs() > 0.001) {
        _animateToIndex(target, withLensPulse: oldWidget.selectedIndex != widget.selectedIndex);
      } else if (oldWidget.items.length != widget.items.length) {
        _posController.value = target;
      }
      _dragIndex = target;
      _lastHapticIndex = target.round();
    }
  }

  @override
  void dispose() {
    _posController.dispose();
    _horizontalScroll.dispose();
    super.dispose();
  }

  void _animateToIndex(double target, {double velocity = 0.0, bool withLensPulse = false}) {
    final simulation = SpringSimulation(_slideSpring, _posController.value, target, velocity);
    if (withLensPulse) {
      setState(() => _isGliding = true);
    }
    _posController.animateWith(simulation).whenCompleteOrCancel(() {
      if (mounted && _isGliding && !_isDragging) {
        setState(() => _isGliding = false);
      }
    });
  }

  void _selectIndex(int idx) {
    final maxIdx = math.max(0, widget.items.length - 1);
    final clamped = idx.clamp(0, maxIdx);
    HapticFeedback.selectionClick();
    if (clamped != widget.selectedIndex) {
      widget.onChanged(clamped);
    }
    _animateToIndex(clamped.toDouble(), withLensPulse: true);
  }

  double _xToFloatIndex(double localX, double trackWidth, int count) {
    if (count <= 1 || trackWidth <= 0) return 0.0;
    final segW = trackWidth / count;
    // Mapeia o centro do dedo para o índice contínuo [0 .. count-1] com elástico leve nas bordas
    final raw = (localX - segW / 2) / segW;
    if (raw < 0) return raw * 0.18;
    if (raw > count - 1) return (count - 1) + (raw - (count - 1)) * 0.18;
    return raw;
  }

  void _handleDragStart(double localX, double trackWidth, int count) {
    _posController.stop();
    final mapped = _xToFloatIndex(localX, trackWidth, count);
    HapticFeedback.lightImpact();
    setState(() {
      _isDragging = true;
      _isGliding = false;
      _dragIndex = mapped;
      _posController.value = mapped;
      _lastHapticIndex = mapped.round().clamp(0, count - 1);
    });
  }

  void _handleDragUpdate(double localX, double trackWidth, int count) {
    final mapped = _xToFloatIndex(localX, trackWidth, count);
    final nearest = mapped.round().clamp(0, count - 1);
    if (nearest != _lastHapticIndex) {
      _lastHapticIndex = nearest;
      HapticFeedback.selectionClick();
    }
    setState(() {
      _dragIndex = mapped;
      _posController.value = mapped;
    });
  }

  void _handleDragEnd(double velocityPxPerSec, double trackWidth, int count) {
    final segW = count > 0 ? trackWidth / count : 1.0;
    final velIdx = segW > 0 ? (velocityPxPerSec / segW) : 0.0;
    // Considera a inércia do arremesso ao escolher a aba de destino
    final projected = (_dragIndex + velIdx * 0.06).round().clamp(0, count - 1);

    setState(() {
      _isDragging = false;
      _isGliding = false;
      _dragIndex = projected.toDouble();
    });

    if (projected != widget.selectedIndex) {
      HapticFeedback.selectionClick();
      widget.onChanged(projected);
    }
    _animateToIndex(projected.toDouble(), velocity: velIdx.clamp(-14.0, 14.0));
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    if (count == 0) return const SizedBox.shrink();

    const double pad = 3.0;
    final double innerH = widget.height - (pad * 2);

    return ValueListenableBuilder<bool>(
      valueListenable: AppLiquidGlass.refractionEnabled,
      builder: (context, refractionOn, _) {
        return SizedBox(
          height: widget.height,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final availW = constraints.maxWidth.isFinite ? constraints.maxWidth : 320.0;
              final bool needsScroll = count > 3;
              final double totalInnerW = needsScroll
                  ? math.max(availW - pad * 2, count * 108.0)
                  : (availW - pad * 2);
              final double segW = totalInnerW / count;
              final bool lensActive = _isDragging || _isGliding;

              Widget trackBody = SizedBox(
                width: totalInnerW,
                height: innerH,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) {
                    final tapped = (details.localPosition.dx / segW).floor().clamp(0, count - 1);
                    _selectIndex(tapped);
                  },
                  onHorizontalDragStart: needsScroll ? null : (d) => _handleDragStart(d.localPosition.dx, totalInnerW, count),
                  onHorizontalDragUpdate: needsScroll ? null : (d) => _handleDragUpdate(d.localPosition.dx, totalInnerW, count),
                  onHorizontalDragEnd: needsScroll ? null : (d) => _handleDragEnd(d.primaryVelocity ?? 0.0, totalInnerW, count),
                  onHorizontalDragCancel: needsScroll ? null : () => _handleDragEnd(0.0, totalInnerW, count),
                  onLongPressStart: (d) => _handleDragStart(d.localPosition.dx, totalInnerW, count),
                  onLongPressMoveUpdate: (d) => _handleDragUpdate(d.localPosition.dx, totalInnerW, count),
                  onLongPressEnd: (d) => _handleDragEnd(d.velocity.pixelsPerSecond.dx, totalInnerW, count),
                  child: AnimatedBuilder(
                    animation: _posController,
                    builder: (context, _) {
                      final double currentIdx = _posController.value.clamp(-0.22, (count - 1) + 0.22);
                      final double pillCenterX = (currentIdx * segW) + (segW / 2);
                      final double pillLeft = (pillCenterX - segW / 2).clamp(-6.0, totalInnerW - segW + 6.0);

                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // 1. Pílula azul deslizante (mesmo gradiente dos balões de fala)
                          Positioned(
                            left: pillLeft,
                            top: 0,
                            width: segW,
                            height: innerH,
                            child: AnimatedOpacity(
                              duration: const Duration(milliseconds: 140),
                              opacity: (_isDragging && refractionOn) ? 0.42 : 1.0,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: widget.activeGradient,
                                  ),
                                  borderRadius: BorderRadius.circular(innerH / 2),
                                  border: Border.all(
                                    color: Colors.white.withOpacity(0.20),
                                    width: 0.7,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: widget.activeGradient.first.withOpacity(0.45),
                                      blurRadius: 10,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          // 2. Rótulos das abas com realce contínuo conforme a pílula desliza
                          Row(
                            children: List.generate(count, (i) {
                              final proximity = (1.0 - (currentIdx - i).abs()).clamp(0.0, 1.0);
                              final textColor = Color.lerp(
                                Colors.white.withOpacity(0.68),
                                Colors.white,
                                proximity,
                              )!;
                              return SizedBox(
                                width: segW,
                                height: innerH,
                                child: Center(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    child: Text(
                                      widget.items[i].label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: proximity > 0.5 ? FontWeight.w700 : FontWeight.w500,
                                        color: textColor,
                                        letterSpacing: -0.1,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),

                          // 3. Lente viva LiquidGlassMotionPill durante o arraste/deslize
                          // Excluída do batch para refratar corretamente o texto e a cápsula abaixo.
                          if (refractionOn)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: LiquidGlassBatch.exclude(
                                  child: LiquidGlassMotionPill(
                                    center: Offset(pillCenterX, innerH / 2),
                                    active: lensActive,
                                    restSize: Size(segW, innerH),
                                    activeSize: Size(segW + 10, innerH + 8),
                                    style: LiquidGlassStyle(
                                      shape: LiquidGlassShape.roundedRectangle(
                                        cornerRadius: (innerH + 8) / 2,
                                      ),
                                      specular: AppLiquidGlass.crystalSpecular,
                                      glow: AppLiquidGlass.crystalGlow,
                                      color: const Color(0x30255784),
                                      saturation: 1.18,
                                      blur: 0.6,
                                      refractionIndex: 1.24,
                                      refractionWidth: 12.0,
                                      magnification: 1.08,
                                      dispersion: 1.6,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              );

              if (needsScroll) {
                trackBody = SingleChildScrollView(
                  controller: _horizontalScroll,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: trackBody,
                );
              }

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // Cápsula externa Liquid Glass
                  Positioned.fill(
                    child: AppLiquidGlass.pill(
                      cornerRadius: widget.height / 2,
                      blur: 0.0,
                      color: const Color(0x38181D27),
                      withShadow: false,
                      child: const SizedBox.expand(),
                    ),
                  ),
                  // Conteúdo deslizante com overflow livre para a lente Liquid Glass expandir sem corte
                  Padding(
                    padding: const EdgeInsets.all(pad),
                    child: trackBody,
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

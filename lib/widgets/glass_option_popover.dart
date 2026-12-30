import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import '../core/motion/expressive_motion.dart';
import '../core/theme/app_liquid_glass.dart';

class GlassPopoverOption<T> {
  final T value;
  final String label;
  final IconData? icon;
  final Color? dotColor;

  const GlassPopoverOption({
    required this.value,
    required this.label,
    this.icon,
    this.dotColor,
  });
}

/// Abre um menu flutuante compacto estilo iOS 26 em vidro fosco com bordas especulares,
/// ancorado exatamente ao widget acionador (substitui o `DropdownButton` nativo do Android).
Future<T?> showGlassOptionPopover<T>({
  required BuildContext context,
  required GlobalKey anchorKey,
  required List<GlassPopoverOption<T>> options,
  required T? selectedValue,
  double minWidth = 190,
  double maxWidth = 260,
}) {
  HapticFeedback.selectionClick();

  final media = MediaQuery.of(context);
  final screenSize = media.size;
  Rect anchorRect = Rect.fromLTWH(screenSize.width - 210, media.padding.top + 80, 180, 36);

  final renderObj = anchorKey.currentContext?.findRenderObject();
  if (renderObj is RenderBox && renderObj.hasSize) {
    final topLeft = renderObj.localToGlobal(Offset.zero);
    anchorRect = topLeft & renderObj.size;
  }

  final menuW = math.max(minWidth, math.min(maxWidth, anchorRect.width + 44));
  final double left = (anchorRect.right - menuW).clamp(14.0, screenSize.width - menuW - 14.0);
  final double estimatedH = (options.length * 46.0 + 14.0).clamp(60.0, 280.0);
  final bool openAbove = (anchorRect.bottom + 8 + estimatedH) > (screenSize.height - media.padding.bottom - 16);
  final double top = openAbove
      ? (anchorRect.top - estimatedH - 8).clamp(media.padding.top + 12, screenSize.height - estimatedH - 12)
      : (anchorRect.bottom + 8).clamp(media.padding.top + 12, screenSize.height - estimatedH - 12);

  final Alignment scaleOrigin = openAbove ? Alignment.bottomRight : Alignment.topRight;

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Selecionar opção',
    barrierColor: Colors.black.withOpacity(0.22),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (ctx, _, __) {
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            width: menuW,
            child: Material(
              type: MaterialType.transparency,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ValueListenableBuilder<bool>(
                  valueListenable: AppLiquidGlass.refractionEnabled,
                  builder: (_, refractionOn, __) {
                    final listContent = SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (int i = 0; i < options.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: 1,
                                thickness: 0.6,
                                indent: 14,
                                endIndent: 14,
                                color: Colors.white.withOpacity(0.09),
                              ),
                            _GlassPopoverRow<T>(
                              option: options[i],
                              isSelected: options[i].value == selectedValue,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                Navigator.pop(ctx, options[i].value);
                              },
                            ),
                          ],
                        ],
                      ),
                    );

                    if (!refractionOn) {
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 16.0, sigmaY: 16.0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xCC141923),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: Colors.white.withOpacity(0.18),
                                width: 0.9,
                              ),
                            ),
                            child: listContent,
                          ),
                        ),
                      );
                    }

                    return LiquidGlassLens(
                      style: LiquidGlassStyle(
                        shape: const LiquidGlassShape.roundedRectangle(cornerRadius: 18),
                        specular: AppLiquidGlass.modalRimSpecular,
                        glow: AppLiquidGlass.modalRimGlow,
                        refractionIndex: 1.24,
                        refractionWidth: 16.0,
                        magnification: 1.03,
                        dispersion: 1.6,
                        blur: 9.0,
                        color: const Color(0xBA141923),
                        shadow: const LiquidGlassShadow(
                          blur: 18.0,
                          opacity: 0.32,
                          offset: Offset(0, 6),
                          insideGlass: false,
                        ),
                        liteGlass: false,
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: listContent,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (ctx, anim, _, child) {
      if (MediaQuery.disableAnimationsOf(ctx)) return child;
      final isReversing = anim.status == AnimationStatus.reverse;
      final spatial = isReversing
          ? Curves.easeInCubic.transform(anim.value)
          : ExpressiveSprings.fastSpatial.transform(anim.value);
      final fade = isReversing
          ? Curves.easeIn.transform(anim.value)
          : Curves.easeOut.transform(anim.value);

      return Opacity(
        opacity: fade.clamp(0.0, 1.0),
        child: Transform.scale(
          scale: (0.82 + 0.18 * spatial).clamp(0.0, 1.06),
          alignment: scaleOrigin,
          child: child,
        ),
      );
    },
  );
}

class _GlassPopoverRow<T> extends StatelessWidget {
  final GlassPopoverOption<T> option;
  final bool isSelected;
  final VoidCallback onTap;

  const _GlassPopoverRow({
    required this.option,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      splashColor: Colors.white.withOpacity(0.08),
      highlightColor: Colors.white.withOpacity(0.06),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        color: isSelected ? const Color(0xFF255784).withOpacity(0.32) : Colors.transparent,
        child: Row(
          children: [
            if (option.dotColor != null) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: option.dotColor,
                ),
              ),
              const SizedBox(width: 9),
            ] else if (option.icon != null) ...[
              Icon(
                option.icon,
                size: 16,
                color: isSelected ? Colors.white : Colors.white.withOpacity(0.70),
              ),
              const SizedBox(width: 9),
            ],
            Expanded(
              child: Text(
                option.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? Colors.white : Colors.white.withOpacity(0.84),
                ),
              ),
            ),
            if (isSelected) ...[
              const SizedBox(width: 8),
              const Icon(Icons.check_rounded, size: 17, color: Color(0xFF6BA5D4)),
            ],
          ],
        ),
      ),
    );
  }
}

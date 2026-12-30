import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import '../motion/expressive_motion.dart';
import '../storage/storage_service.dart';

/// Camada centralizada de Liquid Glass estilo iOS 26 (cristalino) para o
/// Chatwoot Helper Android, baseada em `liquid_glass_easy ^5.2.0`.
///
/// Arquitetura em 3 camadas:
/// 1. Hero (`headerBar`, `pill`, `LiquidGlassTabBar`): refração óptica real + dispersão + lit rim 360°.
/// 2. Modais (`modal`): refração cristalina nas bordas + blur calibrado para legibilidade.
/// 3. Listas (`cardLite`): `LiquidGlassLite` sem shader nem backdrop read (60/120 FPS garantidos).
class AppLiquidGlass {
  AppLiquidGlass._();

  /// Controla globalmente se a refração por shader está ativa (toggle em Ajustes).
  static final ValueNotifier<bool> refractionEnabled = ValueNotifier<bool>(true);

  /// Deve ser chamado no `main()` após `WidgetsFlutterBinding.ensureInitialized()`.
  static Future<void> init() async {
    // Em aparelhos antigos com Skia, cai automaticamente para Lite Glass sem erros.
    LiquidGlassEngine.liteGlassOnSkia = true;

    // Performance 120 FPS:
    // - `batchBlurMethod = shader` mantém todas as pílulas dentro de `LiquidGlassBatch` em 1 leitura.
    // - `blurMethod = engine` usa o blur Gaussiano acelerado por hardware do Impeller em lentes
    //   grandes fora de batch (como modais), preservando distorção real nas bordas sem peso no shader.
    LiquidGlassConfiguration.blurMethod = LiquidGlassBlurMethod.engine;
    LiquidGlassConfiguration.batchBlurMethod = LiquidGlassBlurMethod.shader;
    LiquidGlassConfiguration.shapeCache = true;

    try {
      final enabled = await StorageService.isLiquidGlassRefractionEnabled();
      refractionEnabled.value = enabled;
      LiquidGlassEngine.liteGlassOnImpeller = !enabled;
    } catch (_) {
      refractionEnabled.value = true;
      LiquidGlassEngine.liteGlassOnImpeller = false;
    }

    // Pré-compila os shaders de refração para evitar engasgo no primeiro frame.
    try {
      await LiquidGlassShaders.ensureLoaded();
    } catch (_) {}
  }

  /// Alterna entre refração cristalina real e modo leve (`liteGlass`).
  static Future<void> setRefractionEnabled(bool enabled) async {
    refractionEnabled.value = enabled;
    LiquidGlassEngine.liteGlassOnImpeller = !enabled;
    await StorageService.setLiquidGlassRefractionEnabled(enabled);
  }

  // --- Iluminação especular 360° fina e delicada estilo iOS 26 ---
  // Borda de vidro sutil (~1.2px) com baixa intensidade para parecer vidro real
  // em fundo preto OLED (sem contorno branco grosso).

  static const LiquidGlassLight crystalSpecular = LiquidGlassLight.specular(
    thickness: 1.2,
    sharpness: 0.28,
    angle: 39.0,
    spread: 0.88,
    intensity: 0.34,
    oppositeIntensity: 0.26,
    color: Color(0xFFFFFFFF),
  );

  static const LiquidGlassLight crystalGlow = LiquidGlassLight.glow(
    thickness: 1.4,
    angle: 129.0,
    spread: 0.82,
    intensity: 0.14,
    oppositeIntensity: 0.12,
    color: Color(0xFFFFFFFF),
  );

  static const LiquidGlassLight _cardRimSpecular = LiquidGlassLight.specular(
    thickness: 1.0,
    sharpness: 0.25,
    angle: 39.0,
    spread: 0.85,
    intensity: 0.24,
    oppositeIntensity: 0.18,
    color: Color(0xFFFFFFFF),
  );

  static const LiquidGlassLight _cardRimGlow = LiquidGlassLight.glow(
    thickness: 1.2,
    angle: 129.0,
    spread: 0.80,
    intensity: 0.10,
    oppositeIntensity: 0.08,
    color: Color(0xFFFFFFFF),
  );

  /// 1. Cabeçalhos Flutuantes das Telas Principais (Conversas, Lembretes, Disparos, Ajustes).
  static Widget headerBar({
    required Widget child,
    double blur = 2.4,
    Color tint = const Color(0x1C0B1120),
  }) {
    return ValueListenableBuilder<bool>(
      valueListenable: refractionEnabled,
      builder: (context, isRefractionOn, _) {
        return LiquidGlassLens(
          style: LiquidGlassStyle(
            shape: const LiquidGlassShape.roundedRectangle(cornerRadius: 0),
            specular: const LiquidGlassLight.specular(
              thickness: 1.0,
              sharpness: 0.25,
              angle: 90.0,
              spread: 0.85,
              intensity: 0.22,
              oppositeIntensity: 0.28,
              color: Color(0xFFFFFFFF),
            ),
            refractionIndex: 1.22,
            refractionWidth: 18.0,
            magnification: 1.03,
            dispersion: 1.6,
            saturation: 1.10,
            blur: isRefractionOn ? blur : 14.0,
            color: tint,
            liteGlass: !isRefractionOn,
          ),
          child: child,
        );
      },
    );
  }

  /// Borda uniforme e suave usada no tema Frosted Glass (sem brilhos diagonais Liquid Glass).
  static const LiquidGlassLight frostedUniformRim = LiquidGlassLight.specular(
    thickness: 1.0,
    sharpness: 0.25,
    angle: 0.0,
    spread: 1.0,
    intensity: 0.22,
    oppositeIntensity: 0.22,
    color: Color(0xFFFFFFFF),
  );

  /// 2. Pílulas Flutuantes, Botões de Vidro, Menu `⋮`, Compositor do Chat e Overlays de Mídia.
  static Widget pill({
    required Widget child,
    double cornerRadius = 24.0,
    double refractionIndex = 1.30,
    double refractionWidth = 16.0,
    double magnification = 1.04,
    double dispersion = 2.0,
    double blur = 1.8,
    Color color = const Color(0x18FFFFFF),
    bool interactiveTouch = false,
    bool withShadow = true,
  }) {
    return ValueListenableBuilder<bool>(
      valueListenable: refractionEnabled,
      builder: (context, isRefractionOn, _) {
        if (!isRefractionOn) {
          // Modo Frosted Glass puro: vidro fosco uniforme com borda hairline (sem refração/especular Liquid Glass)
          final frostedBg = Color.alphaBlend(color, const Color(0x7A141A24));
          return Container(
            decoration: withShadow
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(cornerRadius),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.24),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  )
                : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(cornerRadius),
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: blur < 12.0 ? 14.0 : blur,
                  sigmaY: blur < 12.0 ? 14.0 : blur,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: frostedBg,
                    borderRadius: BorderRadius.circular(cornerRadius),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.18),
                      width: 0.9,
                    ),
                  ),
                  child: child,
                ),
              ),
            ),
          );
        }

        return LiquidGlassLens(
          touch: interactiveTouch
              ? const LiquidGlassTouch(flex: LiquidGlassFlex.subtle())
              : null,
          style: LiquidGlassStyle(
            // roundedRectangle bate exatamente com o clip circular em todos os 4 cantos
            shape: LiquidGlassShape.roundedRectangle(cornerRadius: cornerRadius),
            specular: crystalSpecular,
            glow: crystalGlow,
            refractionIndex: refractionIndex,
            refractionWidth: refractionWidth,
            magnification: magnification,
            dispersion: dispersion,
            saturation: 1.14,
            blur: blur,
            color: color,
            shadow: withShadow
                ? const LiquidGlassShadow(
                    blur: 10.0,
                    opacity: 0.24,
                    offset: Offset(0, 4),
                    insideGlass: false,
                  )
                : null,
            liteGlass: false,
          ),
          child: child,
        );
      },
    );
  }

  static const LiquidGlassLight modalRimSpecular = LiquidGlassLight.specular(
    thickness: 1.8,
    sharpness: 0.45,
    angle: 39.0,
    spread: 0.96,
    intensity: 0.92,
    oppositeIntensity: 0.72,
    color: Color(0xFFFFFFFF),
  );

  static const LiquidGlassLight modalRimGlow = LiquidGlassLight.glow(
    thickness: 2.2,
    angle: 129.0,
    spread: 0.90,
    intensity: 0.46,
    oppositeIntensity: 0.42,
    color: Color(0xFFFFFFFF),
  );

  /// 3. Moldura de Modais (Bottom Sheets e Popups):
  /// `LiquidGlassLens` único (sem `BackdropFilter` externo que desloca as coordenadas da lente),
  /// usando blur acelerado por hardware (`blurMethod = engine`) + distorção óptica real e bordas
  /// especulares 360° perfeitamente alinhadas com os cantos arredondados.
  static Widget modal({
    required Widget child,
    double cornerRadius = 28.0,
    double blur = 7.5,
    Color color = const Color(0x260F172A),
  }) {
    return ValueListenableBuilder<bool>(
      valueListenable: refractionEnabled,
      builder: (context, isRefractionOn, _) {
        if (!isRefractionOn) {
          // Modo Frosted Glass puro: vidro fosco suave uniforme com borda hairline limpa
          return ClipRRect(
            borderRadius: BorderRadius.circular(cornerRadius),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16.0, sigmaY: 16.0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(cornerRadius),
                  border: Border.all(
                    color: Colors.white.withOpacity(0.18),
                    width: 0.9,
                  ),
                ),
                child: child,
              ),
            ),
          );
        }

        return LiquidGlassLens(
          style: LiquidGlassStyle(
            shape: LiquidGlassShape.roundedRectangle(cornerRadius: cornerRadius),
            specular: modalRimSpecular,
            glow: modalRimGlow,
            refractionIndex: 1.26,
            refractionWidth: 24.0,
            magnification: 1.03,
            dispersion: 1.8,
            saturation: 1.10,
            blur: blur,
            color: color,
            shadow: const LiquidGlassShadow(
              blur: 18.0,
              opacity: 0.28,
              offset: Offset(0, -2),
              insideGlass: false,
            ),
            liteGlass: false,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(cornerRadius),
            child: child,
          ),
        );
      },
    );
  }

  /// 4. Cards dentro de Listas Roláveis (`LiquidGlassLite` — zero shader e zero backdrop read).
  static Widget cardLite({
    required Widget child,
    double cornerRadius = 18.0,
    Color color = const Color(0x52121A2A),
    Color? borderTint,
  }) {
    final specular = borderTint != null
        ? _cardRimSpecular.copyWith(color: borderTint)
        : _cardRimSpecular;
    final glow = borderTint != null
        ? _cardRimGlow.copyWith(color: borderTint.withOpacity(0.55))
        : _cardRimGlow;
    return LiquidGlassLite(
      shape: LiquidGlassShape.roundedRectangle(cornerRadius: cornerRadius),
      specular: specular,
      glow: glow,
      blur: 0.0,
      color: color,
      child: child,
    );
  }

  /// 5. Switch adaptável ao tema: LiquidGlassSwitch no tema Liquid Glass e
  /// toggle fosco elegante no tema Frosted Glass.
  static Widget switchControl({
    required bool value,
    required ValueChanged<bool> onChanged,
    Color activeColor = const Color(0xFF2E6B9E),
    Color inactiveColor = const Color(0x38FFFFFF),
    double scale = 0.84,
  }) {
    return ValueListenableBuilder<bool>(
      valueListenable: refractionEnabled,
      builder: (context, isLiquid, _) {
        if (isLiquid) {
          return LiquidGlassSwitch(
            value: value,
            onChanged: onChanged,
            activeColor: activeColor,
            inactiveColor: inactiveColor,
            thumbColor: Colors.white,
            layout: const LiquidGlassSwitchLayout().scaled(scale),
            reserveSwellRoom: true,
          );
        }

        // Toggle Frosted Glass limpo (sem thumb refratário Liquid Glass)
        final double trackW = 50.0 * scale;
        final double trackH = 29.0 * scale;
        final double thumbSize = 23.0 * scale;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            onChanged(!value);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: ExpressiveSprings.safeSpatial,
            width: trackW,
            height: trackH,
            padding: EdgeInsets.all(3.0 * scale),
            decoration: BoxDecoration(
              color: value ? activeColor : inactiveColor,
              borderRadius: BorderRadius.circular(trackH / 2),
              border: Border.all(
                color: Colors.white.withOpacity(value ? 0.28 : 0.18),
                width: 0.8,
              ),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 220),
              curve: ExpressiveSprings.fastSpatial,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: thumbSize,
                height: thumbSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.26),
                      blurRadius: 5,
                      offset: const Offset(0, 1.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 6. Linha de configuração com LiquidGlassSwitch (drop-in para SwitchListTile).
  static Widget switchTile({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
    Color activeColor = const Color(0xFF2E6B9E),
    Widget? leading,
    bool titleBold = false,
  }) {
    final enabled = onChanged != null;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: IgnorePointer(
        ignoring: !enabled,
        child: InkWell(
          onTap: enabled
              ? () {
                  HapticFeedback.selectionClick();
                  onChanged(!value);
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                if (leading != null) ...[
                  leading,
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: titleBold ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                      if (subtitle != null && subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                switchControl(
                  value: value,
                  onChanged: (val) => onChanged?.call(val),
                  activeColor: activeColor,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 7. Checkbox adaptável ao tema: borda especular 360° no tema Liquid Glass
  /// e vidro fosco limpo com borda uniforme no tema Frosted Glass.
  static Widget checkbox({
    required bool value,
    required ValueChanged<bool> onChanged,
    double size = 24.0,
    Color activeColor = const Color(0xFF2E6B9E),
  }) {
    final checkMark = Center(
      child: AnimatedScale(
        scale: value ? 1.0 : 0.0,
        duration: ExpressiveSprings.fastSpatialDuration,
        curve: ExpressiveSprings.fastSpatial,
        child: Icon(
          Icons.check_rounded,
          size: size * 0.68,
          color: Colors.white,
        ),
      ),
    );

    return ValueListenableBuilder<bool>(
      valueListenable: refractionEnabled,
      builder: (context, isLiquid, _) {
        return ExpressivePressable(
          onTap: () {
            HapticFeedback.selectionClick();
            onChanged(!value);
          },
          pressedScale: 0.84,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: SizedBox(
              width: size,
              height: size,
              child: isLiquid
                  ? LiquidGlassLite(
                      shape: LiquidGlassShape.roundedRectangle(cornerRadius: size * 0.34),
                      specular: value
                          ? const LiquidGlassLight.specular(
                              thickness: 1.2,
                              sharpness: 0.30,
                              angle: 39.0,
                              spread: 0.88,
                              intensity: 0.42,
                              oppositeIntensity: 0.30,
                              color: Color(0xFFFFFFFF),
                            )
                          : const LiquidGlassLight.specular(
                              thickness: 1.0,
                              sharpness: 0.25,
                              angle: 39.0,
                              spread: 0.85,
                              intensity: 0.28,
                              oppositeIntensity: 0.22,
                              color: Color(0xFFFFFFFF),
                            ),
                      glow: const LiquidGlassLight.glow(
                        thickness: 1.2,
                        angle: 129.0,
                        spread: 0.82,
                        intensity: 0.14,
                        oppositeIntensity: 0.12,
                        color: Color(0xFFFFFFFF),
                      ),
                      blur: 0.0,
                      color: value ? activeColor.withOpacity(0.88) : Colors.white.withOpacity(0.10),
                      child: checkMark,
                    )
                  : AnimatedContainer(
                      duration: ExpressiveSprings.defaultEffectsDuration,
                      curve: ExpressiveSprings.defaultEffects,
                      decoration: BoxDecoration(
                        color: value ? activeColor : Colors.white.withOpacity(0.09),
                        borderRadius: BorderRadius.circular(size * 0.30),
                        border: Border.all(
                          color: value ? Colors.white.withOpacity(0.32) : Colors.white.withOpacity(0.26),
                          width: 1.1,
                        ),
                      ),
                      child: checkMark,
                    ),
            ),
          ),
        );
      },
    );
  }
}

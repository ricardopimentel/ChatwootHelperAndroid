import 'dart:ui';
import 'package:flutter/material.dart';
import '../core/motion/expressive_motion.dart';

/// Moldura oficial de modais do Chatwoot Helper (Vidro Fosco Uniforme):
/// - Topo acinzentado fosco uniforme (`white 14%`) com alça de deslizamento e ícone com preenchimento translúcido
/// - Corpo mais fosco harmônico (`white 10.5%`)
/// - Rodapé opcional (`white 14%`)
class FrostedModalShell extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? headerTrailing;
  final Widget? headerExtra;
  final Widget body;
  final Widget? footer;
  final double? height;
  final double? maxHeight;
  final VoidCallback? onClose;
  final bool expandBody;
  final bool handleKeyboardInset;

  const FrostedModalShell({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.headerTrailing,
    this.headerExtra,
    required this.body,
    this.footer,
    this.height,
    this.maxHeight,
    this.onClose,
    this.expandBody = false,
    this.handleKeyboardInset = true,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = handleKeyboardInset ? MediaQuery.of(context).viewInsets.bottom : 0.0;
    final screenHeight = MediaQuery.of(context).size.height;
    final dragScope = ExpressiveSheetDragScope.maybeOf(context);

    final bodyContainer = Container(
      width: double.infinity,
      color: Colors.white.withOpacity(0.105),
      child: footer == null
          ? SafeArea(top: false, child: body)
          : body,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            height: height,
            constraints: height == null
                ? BoxConstraints(maxHeight: maxHeight ?? screenHeight * 0.86)
                : null,
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.0),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.25),
                  blurRadius: 24,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: (height != null || expandBody) ? MainAxisSize.max : MainAxisSize.min,
              children: [
                // Parte superior: vidro acinzentado fosco uniforme (arrastável com retorno elástico)
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragUpdate: dragScope?.onDragUpdate,
                  onVerticalDragEnd: dragScope?.onDragEnd,
                  child: Container(
                    width: double.infinity,
                    padding: EdgeInsets.only(bottom: headerExtra != null ? 10 : 4),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.14),
                      border: Border(
                        bottom: BorderSide(color: Colors.white.withOpacity(0.14), width: 0.8),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Alça de deslizamento
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            margin: const EdgeInsets.only(top: 12, bottom: 8),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.32),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 4, 10, 10),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.12),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: Colors.white.withOpacity(0.22), width: 0.8),
                                ),
                                child: Icon(icon, color: Colors.white, size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                    if (subtitle != null && subtitle!.isNotEmpty)
                                      Text(
                                        subtitle!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFFCBD5E1),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (headerTrailing != null) headerTrailing!,
                              IconButton(
                                icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
                                onPressed: onClose ?? () => Navigator.pop(context),
                              ),
                            ],
                          ),
                        ),
                        if (headerExtra != null) headerExtra!,
                      ],
                    ),
                  ),
                ),

                // Parte inferior: vidro fosco harmônico (white 10.5%)
                if (height != null || expandBody)
                  Expanded(child: bodyContainer)
                else
                  Flexible(child: bodyContainer),

                // Rodapé opcional (botões principais)
                if (footer != null)
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      10,
                      16,
                      MediaQuery.of(context).padding.bottom + 14,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.14),
                      border: Border(
                        top: BorderSide(color: Colors.white.withOpacity(0.16), width: 0.8),
                      ),
                    ),
                    child: footer,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

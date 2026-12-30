import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../core/motion/expressive_motion.dart';
import '../core/theme/app_liquid_glass.dart';

class MediaViewerDialog extends StatefulWidget {
  final List<String> mediaUrls;
  final int initialIndex;
  final String title;

  const MediaViewerDialog({
    super.key,
    required this.mediaUrls,
    this.initialIndex = 0,
    this.title = 'Mídia',
  });

  /// Abre o visualizador com suporte a carrossel de imagens e navegação por setas laterais
  static void show(
    BuildContext context, {
    String? mediaUrl,
    List<String>? mediaUrls,
    int initialIndex = 0,
    String title = 'Mídia',
  }) {
    final urls = mediaUrls ?? (mediaUrl != null ? [mediaUrl] : []);
    if (urls.isEmpty) return;

    final validIndex = initialIndex.clamp(0, urls.length - 1);

    showExpressiveDialog<void>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.95),
      builder: (_) => MediaViewerDialog(
        mediaUrls: urls,
        initialIndex: validIndex,
        title: title,
      ),
    );
  }

  @override
  State<MediaViewerDialog> createState() => _MediaViewerDialogState();
}

class _MediaViewerDialogState extends State<MediaViewerDialog> {
  late final PageController _pageController;
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToPrevious() {
    if (_currentIndex > 0) {
      _pageController.previousPage(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      );
    }
  }

  void _goToNext() {
    if (_currentIndex < widget.mediaUrls.length - 1) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.mediaUrls.length;
    final hasMultiple = total > 1;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Carrossel de Imagens estilo Extensão com suporte a Pinch to Zoom
            PageView.builder(
              controller: _pageController,
              itemCount: total,
              onPageChanged: (idx) => setState(() => _currentIndex = idx),
              itemBuilder: (ctx, idx) {
                final url = widget.mediaUrls[idx];
                return Center(
                  child: InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 4.0,
                    child: CachedNetworkImage(
                      imageUrl: url,
                      fit: BoxFit.contain,
                      placeholder: (_, __) => const Center(
                        child: CircularProgressIndicator(color: Color(0xFF38BDF8), strokeWidth: 2.5),
                      ),
                      errorWidget: (_, __, ___) => const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.broken_image_rounded, size: 64, color: Color(0xFF64748B)),
                          SizedBox(height: 12),
                          Text('Não foi possível carregar a imagem', style: TextStyle(color: Color(0xFF94A3B8))),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),

            // Botão Esquerdo (Anterior) - Carrossel Liquid Glass Cristalino
            if (hasMultiple && _currentIndex > 0)
              Positioned(
                left: 14,
                child: GestureDetector(
                  onTap: _goToPrevious,
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: AppLiquidGlass.pill(
                      cornerRadius: 22,
                      blur: 1.6,
                      interactiveTouch: true,
                      child: const Center(
                        child: Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 19),
                      ),
                    ),
                  ),
                ),
              ),

            // Botão Direito (Próximo) - Carrossel Liquid Glass Cristalino
            if (hasMultiple && _currentIndex < total - 1)
              Positioned(
                right: 14,
                child: GestureDetector(
                  onTap: _goToNext,
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: AppLiquidGlass.pill(
                      cornerRadius: 22,
                      blur: 1.6,
                      interactiveTouch: true,
                      child: const Center(
                        child: Icon(Icons.arrow_forward_ios_rounded, color: Colors.white, size: 19),
                      ),
                    ),
                  ),
                ),
              ),

            // Barra Superior Liquid Glass Cristalino sobre a mídia
            Positioned(
              top: 10,
              left: 12,
              right: 12,
              child: AppLiquidGlass.pill(
                cornerRadius: 24,
                blur: 1.8,
                color: const Color(0x1E0F172A),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Colors.white),
                        onPressed: () => Navigator.pop(context),
                        tooltip: 'Fechar',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          widget.title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (hasMultiple)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white.withOpacity(0.24)),
                          ),
                          child: Text(
                            '${_currentIndex + 1} / $total',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

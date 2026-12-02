import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../core/motion/expressive_motion.dart';

class VideoPlayerWidget extends StatefulWidget {
  final String videoUrl;
  final bool isOutgoing;

  const VideoPlayerWidget({
    super.key,
    required this.videoUrl,
    required this.isOutgoing,
  });

  @override
  State<VideoPlayerWidget> createState() => _VideoPlayerWidgetState();
}

class _VideoPlayerWidgetState extends State<VideoPlayerWidget> {
  VideoPlayerController? _controller;
  bool _isInitialized = false;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _initThumbnail();
  }

  Future<void> _initThumbnail() async {
    try {
      final uri = Uri.parse(widget.videoUrl);
      _controller = VideoPlayerController.networkUrl(uri);
      await _controller!.initialize();
      if (mounted) {
        setState(() => _isInitialized = true);
      }
    } catch (_) {
      if (mounted) setState(() => _hasError = true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final filename = widget.videoUrl.split('/').last.split('?').first;

    return GestureDetector(
      onTap: () => VideoViewerDialog.show(context, videoUrl: widget.videoUrl, title: filename),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        constraints: const BoxConstraints(maxHeight: 220),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withOpacity(0.12)),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (_isInitialized && _controller != null)
              AspectRatio(
                aspectRatio: (_controller!.value.aspectRatio > 0.0 && _controller!.value.aspectRatio.isFinite)
                    ? _controller!.value.aspectRatio
                    : 16 / 9,
                child: VideoPlayer(_controller!),
              )
            else
              Container(
                height: 160,
                width: double.infinity,
                color: const Color(0xFF1E293B),
                child: Center(
                  child: _hasError
                      ? const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.videocam_off_rounded, size: 36, color: Color(0xFF64748B)),
                            SizedBox(height: 6),
                            Text('Vídeo indisponível', style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
                          ],
                        )
                      : const CircularProgressIndicator(color: Color(0xFF38BDF8), strokeWidth: 2),
                ),
              ),

            // Escurecimento para destaque do botão play
            Container(color: Colors.black.withOpacity(0.25)),

            // Botão Play central estilo Vidro Líquido
            ClipOval(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.white.withOpacity(0.25),
                        const Color(0xFF2563EB).withOpacity(0.55),
                      ],
                    ),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withOpacity(0.35), width: 1.2),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withOpacity(0.30), blurRadius: 14, offset: const Offset(0, 3)),
                    ],
                  ),
                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34),
                ),
              ),
            ),

            // Rodapé com duração e ícone estilo Vidro
            Positioned(
              bottom: 6,
              left: 8,
              right: 8,
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.white.withOpacity(0.18),
                              const Color(0xFF0F172A).withOpacity(0.50),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white.withOpacity(0.20)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.videocam_rounded, size: 12, color: Colors.white),
                            const SizedBox(width: 4),
                            Text(
                              _isInitialized && _controller != null
                                  ? _formatDuration(_controller!.value.duration)
                                  : 'Vídeo',
                              style: const TextStyle(fontSize: 10.5, color: Colors.white, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      filename,
                      style: const TextStyle(fontSize: 10, color: Color(0xFFCBD5E1)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Player de vídeo em tela cheia completo com controles estilo WhatsApp
class VideoViewerDialog extends StatefulWidget {
  final String videoUrl;
  final String title;

  const VideoViewerDialog({
    super.key,
    required this.videoUrl,
    required this.title,
  });

  static void show(BuildContext context, {required String videoUrl, String title = 'Vídeo'}) {
    showExpressiveDialog<void>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.95),
      builder: (_) => VideoViewerDialog(videoUrl: videoUrl, title: title),
    );
  }

  @override
  State<VideoViewerDialog> createState() => _VideoViewerDialogState();
}

class _VideoViewerDialogState extends State<VideoViewerDialog> {
  late VideoPlayerController _controller;
  bool _isInitialized = false;
  bool _hasError = false;
  bool _showControls = true;
  double _playbackRate = 1.0;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      final uri = Uri.parse(widget.videoUrl);
      _controller = VideoPlayerController.networkUrl(uri);
      await _controller.initialize();
      _controller.addListener(() {
        if (mounted) setState(() {});
      });
      await _controller.play();
      if (mounted) setState(() => _isInitialized = true);
    } catch (_) {
      if (mounted) setState(() => _hasError = true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _togglePlayPause() {
    if (!_isInitialized) return;
    setState(() {
      if (_controller.value.isPlaying) {
        _controller.pause();
      } else {
        _controller.play();
      }
    });
  }

  void _cyclePlaybackRate() {
    double nextRate;
    if (_playbackRate == 1.0) {
      nextRate = 1.5;
    } else if (_playbackRate == 1.5) {
      nextRate = 2.0;
    } else {
      nextRate = 1.0;
    }
    setState(() => _playbackRate = nextRate);
    _controller.setPlaybackSpeed(nextRate);
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final isPlaying = _isInitialized && _controller.value.isPlaying;
    final position = _isInitialized ? _controller.value.position : Duration.zero;
    final duration = _isInitialized ? _controller.value.duration : Duration.zero;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: GestureDetector(
          onTap: () => setState(() => _showControls = !_showControls),
          behavior: HitTestBehavior.opaque,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Vídeo
              Center(
                child: _hasError
                    ? const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.error_outline_rounded, size: 64, color: Color(0xFFEF4444)),
                          SizedBox(height: 12),
                          Text('Erro ao reproduzir o vídeo', style: TextStyle(color: Colors.white, fontSize: 14)),
                        ],
                      )
                    : !_isInitialized
                        ? const CircularProgressIndicator(color: Color(0xFF38BDF8))
                        : AspectRatio(
                            aspectRatio: _controller.value.aspectRatio,
                            child: VideoPlayer(_controller),
                          ),
              ),

              // Controles Sobrepostos
              if (_showControls) ...[
                // Top Bar estilo Vidro Líquido
                Positioned(
                  top: 10,
                  left: 12,
                  right: 12,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Colors.white.withOpacity(0.18),
                              const Color(0xFF0F172A).withOpacity(0.48),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: Colors.white.withOpacity(0.24)),
                          boxShadow: [
                            BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 16, offset: const Offset(0, 4)),
                          ],
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                              onPressed: () => Navigator.pop(context),
                              tooltip: 'Voltar',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                widget.title,
                                style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            // Botão de Velocidade (1x, 1.5x, 2x)
                            GestureDetector(
                              onTap: _cyclePlaybackRate,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.12),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: Colors.white.withOpacity(0.24)),
                                ),
                                child: Text(
                                  _playbackRate == 1.0 ? '1x' : (_playbackRate == 1.5 ? '1.5x' : '2x'),
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Botão Central de Play / Pause estilo Vidro Líquido
                if (_isInitialized)
                  GestureDetector(
                    onTap: _togglePlayPause,
                    child: ClipOval(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Colors.white.withOpacity(0.22),
                                const Color(0xFF0F172A).withOpacity(0.48),
                              ],
                            ),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white.withOpacity(0.30), width: 1.2),
                            boxShadow: [
                              BoxShadow(color: Colors.black.withOpacity(0.30), blurRadius: 16, offset: const Offset(0, 4)),
                            ],
                          ),
                          child: Icon(
                            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 38,
                          ),
                        ),
                      ),
                    ),
                  ),

                // Bottom Control Bar (Scrubber e Tempos) estilo Vidro Líquido
                if (_isInitialized)
                  Positioned(
                    bottom: 14,
                    left: 12,
                    right: 12,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
                            border: Border.all(color: Colors.white.withOpacity(0.24)),
                            boxShadow: [
                              BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 16, offset: const Offset(0, 4)),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SliderTheme(
                                data: SliderThemeData(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                                  activeTrackColor: const Color(0xFF38BDF8),
                                  inactiveTrackColor: Colors.white.withOpacity(0.2),
                                  thumbColor: const Color(0xFF38BDF8),
                                ),
                                child: Slider(
                                  value: duration.inMilliseconds > 0
                                      ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
                                      : 0.0,
                                  onChanged: (val) {
                                    if (duration.inMilliseconds > 0) {
                                      final targetMs = (val * duration.inMilliseconds).round();
                                      _controller.seekTo(Duration(milliseconds: targetMs));
                                    }
                                  },
                                ),
                              ),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _formatDuration(position),
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8), fontWeight: FontWeight.w500),
                                  ),
                                  Text(
                                    _formatDuration(duration),
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8), fontWeight: FontWeight.w500),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

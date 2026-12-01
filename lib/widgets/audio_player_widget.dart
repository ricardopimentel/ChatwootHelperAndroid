import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';

class AudioPlayerWidget extends StatefulWidget {
  final String audioUrl;
  final bool isOutgoing;
  final bool autoPlay;
  final VoidCallback? onPlay;
  final VoidCallback? onCompleted;

  const AudioPlayerWidget({
    super.key,
    required this.audioUrl,
    required this.isOutgoing,
    this.autoPlay = false,
    this.onPlay,
    this.onCompleted,
  });

  @override
  State<AudioPlayerWidget> createState() => _AudioPlayerWidgetState();
}

class _AudioPlayerWidgetState extends State<AudioPlayerWidget> {
  // Caches estáticos compartilhados entre instâncias para evitar re-download e re-cálculo
  static final Map<String, String> _fileCache = {};
  static final Map<String, Duration> _durationCache = {};

  late final AudioPlayer _player;
  PlayerState _state = PlayerState.stopped;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  double _playbackRate = 1.0;
  bool _isInit = false;
  bool _isUserDragging = false;
  double _dragValue = 0.0;
  String? _resolvedPath;

  @override
  void initState() {
    super.initState();
    _player = AudioPlayer();

    // Se já tivermos a duração em cache, inicializa imediatamente
    if (_durationCache.containsKey(widget.audioUrl)) {
      _duration = _durationCache[widget.audioUrl]!;
    }

    _player.onPlayerStateChanged.listen((state) {
      if (mounted) setState(() => _state = state);
    });

    _player.onDurationChanged.listen((d) {
      if (mounted && d > Duration.zero) {
        setState(() {
          if (d > _duration) _duration = d;
          _durationCache[widget.audioUrl] = _duration;
        });
      }
    });

    _player.onPositionChanged.listen((p) {
      if (!mounted || _isUserDragging) return;
      setState(() {
        _position = p;
        if (p > _duration) {
          _duration = p;
          _durationCache[widget.audioUrl] = _duration;
        }
      });
    });

    _player.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _position = Duration.zero;
          _state = PlayerState.completed;
        });
        widget.onCompleted?.call();
      }
    });

    _prepareAudio();
  }

  Future<String> _resolveLocalAudioFile(String url) async {
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return url;
    }

    if (_fileCache.containsKey(url)) {
      final cached = _fileCache[url]!;
      if (File(cached).existsSync()) return cached;
    }

    try {
      final tempDir = await getTemporaryDirectory();
      final uri = Uri.parse(url);
      final ext = uri.path.split('.').last.split('?').first;
      final cleanExt = (ext.isNotEmpty && ext.length <= 4) ? ext : 'ogg';
      final fileName = 'audio_${url.hashCode.abs()}.$cleanExt';
      final file = File('${tempDir.path}/$fileName');

      if (await file.exists() && (await file.length()) > 0) {
        _fileCache[url] = file.path;
        return file.path;
      }

      final httpClient = HttpClient();
      httpClient.connectionTimeout = const Duration(seconds: 12);
      final req = await httpClient.getUrl(uri);
      final res = await req.close();
      if (res.statusCode == 200) {
        final bytes = await res.fold<List<int>>([], (acc, chunk) => acc..addAll(chunk));
        await file.writeAsBytes(bytes);
        _fileCache[url] = file.path;
        return file.path;
      }
    } catch (_) {}

    return url;
  }

  Source _getSource(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return UrlSource(path);
    }
    return DeviceFileSource(path);
  }

  Future<void> _prepareAudio() async {
    try {
      _resolvedPath = await _resolveLocalAudioFile(widget.audioUrl);
      if (!mounted) return;

      final source = _getSource(_resolvedPath!);
      await _player.setSource(source);

      final d = await _player.getDuration();
      if (d != null && d > Duration.zero && mounted) {
        setState(() {
          _duration = d;
          _durationCache[widget.audioUrl] = d;
        });
      }

      if (widget.autoPlay && mounted) {
        _startPlayback();
      }
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant AudioPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.autoPlay && widget.autoPlay && _state != PlayerState.playing) {
      _startPlayback();
    } else if (oldWidget.autoPlay && !widget.autoPlay && _state == PlayerState.playing) {
      _player.pause();
    }
  }

  @override
  void dispose() {
    _player.stop();
    _player.dispose();
    super.dispose();
  }

  Future<void> _startPlayback() async {
    widget.onPlay?.call();
    try {
      await _player.stop();
      final path = _resolvedPath ?? await _resolveLocalAudioFile(widget.audioUrl);
      _resolvedPath = path;
      final source = _getSource(path);
      await _player.play(source);
      _isInit = true;

      final d = await _player.getDuration();
      if (d != null && d > Duration.zero && mounted) {
        setState(() {
          _duration = d;
          _durationCache[widget.audioUrl] = d;
        });
      }
      await _player.setPlaybackRate(_playbackRate);
    } catch (_) {}
  }

  Future<void> _togglePlay() async {
    try {
      if (_state == PlayerState.playing) {
        await _player.pause();
      } else {
        widget.onPlay?.call();
        if (!_isInit || _state == PlayerState.completed || _state == PlayerState.stopped) {
          await _startPlayback();
        } else {
          await _player.resume();
          await _player.setPlaybackRate(_playbackRate);
        }
      }
    } catch (_) {}
  }

  Future<void> _cyclePlaybackRate() async {
    double nextRate;
    if (_playbackRate == 1.0) {
      nextRate = 1.5;
    } else if (_playbackRate == 1.5) {
      nextRate = 2.0;
    } else {
      nextRate = 1.0;
    }
    setState(() => _playbackRate = nextRate);
    try {
      await _player.setPlaybackRate(nextRate);
    } catch (_) {}
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final isPlaying = _state == PlayerState.playing;
    final screenWidth = MediaQuery.of(context).size.width;
    final containerWidth = (screenWidth * 0.72).clamp(220.0, 310.0);

    double progress = 0.0;
    if (_isUserDragging) {
      progress = _dragValue.clamp(0.0, 1.0);
    } else if (_duration.inMilliseconds > 0) {
      progress = (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          width: containerWidth,
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
            border: Border.all(color: Colors.white.withOpacity(0.25), width: 1.0),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.18),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.max,
            children: [
              // Botão Play / Pause estilo Vidro Transparente
              GestureDetector(
                onTap: _togglePlay,
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Colors.white.withOpacity(0.24),
                            const Color(0xFF0F172A).withOpacity(0.48),
                          ],
                        ),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white.withOpacity(0.35), width: 1.2),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.25),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Icon(
                        isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Barra de progresso e Duração
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SliderTheme(
                      data: SliderThemeData(
                        trackHeight: 3.5,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                        activeTrackColor: Colors.white.withOpacity(0.90),
                        inactiveTrackColor: Colors.white.withOpacity(0.20),
                        thumbColor: Colors.white,
                      ),
                      child: Slider(
                        value: progress,
                        onChangeStart: (val) {
                          setState(() {
                            _isUserDragging = true;
                            _dragValue = val;
                          });
                        },
                        onChanged: (val) {
                          setState(() {
                            _dragValue = val;
                            if (_duration.inMilliseconds > 0) {
                              _position = Duration(milliseconds: (val * _duration.inMilliseconds).round());
                            }
                          });
                        },
                        onChangeEnd: (val) {
                          setState(() => _isUserDragging = false);
                          if (_duration.inMilliseconds > 0) {
                            final targetMs = (val * _duration.inMilliseconds).round();
                            _player.seek(Duration(milliseconds: targetMs));
                          }
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _formatDuration(_position),
                            style: TextStyle(
                              fontSize: 10.5,
                              color: Colors.white.withOpacity(0.90),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.mic_rounded, size: 12, color: Colors.white.withOpacity(0.85)),
                              const SizedBox(width: 3),
                              Text(
                                _duration > Duration.zero ? _formatDuration(_duration) : 'Áudio',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.white.withOpacity(0.85),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(width: 8),
                              // Botão de Velocidade do Áudio estilo iOS Liquid Glass (1x, 1.5x, 2x)
                              GestureDetector(
                                onTap: _cyclePlaybackRate,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.14),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: Colors.white.withOpacity(0.25), width: 0.8),
                                  ),
                                  child: Text(
                                    _playbackRate == 1.0 ? '1x' : (_playbackRate == 1.5 ? '1.5x' : '2x'),
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

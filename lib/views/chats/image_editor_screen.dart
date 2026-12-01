import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:image/image.dart' as img;

class ImageEditorResult {
  final File file;
  final String caption;

  ImageEditorResult({required this.file, required this.caption});
}

class DrawingStroke {
  final List<Offset> points;
  final Color color;
  final double strokeWidth;

  DrawingStroke({
    required this.points,
    required this.color,
    required this.strokeWidth,
  });
}

enum _CropHandle {
  none,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  top,
  bottom,
  left,
  right,
  center,
}

class ImageEditorScreen extends StatefulWidget {
  final File imageFile;
  final String initialCaption;

  const ImageEditorScreen({
    Key? key,
    required this.imageFile,
    this.initialCaption = '',
  }) : super(key: key);

  @override
  State<ImageEditorScreen> createState() => _ImageEditorScreenState();
}

class _ImageEditorScreenState extends State<ImageEditorScreen> {
  late Uint8List _imageBytes;
  bool _isLoading = true;
  bool _isProcessing = false;

  // Modos de edição
  bool _isDrawingMode = false;
  bool _isCroppingMode = false;

  // Rotação acumulada (0, 90, 180, 270)
  int _rotationAngle = 0;

  // Desenho (Pincel)
  final List<DrawingStroke> _strokes = [];
  DrawingStroke? _currentStroke;
  Color _selectedColor = const Color(0xFFEF4444); // Vermelho padrão
  double _strokeWidth = 4.0;

  final List<Color> _availableColors = [
    Colors.white,
    Colors.black,
    const Color(0xFFEF4444), // Vermelho
    const Color(0xFFF97316), // Laranja
    const Color(0xFFEAB308), // Amarelo
    const Color(0xFF10B981), // Verde
    const Color(0xFF06B6D4), // Ciano
    const Color(0xFF3B82F6), // Azul
    const Color(0xFFA855F7), // Roxo
  ];

  // Recorte (Crop)
  Rect? _cropRect;
  Size? _displayedImageSize;
  Offset? _displayedImageOffset;
  _CropHandle _activeCropHandle = _CropHandle.none;
  final GlobalKey _canvasKey = GlobalKey();

  _CropHandle _getHitCropHandle(Offset pos) {
    if (_cropRect == null) return _CropHandle.none;
    const double hitRadius = 45.0;

    // 1. Cantos têm maior prioridade
    if ((pos - _cropRect!.topLeft).distance <= hitRadius) return _CropHandle.topLeft;
    if ((pos - _cropRect!.topRight).distance <= hitRadius) return _CropHandle.topRight;
    if ((pos - _cropRect!.bottomLeft).distance <= hitRadius) return _CropHandle.bottomLeft;
    if ((pos - _cropRect!.bottomRight).distance <= hitRadius) return _CropHandle.bottomRight;

    // 2. Bordas
    if ((pos.dy - _cropRect!.top).abs() <= hitRadius && pos.dx >= _cropRect!.left && pos.dx <= _cropRect!.right) {
      return _CropHandle.top;
    }
    if ((pos.dy - _cropRect!.bottom).abs() <= hitRadius && pos.dx >= _cropRect!.left && pos.dx <= _cropRect!.right) {
      return _CropHandle.bottom;
    }
    if ((pos.dx - _cropRect!.left).abs() <= hitRadius && pos.dy >= _cropRect!.top && pos.dy <= _cropRect!.bottom) {
      return _CropHandle.left;
    }
    if ((pos.dx - _cropRect!.right).abs() <= hitRadius && pos.dy >= _cropRect!.top && pos.dy <= _cropRect!.bottom) {
      return _CropHandle.right;
    }

    // 3. Área interna (arrastar toda a caixa de corte)
    if (_cropRect!.contains(pos)) {
      return _CropHandle.center;
    }

    return _CropHandle.none;
  }

  // Legenda
  late TextEditingController _captionController;
  final GlobalKey _repaintBoundaryKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _captionController = TextEditingController(text: widget.initialCaption);
    _loadImage();
  }

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  Future<void> _loadImage() async {
    try {
      final bytes = await widget.imageFile.readAsBytes();
      setState(() {
        _imageBytes = bytes;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao carregar imagem: $e')),
        );
      }
    }
  }

  // Gira a imagem em 90 graus
  void _rotateClockwise() {
    setState(() {
      _rotationAngle = (_rotationAngle + 90) % 360;
      _strokes.clear(); // Limpa desenhos se girar para manter proporções
    });
  }

  // Desfazer último traço
  void _undoStroke() {
    if (_strokes.isNotEmpty) {
      setState(() {
        _strokes.removeLast();
      });
    }
  }

  // Limpar todos os traços
  void _clearStrokes() {
    if (_strokes.isNotEmpty) {
      setState(() {
        _strokes.clear();
      });
    }
  }

  // Iniciar / Concluir modo de Recorte
  void _toggleCropMode() {
    setState(() {
      if (_isCroppingMode) {
        _applyCrop();
        _isCroppingMode = false;
      } else {
        _isCroppingMode = true;
        _isDrawingMode = false;
        // Inicializa cropRect para 80% do centro
        if (_displayedImageSize != null && _displayedImageOffset != null) {
          final w = _displayedImageSize!.width;
          final h = _displayedImageSize!.height;
          final marginX = w * 0.1;
          final marginY = h * 0.1;
          _cropRect = Rect.fromLTWH(
            _displayedImageOffset!.dx + marginX,
            _displayedImageOffset!.dy + marginY,
            w - (marginX * 2),
            h - (marginY * 2),
          );
        }
      }
    });
  }

  Future<void> _applyCrop() async {
    if (_cropRect == null || _displayedImageSize == null || _displayedImageOffset == null) return;

    setState(() => _isProcessing = true);

    try {
      // Decodifica a imagem original (ou com rotação)
      var decoded = img.decodeImage(_imageBytes);
      if (decoded != null) {
        if (_rotationAngle != 0) {
          decoded = img.copyRotate(decoded, angle: _rotationAngle);
          _rotationAngle = 0;
        }

        final imgW = decoded.width;
        final imgH = decoded.height;

        final dispW = _displayedImageSize!.width;
        final dispH = _displayedImageSize!.height;
        final dispX = _displayedImageOffset!.dx;
        final dispY = _displayedImageOffset!.dy;

        // Converte coordenadas da tela para coordenadas reais da imagem
        final relX = ((_cropRect!.left - dispX) / dispW).clamp(0.0, 1.0);
        final relY = ((_cropRect!.top - dispY) / dispH).clamp(0.0, 1.0);
        final relW = (_cropRect!.width / dispW).clamp(0.0, 1.0);
        final relH = (_cropRect!.height / dispH).clamp(0.0, 1.0);

        final cropX = (relX * imgW).toInt();
        final cropY = (relY * imgH).toInt();
        final cropW = (relW * imgW).toInt().clamp(10, imgW - cropX);
        final cropH = (relH * imgH).toInt().clamp(10, imgH - cropY);

        final cropped = img.copyCrop(decoded, x: cropX, y: cropY, width: cropW, height: cropH);
        final newBytes = Uint8List.fromList(img.encodeJpg(cropped, quality: 92));

        setState(() {
          _imageBytes = newBytes;
          _strokes.clear();
          _cropRect = null;
        });
      }
    } catch (e) {
      debugPrint('Erro ao recortar imagem: $e');
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // Salvar imagem final e enviar
  Future<void> _handleFinishAndSend() async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);

    try {
      Uint8List finalBytes;

      // Se há desenhos na tela, capturamos o RepaintBoundary
      if (_strokes.isNotEmpty) {
        final boundary = _repaintBoundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
        if (boundary != null) {
          final uiImage = await boundary.toImage(pixelRatio: 2.0);
          final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
          if (byteData != null) {
            finalBytes = byteData.buffer.asUint8List();
          } else {
            finalBytes = _imageBytes;
          }
        } else {
          finalBytes = _imageBytes;
        }
      } else if (_rotationAngle != 0) {
        // Apenas rotação sem desenhos
        var decoded = img.decodeImage(_imageBytes);
        if (decoded != null) {
          decoded = img.copyRotate(decoded, angle: _rotationAngle);
          finalBytes = Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
        } else {
          finalBytes = _imageBytes;
        }
      } else {
        finalBytes = _imageBytes;
      }

      // Salva em arquivo temporário
      final tempDir = await getTemporaryDirectory();
      final ext = p.extension(widget.imageFile.path).isNotEmpty ? p.extension(widget.imageFile.path) : '.jpg';
      final fileName = 'edited_${DateTime.now().millisecondsSinceEpoch}$ext';
      final savedFile = File(p.join(tempDir.path, fileName));
      await savedFile.writeAsBytes(finalBytes);

      if (!mounted) return;

      Navigator.pop(
        context,
        ImageEditorResult(
          file: savedFile,
          caption: _captionController.text.trim(),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao salvar imagem editada: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8))),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            // Área Central da Imagem com Desenho / Rotação
            Positioned.fill(
              child: Column(
                children: [
                  // Barra Superior de Ferramentas
                  _buildTopBar(),

                  // Seletor de cores quando modo de desenho ativo
                  if (_isDrawingMode) _buildDrawingToolbar(),

                  // Barra de proporções quando modo de recorte ativo
                  if (_isCroppingMode) _buildCropToolbar(),

                  // Imagem no centro
                  Expanded(
                    child: Center(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          return _buildImageCanvas(constraints);
                        },
                      ),
                    ),
                  ),

                  // Barra Inferior com Legenda e Botão de Enviar
                  _buildBottomBar(),
                ],
              ),
            ),

            // Loading overlay durante processamento
            if (_isProcessing)
              Container(
                color: Colors.black54,
                child: const Center(
                  child: CircularProgressIndicator(color: Color(0xFF38BDF8)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      color: Colors.black.withOpacity(0.6),
      child: Row(
        children: [
          // Fechar / Cancelar
          IconButton(
            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 26),
            onPressed: () => Navigator.pop(context),
            tooltip: 'Cancelar',
          ),
          const Spacer(),

          // Botão Girar
          IconButton(
            icon: const Icon(Icons.rotate_right_rounded, color: Colors.white, size: 26),
            onPressed: _rotateClockwise,
            tooltip: 'Girar 90°',
          ),

          // Botão Recortar
          IconButton(
            icon: Icon(
              _isCroppingMode ? Icons.check_rounded : Icons.crop_rounded,
              color: _isCroppingMode ? const Color(0xFF10B981) : Colors.white,
              size: 26,
            ),
            onPressed: _toggleCropMode,
            tooltip: _isCroppingMode ? 'Aplicar Recorte' : 'Recortar',
          ),

          // Botão Pincel / Desenhar
          IconButton(
            icon: Icon(
              Icons.draw_rounded,
              color: _isDrawingMode ? const Color(0xFF38BDF8) : Colors.white,
              size: 26,
            ),
            onPressed: () {
              setState(() {
                _isDrawingMode = !_isDrawingMode;
                _isCroppingMode = false;
              });
            },
            tooltip: 'Desenhar',
          ),

          // Botão Desfazer (se houver traços)
          if (_strokes.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.undo_rounded, color: Colors.white, size: 24),
              onPressed: _undoStroke,
              tooltip: 'Desfazer traço',
            ),

          // Botão Limpar Desenhos
          if (_strokes.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded, color: Color(0xFFEF4444), size: 24),
              onPressed: _clearStrokes,
              tooltip: 'Limpar tudo',
            ),
        ],
      ),
    );
  }

  Widget _buildDrawingToolbar() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      color: const Color(0xFF1E293B).withOpacity(0.9),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Cores disponíveis
          ...List.generate(_availableColors.length, (index) {
            final color = _availableColors[index];
            final isSelected = _selectedColor == color;
            return GestureDetector(
              onTap: () => setState(() => _selectedColor = color),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: isSelected ? 28 : 22,
                height: isSelected ? 28 : 22,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected ? Colors.white : Colors.white24,
                    width: isSelected ? 2.5 : 1.2,
                  ),
                  boxShadow: isSelected
                      ? [BoxShadow(color: color.withOpacity(0.6), blurRadius: 6, spreadRadius: 1)]
                      : null,
                ),
              ),
            );
          }),
          const SizedBox(width: 8),
          // Seletor de espessura (3 pontinhos: fino, médio, grosso)
          GestureDetector(
            onTap: () {
              setState(() {
                if (_strokeWidth == 3.0) {
                  _strokeWidth = 6.0;
                } else if (_strokeWidth == 6.0) {
                  _strokeWidth = 10.0;
                } else {
                  _strokeWidth = 3.0;
                }
              });
            },
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.white12,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Container(
                    width: _strokeWidth,
                    height: _strokeWidth,
                    decoration: BoxDecoration(color: _selectedColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.line_weight_rounded, color: Colors.white70, size: 16),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _setCropAspectRatio(double? ratio) {
    if (_displayedImageSize == null || _displayedImageOffset == null) return;
    final w = _displayedImageSize!.width;
    final h = _displayedImageSize!.height;
    final offX = _displayedImageOffset!.dx;
    final offY = _displayedImageOffset!.dy;

    if (ratio == null) {
      final marginX = w * 0.08;
      final marginY = h * 0.08;
      setState(() {
        _cropRect = Rect.fromLTWH(offX + marginX, offY + marginY, w - (marginX * 2), h - (marginY * 2));
      });
      return;
    }

    double cropW, cropH;
    if (w / h > ratio) {
      cropH = h * 0.85;
      cropW = cropH * ratio;
    } else {
      cropW = w * 0.85;
      cropH = cropW / ratio;
    }

    final left = offX + (w - cropW) / 2;
    final top = offY + (h - cropH) / 2;

    setState(() {
      _cropRect = Rect.fromLTWH(left, top, cropW, cropH);
    });
  }

  Widget _buildCropRatioChip(String label, double? ratio) {
    return GestureDetector(
      onTap: () => _setCropAspectRatio(ratio),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF38BDF8), width: 0.8),
        ),
        child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
      ),
    );
  }

  Widget _buildCropToolbar() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
      color: const Color(0xFF1E293B).withOpacity(0.95),
      child: Row(
        children: [
          _buildCropRatioChip('Livre', null),
          const SizedBox(width: 6),
          _buildCropRatioChip('1:1', 1.0),
          const SizedBox(width: 6),
          _buildCropRatioChip('4:3', 4.0 / 3.0),
          const SizedBox(width: 6),
          _buildCropRatioChip('16:9', 16.0 / 9.0),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.close_rounded, color: Color(0xFFEF4444), size: 22),
            onPressed: () => setState(() {
              _isCroppingMode = false;
              _cropRect = null;
            }),
            tooltip: 'Cancelar',
          ),
          IconButton(
            icon: const Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 24),
            onPressed: () {
              _applyCrop();
              setState(() => _isCroppingMode = false);
            },
            tooltip: 'Confirmar corte',
          ),
        ],
      ),
    );
  }

  Widget _buildImageCanvas(BoxConstraints constraints) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (details) {
        if (_isCroppingMode && _cropRect != null) {
          _activeCropHandle = _getHitCropHandle(details.localPosition);
        } else if (_isDrawingMode) {
          final localPos = details.localPosition;
          setState(() {
            _currentStroke = DrawingStroke(
              points: [localPos],
              color: _selectedColor,
              strokeWidth: _strokeWidth,
            );
            _strokes.add(_currentStroke!);
          });
        }
      },
      onPanUpdate: (details) {
        if (_isCroppingMode && _cropRect != null && _activeCropHandle != _CropHandle.none) {
          final dx = details.delta.dx;
          final dy = details.delta.dy;

          final boundLeft = _displayedImageOffset?.dx ?? 0.0;
          final boundTop = _displayedImageOffset?.dy ?? 0.0;
          final boundRight = boundLeft + (_displayedImageSize?.width ?? 400.0);
          final boundBottom = boundTop + (_displayedImageSize?.height ?? 600.0);
          const minSize = 45.0;

          double left = _cropRect!.left;
          double top = _cropRect!.top;
          double right = _cropRect!.right;
          double bottom = _cropRect!.bottom;

          switch (_activeCropHandle) {
            case _CropHandle.topLeft:
              left = (left + dx).clamp(boundLeft, right - minSize);
              top = (top + dy).clamp(boundTop, bottom - minSize);
              break;
            case _CropHandle.topRight:
              right = (right + dx).clamp(left + minSize, boundRight);
              top = (top + dy).clamp(boundTop, bottom - minSize);
              break;
            case _CropHandle.bottomLeft:
              left = (left + dx).clamp(boundLeft, right - minSize);
              bottom = (bottom + dy).clamp(top + minSize, boundBottom);
              break;
            case _CropHandle.bottomRight:
              right = (right + dx).clamp(left + minSize, boundRight);
              bottom = (bottom + dy).clamp(top + minSize, boundBottom);
              break;
            case _CropHandle.top:
              top = (top + dy).clamp(boundTop, bottom - minSize);
              break;
            case _CropHandle.bottom:
              bottom = (bottom + dy).clamp(top + minSize, boundBottom);
              break;
            case _CropHandle.left:
              left = (left + dx).clamp(boundLeft, right - minSize);
              break;
            case _CropHandle.right:
              right = (right + dx).clamp(left + minSize, boundRight);
              break;
            case _CropHandle.center:
              final w = right - left;
              final h = bottom - top;
              left = (left + dx).clamp(boundLeft, boundRight - w);
              top = (top + dy).clamp(boundTop, boundBottom - h);
              right = left + w;
              bottom = top + h;
              break;
            case _CropHandle.none:
              break;
          }

          setState(() {
            _cropRect = Rect.fromLTRB(left, top, right, bottom);
          });
        } else if (_isDrawingMode && _currentStroke != null) {
          setState(() {
            _currentStroke!.points.add(details.localPosition);
          });
        }
      },
      onPanEnd: (details) {
        if (_isCroppingMode) {
          _activeCropHandle = _CropHandle.none;
        } else if (_isDrawingMode) {
          setState(() {
            _currentStroke = null;
          });
        }
      },
      child: RepaintBoundary(
        key: _repaintBoundaryKey,
        child: Stack(
          key: _canvasKey,
          alignment: Alignment.center,
          children: [
            // Imagem rotacionada
            RotatedBox(
              quarterTurns: _rotationAngle ~/ 90,
              child: Image.memory(
                _imageBytes,
                fit: BoxFit.contain,
                frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) {
                      final canvasBox = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
                      final renderBox = context.findRenderObject() as RenderBox?;
                      if (canvasBox != null && renderBox != null && renderBox.hasSize) {
                        final size = renderBox.size;
                        final offset = renderBox.localToGlobal(Offset.zero, ancestor: canvasBox);
                        if (_displayedImageSize != size || _displayedImageOffset != offset) {
                          setState(() {
                            _displayedImageSize = size;
                            _displayedImageOffset = offset;
                          });
                        }
                      }
                    }
                  });
                  return child;
                },
              ),
            ),

            // Camada de Desenho (Pincel)
            Positioned.fill(
              child: CustomPaint(
                painter: _DoodlePainter(strokes: _strokes),
              ),
            ),

            // Máscara de Recorte interativa
            if (_isCroppingMode && _cropRect != null)
              Positioned.fill(
                child: CustomPaint(
                  painter: _CropOverlayPainter(
                    cropRect: _cropRect!,
                    activeHandle: _activeCropHandle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      color: Colors.black.withOpacity(0.85),
      child: Row(
        children: [
          // Campo de Legenda
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.add_photo_alternate_rounded, color: Color(0xFF94A3B8), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _captionController,
                      style: const TextStyle(color: Colors.white, fontSize: 14.5),
                      decoration: const InputDecoration(
                        hintText: 'Adicionar legenda...',
                        hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 14),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                      ),
                      maxLines: 4,
                      minLines: 1,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),

          // Botão Enviar (Estilo WhatsApp)
          GestureDetector(
            onTap: _handleFinishAndSend,
            child: Container(
              width: 48,
              height: 48,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF10B981), Color(0xFF059669)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x6610B981),
                    blurRadius: 10,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: const Icon(Icons.send_rounded, color: Colors.white, size: 22),
            ),
          ),
        ],
      ),
    );
  }
}

// Pintor dos traços de desenho à mão livre
class _DoodlePainter extends CustomPainter {
  final List<DrawingStroke> strokes;

  _DoodlePainter({required this.strokes});

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;

      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      if (stroke.points.length == 1) {
        canvas.drawCircle(stroke.points[0], stroke.strokeWidth / 2, paint..style = PaintingStyle.fill);
      } else {
        final path = Path();
        path.moveTo(stroke.points[0].dx, stroke.points[0].dy);
        for (int i = 1; i < stroke.points.length; i++) {
          path.lineTo(stroke.points[i].dx, stroke.points[i].dy);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DoodlePainter oldDelegate) => true;
}

// Pintor da máscara de corte com grade 3x3 e alças táteis nos cantos
class _CropOverlayPainter extends CustomPainter {
  final Rect cropRect;
  final _CropHandle activeHandle;

  _CropOverlayPainter({required this.cropRect, this.activeHandle = _CropHandle.none});

  @override
  void paint(Canvas canvas, Size size) {
    final backgroundPaint = Paint()..color = Colors.black54;

    // Desenha escurecimento fora do cropRect
    final fullRect = Rect.fromLTWH(0, 0, size.width, size.height);
    final path = Path()
      ..addRect(fullRect)
      ..addRect(cropRect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(path, backgroundPaint);

    // Borda branca da área de corte
    final borderPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;
    canvas.drawRect(cropRect, borderPaint);

    // Grade 3x3 sutil
    final gridPaint = Paint()
      ..color = Colors.white38
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;

    final cellW = cropRect.width / 3;
    final cellH = cropRect.height / 3;

    canvas.drawLine(Offset(cropRect.left + cellW, cropRect.top), Offset(cropRect.left + cellW, cropRect.bottom), gridPaint);
    canvas.drawLine(Offset(cropRect.left + (cellW * 2), cropRect.top), Offset(cropRect.left + (cellW * 2), cropRect.bottom), gridPaint);
    canvas.drawLine(Offset(cropRect.left, cropRect.top + cellH), Offset(cropRect.right, cropRect.top + cellH), gridPaint);
    canvas.drawLine(Offset(cropRect.left, cropRect.top + (cellH * 2)), Offset(cropRect.right, cropRect.top + (cellH * 2)), gridPaint);

    // Cantos grossos de corte estilo WhatsApp
    final cornerPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.square
      ..style = PaintingStyle.stroke;

    const cornerLen = 22.0;

    // Top-Left
    canvas.drawLine(Offset(cropRect.left, cropRect.top), Offset(cropRect.left + cornerLen, cropRect.top), cornerPaint);
    canvas.drawLine(Offset(cropRect.left, cropRect.top), Offset(cropRect.left, cropRect.top + cornerLen), cornerPaint);

    // Top-Right
    canvas.drawLine(Offset(cropRect.right, cropRect.top), Offset(cropRect.right - cornerLen, cropRect.top), cornerPaint);
    canvas.drawLine(Offset(cropRect.right, cropRect.top), Offset(cropRect.right, cropRect.top + cornerLen), cornerPaint);

    // Bottom-Left
    canvas.drawLine(Offset(cropRect.left, cropRect.bottom), Offset(cropRect.left + cornerLen, cropRect.bottom), cornerPaint);
    canvas.drawLine(Offset(cropRect.left, cropRect.bottom), Offset(cropRect.left, cropRect.bottom - cornerLen), cornerPaint);

    // Bottom-Right
    canvas.drawLine(Offset(cropRect.right, cropRect.bottom), Offset(cropRect.right - cornerLen, cropRect.bottom), cornerPaint);
    canvas.drawLine(Offset(cropRect.right, cropRect.bottom), Offset(cropRect.right, cropRect.bottom + cornerLen), cornerPaint);

    // Alças circulares táteis e visíveis nos 4 cantos para deixar 100% evidente onde tocar e arrastar
    final corners = [
      MapEntry(_CropHandle.topLeft, cropRect.topLeft),
      MapEntry(_CropHandle.topRight, cropRect.topRight),
      MapEntry(_CropHandle.bottomLeft, cropRect.bottomLeft),
      MapEntry(_CropHandle.bottomRight, cropRect.bottomRight),
    ];

    for (final entry in corners) {
      final isDragged = activeHandle == entry.key;
      final radius = isDragged ? 12.0 : 9.0;

      // Sombra
      canvas.drawCircle(
        entry.value,
        radius + 1.5,
        Paint()..color = Colors.black45..style = PaintingStyle.fill,
      );

      // Preenchimento branco
      canvas.drawCircle(
        entry.value,
        radius,
        Paint()..color = Colors.white..style = PaintingStyle.fill,
      );

      // Borda azul celeste / ativa
      canvas.drawCircle(
        entry.value,
        radius,
        Paint()
          ..color = isDragged ? const Color(0xFF38BDF8) : const Color(0xFF0284C7)
          ..strokeWidth = isDragged ? 3.0 : 2.0
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) =>
      oldDelegate.cropRect != cropRect || oldDelegate.activeHandle != activeHandle;
}

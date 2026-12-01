import 'dart:io';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_compress/video_compress.dart';

class MediaCompressService {
  /// Compacta imagem redimensionando para no máximo 1600px e salvando com qualidade 78% (estilo WhatsApp)
  static Future<File> compressImage(File file, {int maxWidth = 1600, int quality = 78}) async {
    try {
      final ext = p.extension(file.path).toLowerCase();
      if (!['.jpg', '.jpeg', '.png', '.webp'].contains(ext)) {
        return file;
      }

      final bytes = await file.readAsBytes();
      final originalImage = img.decodeImage(bytes);
      if (originalImage == null) return file;

      img.Image processed = originalImage;
      // Redimensiona proporcionalmente se a largura ou altura ultrapassar 1600px
      if (originalImage.width > maxWidth || originalImage.height > maxWidth) {
        if (originalImage.width > originalImage.height) {
          processed = img.copyResize(originalImage, width: maxWidth);
        } else {
          processed = img.copyResize(originalImage, height: maxWidth);
        }
      }

      final compressedBytes = img.encodeJpg(processed, quality: quality);

      final tempDir = await getTemporaryDirectory();
      final targetPath = '${tempDir.path}/compressed_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final compressedFile = File(targetPath);
      await compressedFile.writeAsBytes(compressedBytes);

      // Se o arquivo compactado for menor, retorna ele; caso contrário, mantém o original
      if (await compressedFile.length() < await file.length()) {
        return compressedFile;
      }
      return file;
    } catch (_) {
      return file;
    }
  }

  /// Compacta vídeo no formato MP4 padrão WhatsApp (resolução média H.264)
  static Future<File> compressVideo(File file) async {
    try {
      final ext = p.extension(file.path).toLowerCase();
      if (!['.mp4', '.mov', '.mkv', '.avi', '.webm'].contains(ext)) {
        return file;
      }

      final mediaInfo = await VideoCompress.compressVideo(
        file.path,
        quality: VideoQuality.MediumQuality,
        deleteOrigin: false,
        includeAudio: true,
      );

      if (mediaInfo != null && mediaInfo.file != null) {
        final compressedFile = mediaInfo.file!;
        if (await compressedFile.length() < await file.length()) {
          return compressedFile;
        }
      }
      return file;
    } catch (_) {
      return file;
    }
  }
}

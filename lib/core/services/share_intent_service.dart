import 'dart:async';
import 'package:flutter/services.dart';

class SharedMediaItem {
  final String type; // 'file' ou 'text'
  final String? path;
  final String? name;
  final String? mimeType;
  final String? text;

  SharedMediaItem({
    required this.type,
    this.path,
    this.name,
    this.mimeType,
    this.text,
  });

  factory SharedMediaItem.fromMap(Map<dynamic, dynamic> map) {
    return SharedMediaItem(
      type: map['type']?.toString() ?? 'file',
      path: map['path']?.toString(),
      name: map['name']?.toString(),
      mimeType: map['mimeType']?.toString(),
      text: map['text']?.toString(),
    );
  }

  SharedMediaItem copyWith({
    String? type,
    String? path,
    String? name,
    String? mimeType,
    String? text,
  }) {
    return SharedMediaItem(
      type: type ?? this.type,
      path: path ?? this.path,
      name: name ?? this.name,
      mimeType: mimeType ?? this.mimeType,
      text: text ?? this.text,
    );
  }

  bool get isImage {
    final lowerMime = mimeType?.toLowerCase();
    if (lowerMime != null && lowerMime.startsWith('image/')) return true;
    final lowerPath = (path ?? name ?? '').toLowerCase();
    return lowerPath.endsWith('.png') ||
        lowerPath.endsWith('.jpg') ||
        lowerPath.endsWith('.jpeg') ||
        lowerPath.endsWith('.webp') ||
        lowerPath.endsWith('.bmp') ||
        lowerPath.endsWith('.heic');
  }

  bool get isVideo {
    final lowerMime = mimeType?.toLowerCase();
    if (lowerMime != null && lowerMime.startsWith('video/')) return true;
    final lowerPath = (path ?? name ?? '').toLowerCase();
    return lowerPath.endsWith('.mp4') ||
        lowerPath.endsWith('.mov') ||
        lowerPath.endsWith('.mkv') ||
        lowerPath.endsWith('.avi');
  }

  bool get isAudio {
    final lowerMime = mimeType?.toLowerCase();
    if (lowerMime != null && lowerMime.startsWith('audio/')) return true;
    final lowerPath = (path ?? name ?? '').toLowerCase();
    return lowerPath.endsWith('.ogg') ||
        lowerPath.endsWith('.mp3') ||
        lowerPath.endsWith('.wav') ||
        lowerPath.endsWith('.m4a');
  }
}

class ShareIntentService {
  static const MethodChannel _channel = MethodChannel('com.chatwoot.helper/share');
  static void Function(List<SharedMediaItem>)? _onSharedMediaReceived;

  static void initialize(void Function(List<SharedMediaItem>) callback) {
    _onSharedMediaReceived = callback;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedMediaReceived') {
        final raw = call.arguments;
        if (raw is List) {
          final items = raw
              .whereType<Map>()
              .map((m) => SharedMediaItem.fromMap(m))
              .toList();
          if (items.isNotEmpty) {
            _onSharedMediaReceived?.call(items);
          }
        }
      }
    });
  }

  static Future<List<SharedMediaItem>> getInitialSharedMedia() async {
    try {
      final raw = await _channel.invokeMethod('getSharedMedia');
      if (raw is List) {
        return raw
            .whereType<Map>()
            .map((m) => SharedMediaItem.fromMap(m))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> clearSharedMedia() async {
    try {
      await _channel.invokeMethod('clearSharedMedia');
    } catch (_) {}
  }
}

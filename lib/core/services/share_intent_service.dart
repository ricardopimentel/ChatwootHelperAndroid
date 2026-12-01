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

  bool get isImage =>
      (mimeType != null && mimeType!.startsWith('image/')) ||
      (path != null && (path!.endsWith('.png') || path!.endsWith('.jpg') || path!.endsWith('.jpeg') || path!.endsWith('.webp')));

  bool get isVideo =>
      (mimeType != null && mimeType!.startsWith('video/')) ||
      (path != null && (path!.endsWith('.mp4') || path!.endsWith('.mov') || path!.endsWith('.mkv') || path!.endsWith('.avi')));

  bool get isAudio =>
      (mimeType != null && mimeType!.startsWith('audio/')) ||
      (path != null && (path!.endsWith('.ogg') || path!.endsWith('.mp3') || path!.endsWith('.wav') || path!.endsWith('.m4a')));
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

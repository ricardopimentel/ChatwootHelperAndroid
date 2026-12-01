import 'package:audioplayers/audioplayers.dart';

class AudioFeedbackService {
  static final AudioPlayer _player = AudioPlayer();
  static bool _soundEnabled = true;

  static void setSoundEnabled(bool enabled) {
    _soundEnabled = enabled;
  }

  /// Som característico de envio de mensagem dentro do chat (estilo WhatsApp)
  static Future<void> playSendSound() async {
    if (!_soundEnabled) return;
    try {
      await _player.stop();
      await _player.play(AssetSource('audio/message_send.wav'), volume: 0.7);
    } catch (_) {}
  }

  /// Som sutil característico de mensagem recebida com o chat aberto
  static Future<void> playReceiveSound() async {
    if (!_soundEnabled) return;
    try {
      await _player.stop();
      await _player.play(AssetSource('audio/message_receive.wav'), volume: 0.8);
    } catch (_) {}
  }
}

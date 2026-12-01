import 'package:google_generative_ai/google_generative_ai.dart';
import '../core/storage/storage_service.dart';

class GeminiService {
  static Future<GenerativeModel?> _getModel() async {
    final apiKey = await StorageService.getGeminiKey();
    if (apiKey == null || apiKey.isEmpty) return null;

    return GenerativeModel(
      model: 'gemini-1.5-flash',
      apiKey: apiKey,
      generationConfig: GenerationConfig(
        temperature: 0.7,
        maxOutputTokens: 600,
      ),
    );
  }

  /// Gera uma sugestão de resposta com base no que o atendente precisa comunicar
  static Future<String?> generateReply({
    required String prompt,
    String? contactName,
  }) async {
    try {
      final model = await _getModel();
      if (model == null) return null;

      final systemInstruction = '''
Você é um assistente de atendimento ao cliente profissional, educado e empático.
Crie uma resposta adequada para enviar via WhatsApp / Chatwoot.
O nome do cliente é: ${contactName ?? 'Cliente'}.
O texto deve ser direto, claro, cordial e pronto para envio, sem introduções ou explicações do modelo.
Instrução do atendente: $prompt
''';

      final response = await model.generateContent([Content.text(systemInstruction)]);
      return response.text?.trim();
    } catch (e) {
      return null;
    }
  }

  /// Melhora ou corrige o texto digitado (formal, simpático ou correção gramatical)
  static Future<String?> improveText({
    required String text,
    required String mode, // 'formal', 'friendly', 'direct', 'grammar'
  }) async {
    try {
      final model = await _getModel();
      if (model == null) return null;

      String instruction;
      switch (mode) {
        case 'formal':
          instruction = 'Reescreva a mensagem abaixo em tom formal e profissional de atendimento:';
          break;
        case 'friendly':
          instruction = 'Reescreva a mensagem abaixo em tom caloroso, amigável e solícito:';
          break;
        case 'direct':
          instruction = 'Reescreva a mensagem abaixo de forma direta, concisa e objetiva:';
          break;
        default:
          instruction = 'Corrija apenas erros de gramática, pontuação e concordância, mantendo o tom original:';
      }

      final prompt = '$instruction\n\n"$text"\n\nRetorne apenas o texto corrigido, sem aspas ou introdução.';
      final response = await model.generateContent([Content.text(prompt)]);
      return response.text?.trim();
    } catch (e) {
      return null;
    }
  }
}

import 'package:dio/dio.dart';
import '../core/storage/storage_service.dart';
import '../models/message.dart';

class GeminiResult {
  final String? text;
  final String? error;

  const GeminiResult({this.text, this.error});

  bool get isSuccess => text != null && text!.isNotEmpty && error == null;
}

class GeminiService {
  /// Mesma cadeia resiliente de modelos utilizada na extensão Chrome do Chatwoot Helper.
  static const List<String> _models = [
    'gemini-2.5-flash',
    'gemini-2.0-flash',
    'gemini-2.0-flash-lite',
    'gemini-1.5-flash',
    'gemini-1.5-pro',
  ];

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 35),
      validateStatus: (status) => status != null && status < 600,
    ),
  );

  /// Chama a API REST oficial do Google Gemini com fallback automático entre modelos.
  static Future<GeminiResult> callApi({
    required String prompt,
    String? overrideApiKey,
  }) async {
    final rawKey = overrideApiKey ?? await StorageService.getGeminiKey();
    final apiKey = rawKey?.trim() ?? '';
    if (apiKey.isEmpty) {
      return const GeminiResult(
        error: 'Configure sua Gemini API Key na aba Ajustes para usar a IA.',
      );
    }

    String lastErrMsg = '';
    int? lastStatus;

    for (final modelName in _models) {
      try {
        final endpoint =
            'https://generativelanguage.googleapis.com/v1beta/models/$modelName:generateContent';

        final response = await _dio.post<Map<String, dynamic>>(
          endpoint,
          queryParameters: {'key': apiKey},
          options: Options(
            headers: const {'Content-Type': 'application/json'},
          ),
          data: {
            'contents': [
              {
                'parts': [
                  {'text': prompt},
                ],
              },
            ],
          },
        );

        final status = response.statusCode ?? 0;
        lastStatus = status;

        if (status >= 200 && status < 300) {
          final data = response.data;
          final candidates = data?['candidates'];
          if (candidates is List && candidates.isNotEmpty) {
            final first = candidates.first;
            final content = first is Map ? first['content'] : null;
            final parts = content is Map ? content['parts'] : null;
            if (parts is List && parts.isNotEmpty) {
              final buffer = StringBuffer();
              for (final part in parts) {
                if (part is Map && part['text'] is String) {
                  buffer.write(part['text'] as String);
                }
              }
              var text = buffer.toString().trim();
              if (text.isNotEmpty) {
                if ((text.startsWith('"') && text.endsWith('"')) ||
                    (text.startsWith("'") && text.endsWith("'"))) {
                  text = text.substring(1, text.length - 1).trim();
                }
                return GeminiResult(text: text);
              }
            }
          }
          lastErrMsg = 'A IA retornou uma resposta vazia.';
        } else {
          final errMap = response.data?['error'];
          final msg = (errMap is Map && errMap['message'] != null)
              ? errMap['message'].toString()
              : 'HTTP $status';
          lastErrMsg = msg;

          final lowerMsg = msg.toLowerCase();
          // Chave inválida ou sem permissão: falha imediata sem aguardar todos os fallbacks
          if (status == 400 &&
              (lowerMsg.contains('api key') || lowerMsg.contains('api_key'))) {
            return const GeminiResult(
              error: 'Chave da API do Gemini inválida. Verifique em Ajustes.',
            );
          }
          if (status == 401 || status == 403) {
            return const GeminiResult(
              error:
                  'Acesso negado pela API do Gemini. Verifique sua chave em Ajustes.',
            );
          }

          if (status == 503 ||
              status == 429 ||
              lowerMsg.contains('high demand') ||
              lowerMsg.contains('quota') ||
              lowerMsg.contains('overloaded')) {
            await Future.delayed(const Duration(milliseconds: 400));
          }
        }
      } on DioException catch (e) {
        if (e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout) {
          lastErrMsg = 'Tempo limite excedido ao conectar com o Gemini.';
        } else if (e.type == DioExceptionType.connectionError) {
          lastErrMsg = 'Sem conexão com a internet para acessar a IA.';
          break;
        } else {
          lastErrMsg = e.message ?? 'Falha na conexão com a API do Gemini.';
        }
      } catch (e) {
        lastErrMsg = e.toString();
      }
    }

    final lowerErr = lastErrMsg.toLowerCase();
    if (lastStatus == 503 ||
        lastStatus == 429 ||
        lowerErr.contains('high demand') ||
        lowerErr.contains('quota') ||
        lowerErr.contains('overloaded')) {
      return const GeminiResult(
        error:
            'A IA do Gemini está com alta demanda temporária. Tente novamente em instantes!',
      );
    }

    return GeminiResult(
      error: lastErrMsg.isNotEmpty
          ? lastErrMsg
          : 'Falha na conexão com a API do Gemini.',
    );
  }

  /// Valida uma chave de API do Gemini (usado em Ajustes).
  static Future<GeminiResult> testApiKey(String apiKey) {
    return callApi(
      prompt: 'Responda apenas com: ok',
      overrideApiKey: apiKey,
    );
  }

  /// Função 1: Corrigir o texto já digitado pelo atendente (idêntica à extensão Chrome).
  static Future<GeminiResult> correctText(String rawText) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      return const GeminiResult(
        error: 'Digite uma mensagem no campo de texto antes de corrigir com IA.',
      );
    }

    final prompt = '''
Você é um especialista em comunicação e atendimento ao cliente em Português do Brasil (pt-BR).

Sua tarefa é aprimorar o seguinte rascunho de mensagem para torná-lo:
1. Extremamente claro, organizado e de fácil entendimento.
2. Com ortografia, gramática e pontuação impecáveis (pt-BR).
3. Em um tom altamente profissional, empático, cortês e objetivo para atendimento.

Instruções estritas:
- Mantenha a intenção e sentido original da mensagem.
- Reorganize a estrutura das frases para garantir máxima clareza se o texto for confuso.
- Não adicione comentários, saudações/despedidas extras ou aspas.
- Retorne APENAS o texto aprimorado final.

Rascunho: "$trimmed"''';

    return callApi(prompt: prompt);
  }

  /// Função 2: Compor uma resposta a partir da instrução do atendente (idêntica à extensão Chrome, com suporte opcional ao contexto recente da conversa).
  static Future<GeminiResult> composeReply({
    required String instruction,
    List<Message>? recentMessages,
    String? contactName,
    bool includeContext = true,
  }) async {
    final trimmed = instruction.trim();
    if (trimmed.isEmpty) {
      return const GeminiResult(
        error: 'Informe como deseja que a IA escreva a resposta.',
      );
    }

    String contextBlock = '';
    if (includeContext && recentMessages != null && recentMessages.isNotEmpty) {
      final relevant = recentMessages
          .where((m) =>
              !m.isPrivate &&
              !m.isActivity &&
              m.content.trim().isNotEmpty)
          .toList();
      if (relevant.isNotEmpty) {
        final slice = relevant.length > 6
            ? relevant.sublist(relevant.length - 6)
            : relevant;
        final lines = slice.map((m) {
          final role = m.isIncoming
              ? (contactName != null && contactName.trim().isNotEmpty
                  ? 'Cliente (${contactName.trim()})'
                  : 'Cliente')
              : 'Atendente';
          final text = m.content.trim().replaceAll('\n', ' ');
          final compact = text.length > 260 ? '${text.substring(0, 260)}...' : text;
          return '- $role: $compact';
        }).join('\n');
        contextBlock = '''

Contexto recente da conversa (utilize apenas se a instrução fizer referência ao histórico):
$lines
''';
      }
    }

    final prompt = '''
Você é um assistente especialista em atendimento ao cliente via suporte de chat no Brasil (pt-BR).
Sua missão é criar uma mensagem de resposta perfeita para o cliente com base na seguinte instrução do atendente:

Instrução do atendente: "$trimmed"$contextBlock
Regras de resposta:
- Escreva uma mensagem curta, clara, gentil, objetiva e em tom estritamente profissional (pt-BR).
- Pronta para ser enviada diretamente ao cliente.
- Não adicione introduções, explicações extras, comentários ou aspas em volta da mensagem.
- Retorne APENAS o texto da mensagem final.''';

    return callApi(prompt: prompt);
  }

  /// Compatibilidade legada para chamadas diretas.
  static Future<String?> generateReply({
    required String prompt,
    String? contextMessage,
  }) async {
    final fullPrompt = (contextMessage != null && contextMessage.isNotEmpty)
        ? '$prompt\n\nContexto:\n$contextMessage'
        : prompt;
    final res = await callApi(prompt: fullPrompt);
    return res.isSuccess ? res.text : null;
  }
}

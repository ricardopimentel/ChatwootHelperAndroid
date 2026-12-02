import 'dart:io';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http_parser/http_parser.dart';
import '../core/network/api_client.dart';
import '../models/conversation.dart';
import '../models/message.dart';

class ChatwootService {
  /// Realiza login direto com E-mail e Senha usando /auth/sign_in do Chatwoot
  static Future<Map<String, dynamic>?> loginWithPassword({
    required String url,
    required String email,
    required String password,
  }) async {
    final cleanUrl = url.trim().endsWith('/') ? url.trim().substring(0, url.trim().length - 1) : url.trim();
    final dio = Dio(
      BaseOptions(
        baseUrl: cleanUrl,
        connectTimeout: const Duration(seconds: 15),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );

    try {
      final response = await dio.post(
        '/auth/sign_in',
        data: {
          'email': email.trim(),
          'password': password,
        },
      );

      if (response.statusCode == 200 && response.data != null) {
        final data = response.data;
        final userData = (data['data'] is Map<String, dynamic>)
            ? (data['data'] as Map<String, dynamic>)
            : (data is Map<String, dynamic> ? data : <String, dynamic>{});

        String? token = userData['access_token'] ??
            userData['token'] ??
            data['access_token'] ??
            response.headers.value('access-token');

        if (token != null && token.isNotEmpty) {
          return {
            'token': token,
            'user': userData,
            'accounts': userData['accounts'] as List<dynamic>? ?? [],
          };
        }
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Valida as credenciais buscando o perfil do usuário
  static Future<Map<String, dynamic>?> validateProfile({required String url, required String token}) async {
    final cleanUrl = url.trim().endsWith('/') ? url.trim().substring(0, url.trim().length - 1) : url.trim();
    final dio = Dio(
      BaseOptions(
        baseUrl: cleanUrl,
        connectTimeout: const Duration(seconds: 10),
        headers: {
          'api_access_token': token.trim(),
          'Accept': 'application/json',
        },
      ),
    );

    try {
      final response = await dio.get('/api/v1/profile');
      if (response.statusCode == 200 && response.data != null) {
        return response.data as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Busca os dados do perfil do usuário autenticado atual
  static Future<Map<String, dynamic>?> getProfile() async {
    try {
      final dio = await ApiClient.getInstance();
      final response = await dio.get('/api/v1/profile');
      if (response.statusCode == 200 && response.data != null) {
        return response.data as Map<String, dynamic>;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Atualiza a foto de perfil (avatar) do usuário autenticado no Chatwoot
  static Future<Map<String, dynamic>> updateProfileAvatar(File imageFile) async {
    final dio = await ApiClient.getInstance();
    final fileName = imageFile.path.split('/').last.split('\\').last;
    final lower = fileName.toLowerCase();
    final MediaType contentType = lower.endsWith('.png')
        ? MediaType('image', 'png')
        : lower.endsWith('.webp')
            ? MediaType('image', 'webp')
            : MediaType('image', 'jpeg');

    String? extractAvatar(dynamic data) {
      if (data is Map) {
        final raw = data['avatar_url'] ?? data['thumbnail'];
        if (raw != null && raw.toString().trim().isNotEmpty) {
          return raw.toString().trim();
        }
      }
      return null;
    }

    Future<FormData> buildForm(String fieldKey) async {
      return FormData.fromMap({
        fieldKey: await MultipartFile.fromFile(
          imageFile.path,
          filename: fileName.isNotEmpty ? fileName : 'avatar.jpg',
          contentType: contentType,
        ),
      });
    }

    Response? response;
    String? lastError;

    // 1. Padrão Chatwoot Rails: PUT /api/v1/profile com profile[avatar]
    try {
      response = await dio.put('/api/v1/profile', data: await buildForm('profile[avatar]'));
    } catch (e) {
      lastError = e.toString();
    }

    // 2. Fallback: PATCH /api/v1/profile com profile[avatar]
    if (response == null || (response.statusCode != 200 && response.statusCode != 201)) {
      try {
        response = await dio.patch('/api/v1/profile', data: await buildForm('profile[avatar]'));
      } catch (e) {
        lastError = e.toString();
      }
    }

    // 3. Fallback: PUT /api/v1/profile com avatar na raiz
    if (response == null || (response.statusCode != 200 && response.statusCode != 201)) {
      try {
        response = await dio.put('/api/v1/profile', data: await buildForm('avatar'));
      } catch (e) {
        lastError = e.toString();
      }
    }

    if (response != null && (response.statusCode == 200 || response.statusCode == 201)) {
      String? newUrl = extractAvatar(response.data);
      if (newUrl == null || newUrl.isEmpty) {
        final profile = await getProfile();
        newUrl = extractAvatar(profile);
      }
      return {
        'success': true,
        'avatarUrl': newUrl ?? '',
      };
    }

    return {
      'success': false,
      'error': lastError ?? 'Servidor retornou status ${response?.statusCode ?? 'desconhecido'}',
    };
  }

  /// Remove a foto de perfil (avatar) do usuário autenticado no Chatwoot
  static Future<bool> deleteProfileAvatar() async {
    try {
      final dio = await ApiClient.getInstance();
      final response = await dio.delete('/api/v1/profile/avatar');
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  /// Busca as Caixas de Entrada (Inboxes) vinculadas à conta
  static Future<List<Map<String, dynamic>>> getInboxes(int accountId) async {
    final dio = await ApiClient.getInstance();
    try {
      final response = await dio.get('/api/v1/accounts/$accountId/inboxes');
      if (response.statusCode == 200 && response.data != null) {
        final payload = response.data['payload'] as List<dynamic>? ?? [];
        return payload.map((i) => i as Map<String, dynamic>).toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Marca conversa como lida no servidor Chatwoot (update_last_seen)
  static Future<bool> markConversationAsRead({
    required int accountId,
    required int conversationId,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final response = await dio.post(
        '/api/v1/accounts/$accountId/conversations/$conversationId/update_last_seen',
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Lista conversas com filtros de status (open, resolved) e atribuição (me, all, unassigned)
  static Future<Conversation?> getConversationById({
    required int accountId,
    required int conversationId,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final response = await dio.get('/api/v1/accounts/$accountId/conversations/$conversationId');
      if (response.statusCode == 200 && response.data != null) {
        final payload = response.data is Map ? (response.data['payload'] ?? response.data) : null;
        if (payload is Map) {
          return Conversation.fromJson(Map<String, dynamic>.from(payload));
        }
      }
    } catch (_) {}
    return null;
  }

  /// Lista conversas com filtros de status (open, resolved) e atribuição (me, all, unassigned)
  static Future<List<Conversation>> getConversations({
    required int accountId,
    String status = 'open',
    String assigneeType = 'all',
    int page = 1,
    int? inboxId,
  }) async {
    final dio = await ApiClient.getInstance();
    final queryParams = <String, dynamic>{
      'status': status,
      'page': page,
    };

    if (assigneeType != 'all') {
      queryParams['assignee_type'] = assigneeType;
    }
    if (inboxId != null) {
      queryParams['inbox_id'] = inboxId;
    }

    try {
      final response = await dio.get(
        '/api/v1/accounts/$accountId/conversations',
        queryParameters: queryParams,
      );

      if (response.statusCode == 200 && response.data != null) {
        final data = response.data['data'] as Map<String, dynamic>? ?? {};
        final payload = data['payload'] as List<dynamic>? ?? [];
        return payload.map((c) => Conversation.fromJson(c as Map<String, dynamic>)).toList();
      }
      return [];
    } catch (e) {
      // Repassa erro para que os callers saibam que houve falha de rede e não limpem o cache local offline
      rethrow;
    }
  }

  /// Extrai com segurança uma lista de Conversas de diferentes formatos de payload do Chatwoot
  static List<Conversation> _extractConversations(dynamic data) {
    if (data == null) return [];
    List<dynamic>? list;
    if (data is List) {
      list = data;
    } else if (data is Map) {
      if (data['data'] is Map && (data['data'] as Map)['payload'] is List) {
        list = (data['data'] as Map)['payload'] as List;
      } else if (data['payload'] is List) {
        list = data['payload'] as List;
      } else if (data['data'] is List) {
        list = data['data'] as List;
      }
    }
    if (list == null) return [];
    final result = <Conversation>[];
    for (final item in list) {
      if (item is Map) {
        try {
          result.add(Conversation.fromJson(Map<String, dynamic>.from(item)));
        } catch (_) {}
      }
    }
    return result;
  }

  /// Busca profunda de conversas na API do Chatwoot (estilo extensão)
  static Future<List<Conversation>> searchConversationsApi({
    required int accountId,
    required String query,
    int page = 1,
  }) async {
    final dio = await ApiClient.getInstance();
    final qEncoded = Uri.encodeComponent(query.trim());
    final Map<int, Conversation> resultsMap = {};

    // 1. Endpoint /conversations/search?q=...
    try {
      final res1 = await dio.get('/api/v1/accounts/$accountId/conversations/search?q=$qEncoded&page=$page');
      if (res1.statusCode == 200 && res1.data != null) {
        final convs = _extractConversations(res1.data);
        for (final c in convs) {
          resultsMap[c.id] = c;
        }
      }
    } catch (_) {}

    // 2. Endpoint /conversations?status=all&q=...
    try {
      final res2 = await dio.get('/api/v1/accounts/$accountId/conversations?status=all&q=$qEncoded&page=$page');
      if (res2.statusCode == 200 && res2.data != null) {
        final convs = _extractConversations(res2.data);
        for (final c in convs) {
          resultsMap[c.id] = c;
        }
      }
    } catch (_) {}

    return resultsMap.values.toList();
  }

  /// Busca contatos na API do Chatwoot (estilo extensão)
  static Future<List<Map<String, dynamic>>> searchContactsApi({
    required int accountId,
    required String query,
    int page = 1,
  }) async {
    final dio = await ApiClient.getInstance();
    final qEncoded = Uri.encodeComponent(query.trim());
    try {
      final res = await dio.get('/api/v1/accounts/$accountId/contacts/search?q=$qEncoded&page=$page');
      if (res.statusCode == 200 && res.data != null) {
        final payload = res.data['payload'] ?? res.data['data'] ?? res.data;
        if (payload is List) {
          return payload.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
        }
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  /// Atualiza o nome de um contato no Chatwoot
  static Future<bool> updateContactName({
    required int accountId,
    required int contactId,
    required String name,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final res = await dio.put(
        '/api/v1/accounts/$accountId/contacts/$contactId',
        data: {'name': name.trim()},
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Busca mensagens de conversas abertas e filtra menções direcionadas ao usuário
  static Future<List<Map<String, dynamic>>> fetchUserMentions({
    required int accountId,
    required List<Conversation> conversations,
    required int? currentUserId,
    required String? currentUserName,
  }) async {
    final List<Map<String, dynamic>> mentionsFound = [];
    final dio = await ApiClient.getInstance();

    final fullName = (currentUserName ?? '').trim().toLowerCase();
    final firstName = fullName.isNotEmpty ? fullName.split(RegExp(r'\s+')).first : '';

    final convsToScan = conversations.where((c) => c.status != 'resolved').take(25).toList();

    for (final conv in convsToScan) {
      try {
        final res = await dio.get('/api/v1/accounts/$accountId/conversations/${conv.id}/messages');
        if (res.statusCode == 200 && res.data != null) {
          final rawPayload = res.data is Map ? (res.data['payload'] ?? res.data) : res.data;
          if (rawPayload is List) {
            for (final msg in rawPayload) {
              if (msg is Map) {
                final isPrivate = msg['private'] == true || msg['message_type'] == 2;
                final rawContent = msg['content']?.toString() ?? '';
                final content = rawContent.toLowerCase();

                bool isMentioned = false;
                if (currentUserId != null && content.contains('mention://user/$currentUserId/')) {
                  isMentioned = true;
                } else if (fullName.isNotEmpty && (content.contains('@$fullName') || content.contains('[@$fullName]'))) {
                  isMentioned = true;
                } else if (firstName.length >= 2 && (content.contains('@$firstName') || content.contains('[@$firstName]'))) {
                  isMentioned = true;
                }

                if (isMentioned) {
                  final senderObj = msg['sender'] as Map<String, dynamic>? ?? {};
                  final msgId = msg['id'] is int ? msg['id'] as int : int.tryParse(msg['id']?.toString() ?? '0') ?? 0;

                  // Evita duplicatas se a mesma mensagem for processada
                  if (!mentionsFound.any((m) => m['messageId'] == msgId)) {
                    final rawTime = msg['created_at'];
                    DateTime dt = DateTime.now();
                    if (rawTime is int) {
                      dt = rawTime > 9999999999
                          ? DateTime.fromMillisecondsSinceEpoch(rawTime)
                          : DateTime.fromMillisecondsSinceEpoch(rawTime * 1000);
                    } else if (rawTime is String) {
                      dt = DateTime.tryParse(rawTime) ?? DateTime.now();
                    }

                    mentionsFound.add({
                      'messageId': msgId,
                      'conversation': conv,
                      'senderName': senderObj['name']?.toString() ?? 'Atendente',
                      'senderAvatar': senderObj['thumbnail']?.toString() ?? senderObj['avatar_url']?.toString(),
                      'content': rawContent,
                      'isPrivate': isPrivate,
                      'createdAt': dt,
                    });
                  }
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    mentionsFound.sort((a, b) => (b['createdAt'] as DateTime).compareTo(a['createdAt'] as DateTime));
    return mentionsFound;
  }

  /// Busca conversas vinculadas a um contato específico
  static Future<List<Conversation>> getContactConversations({
    required int accountId,
    required int contactId,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final res = await dio.get('/api/v1/accounts/$accountId/contacts/$contactId/conversations');
      if (res.statusCode == 200 && res.data != null) {
        return _extractConversations(res.data);
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  /// Carrega mais páginas de busca (paginação de conversas mais antigas estilo extensão)
  static Future<List<Conversation>> searchMoreConversations({
    required int accountId,
    required String query,
    required int page,
  }) async {
    final dio = await ApiClient.getInstance();
    final qEncoded = Uri.encodeComponent(query.trim());
    final Map<int, Conversation> resultsMap = {};

    try {
      final res1 = await dio.get('/api/v1/accounts/$accountId/conversations/search?q=$qEncoded&page=$page');
      if (res1.statusCode == 200 && res1.data != null) {
        final convs = _extractConversations(res1.data);
        for (final c in convs) {
          resultsMap[c.id] = c;
        }
      }
    } catch (_) {}

    try {
      final res2 = await dio.get('/api/v1/accounts/$accountId/conversations?status=all&q=$qEncoded&page=$page');
      if (res2.statusCode == 200 && res2.data != null) {
        final convs = _extractConversations(res2.data);
        for (final c in convs) {
          resultsMap[c.id] = c;
        }
      }
    } catch (_) {}

    try {
      final res3 = await dio.get('/api/v1/accounts/$accountId/conversations?status=all&page=$page');
      if (res3.statusCode == 200 && res3.data != null) {
        final convs = _extractConversations(res3.data);
        for (final c in convs) {
          resultsMap[c.id] = c;
        }
      }
    } catch (_) {}

    return resultsMap.values.toList();
  }

  /// Helper para verificar se um texto consiste unicamente de emojis
  static bool isEmojiString(String text) {
    if (text.isEmpty || text.length > 8) return false;
    final runes = text.runes.toList();
    return runes.isNotEmpty && runes.length <= 3 && runes.every((r) => r > 127);
  }

  /// Busca mensagens de uma conversa específica e agrupa reações
  static Future<List<Message>> getMessages({
    required int accountId,
    required int conversationId,
    int? before,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final url = before != null
          ? '/api/v1/accounts/$accountId/conversations/$conversationId/messages?before=$before'
          : '/api/v1/accounts/$accountId/conversations/$conversationId/messages';
      final response = await dio.get(url);
      if (response.statusCode == 200 && response.data != null) {
        final payload = response.data['payload'];
        final List<Message> rawMessages = [];
        if (payload is List) {
          for (final item in payload) {
            if (item is Map) {
              try {
                rawMessages.add(Message.fromJson(Map<String, dynamic>.from(item)));
              } catch (_) {}
            }
          }
        }

        // Mapeia reações pelo ID da mensagem pai (estilo extensão e Chatwoot)
        final Map<int, List<MessageReaction>> reactionsMap = {};
        final List<Message> standardMessages = [];

        for (final msg in rawMessages) {
          final parentId = msg.parentId;
          final isSingleEmoji = isEmojiString(msg.content.trim());
          final hasReactionFlag = msg.contentAttributes != null && (
            msg.contentAttributes!['is_reaction'] == true ||
            msg.contentAttributes!['reaction'] != null ||
            msg.contentAttributes!['reaction_type'] != null
          );

          if ((hasReactionFlag || isSingleEmoji) && parentId != null) {
            final senderName = msg.senderName ?? (msg.isIncoming ? 'Contato' : 'Você');
            reactionsMap.putIfAbsent(parentId, () => []);
            // Evita duplicata da mesma reação pelo mesmo remetente
            final exists = reactionsMap[parentId]!.any((r) => r.sender == senderName && r.emoji == msg.content.trim());
            if (!exists) {
              reactionsMap[parentId]!.add(
                MessageReaction(
                  id: msg.id,
                  emoji: msg.content.trim(),
                  sender: senderName,
                ),
              );
            }
          } else {
            standardMessages.add(msg);
          }
        }

        // Anexa as reações nas mensagens correspondentes
        final List<Message> messages = standardMessages.map((msg) {
          if (reactionsMap.containsKey(msg.id)) {
            return msg.copyWith(reactions: reactionsMap[msg.id]);
          }
          return msg;
        }).toList();

        // Ordena por data crescente
        messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
        return messages;
      }
      return [];
    } catch (e) {
      rethrow;
    }
  }

  /// Envia mensagem de texto, resposta citada ou com arquivo/áudio/anexos
  static Future<Message?> sendMessage({
    required int accountId,
    required int conversationId,
    required String content,
    bool isPrivate = false,
    int? replyToMessageId,
    List<PlatformFile>? attachments,
    File? attachmentFile,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      dynamic postData;
      final hasAttachments = (attachments != null && attachments.isNotEmpty) || attachmentFile != null;

      if (hasAttachments) {
        final formMap = <String, dynamic>{
          'content': content,
          'private': isPrivate,
        };

        if (replyToMessageId != null) {
          formMap['parent_id'] = replyToMessageId;
          formMap['content_attributes'] = {'in_reply_to': replyToMessageId};
        }

        final formData = FormData.fromMap(formMap);

        // Anexos múltiplos selecionados pelo FilePicker
        if (attachments != null && attachments.isNotEmpty) {
          for (final att in attachments) {
            if (att.path != null) {
              formData.files.add(
                MapEntry(
                  'attachments[]',
                  await MultipartFile.fromFile(att.path!, filename: att.name),
                ),
              );
            }
          }
        }

        // Anexo único (ex: gravação de áudio ou arquivo local)
        if (attachmentFile != null) {
          final fileName = attachmentFile.path.split('/').last.split('\\').last;
          MediaType? contentType;
          final lower = fileName.toLowerCase();
          if (lower.endsWith('.ogg')) {
            contentType = MediaType('audio', 'ogg');
          } else if (lower.endsWith('.mp3')) {
            contentType = MediaType('audio', 'mpeg');
          } else if (lower.endsWith('.m4a') || lower.endsWith('.aac')) {
            contentType = MediaType('audio', 'mp4');
          } else if (lower.endsWith('.png')) {
            contentType = MediaType('image', 'png');
          } else if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
            contentType = MediaType('image', 'jpeg');
          }

          formData.files.add(
            MapEntry(
              'attachments[]',
              await MultipartFile.fromFile(
                attachmentFile.path,
                filename: fileName,
                contentType: contentType,
              ),
            ),
          );
        }

        postData = formData;
      } else {
        final Map<String, dynamic> body = {
          'content': content,
          'private': isPrivate,
        };
        if (replyToMessageId != null) {
          body['parent_id'] = replyToMessageId;
          body['content_attributes'] = {'in_reply_to': replyToMessageId};
        }
        postData = body;
      }

      final response = await dio.post(
        '/api/v1/accounts/$accountId/conversations/$conversationId/messages',
        data: postData,
      );

      if (response.statusCode == 200 && response.data != null) {
        return Message.fromJson(response.data as Map<String, dynamic>);
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Envia reação com emoji para uma mensagem específica
  static Future<bool> sendReaction({
    required int accountId,
    required int conversationId,
    required int messageId,
    required String emoji,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final response = await dio.post(
        '/api/v1/accounts/$accountId/conversations/$conversationId/messages',
        data: {
          'content': emoji,
          'message_type': 'outgoing',
          'private': false,
          'parent_id': messageId,
          'content_attributes': {
            'is_reaction': true,
            'in_reply_to': messageId,
          },
        },
      );
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Exclui uma mensagem (endpoint DELETE)
  static Future<bool> deleteMessage({
    required int accountId,
    required int conversationId,
    required int messageId,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final response = await dio.delete(
        '/api/v1/accounts/$accountId/conversations/$conversationId/messages/$messageId',
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (e) {
      return false;
    }
  }

  /// Edita mensagem: apaga a mensagem antiga e envia a nova com o conteúdo atualizado
  static Future<Message?> editMessage({
    required int accountId,
    required int conversationId,
    required int messageId,
    required String newContent,
  }) async {
    try {
      // 1. Exclui a mensagem original
      await deleteMessage(accountId: accountId, conversationId: conversationId, messageId: messageId);

      // 2. Envia a nova mensagem atualizada
      return await sendMessage(
        accountId: accountId,
        conversationId: conversationId,
        content: newContent,
        replyToMessageId: messageId,
      );
    } catch (e) {
      return null;
    }
  }

  /// Alterna status da conversa (open <-> resolved)
  static Future<bool> toggleConversationStatus({
    required int accountId,
    required int conversationId,
    required String newStatus,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final response = await dio.post(
        '/api/v1/accounts/$accountId/conversations/$conversationId/toggle_status',
        data: {'status': newStatus},
      );
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Envia transcrição da conversa por e-mail
  static Future<bool> sendTranscript({
    required int accountId,
    required int conversationId,
    required String email,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final response = await dio.post(
        '/api/v1/accounts/$accountId/conversations/$conversationId/transcript',
        data: {'email': email},
      );
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Busca os atendentes da caixa de entrada da conversa (com fallback para todos os agentes da conta)
  static Future<List<Map<String, dynamic>>> getInboxAgents({
    required int accountId,
    required int inboxId,
  }) async {
    final dio = await ApiClient.getInstance();
    
    // 1. Tenta carregar membros específicos da caixa de entrada
    try {
      final response = await dio.get('/api/v1/accounts/$accountId/inbox_members/$inboxId');
      if (response.statusCode == 200 && response.data != null) {
        final payload = response.data['payload'];
        if (payload is List<dynamic> && payload.isNotEmpty) {
          return payload.map((a) => a as Map<String, dynamic>).toList();
        }
      }
    } catch (_) {}

    try {
      final response = await dio.get('/api/v1/accounts/$accountId/inboxes/$inboxId/members');
      if (response.statusCode == 200 && response.data != null) {
        final payload = response.data['payload'] ?? response.data;
        if (payload is List<dynamic> && payload.isNotEmpty) {
          return payload.map((a) => a as Map<String, dynamic>).toList();
        }
      }
    } catch (_) {}

    // 2. Fallback para lista geral de agentes da conta
    try {
      final response = await dio.get('/api/v1/accounts/$accountId/agents');
      if (response.statusCode == 200 && response.data != null) {
        final payload = response.data is List ? response.data as List : (response.data['payload'] as List? ?? []);
        if (payload.isNotEmpty) {
          return payload.map((a) => a as Map<String, dynamic>).toList();
        }
      }
    } catch (_) {}

    // 3. Fallback para account_users
    try {
      final response = await dio.get('/api/v1/accounts/$accountId/account_users');
      if (response.statusCode == 200 && response.data != null) {
        final payload = response.data is List ? response.data as List : (response.data['payload'] as List? ?? []);
        return payload.map((a) => a as Map<String, dynamic>).toList();
      }
    } catch (_) {}

    return [];
  }

  /// Busca a lista de atendentes/agentes da conta
  static Future<List<Map<String, dynamic>>> getAgents(int accountId) async {
    final dio = await ApiClient.getInstance();
    try {
      final response = await dio.get('/api/v1/accounts/$accountId/account_users');
      if (response.statusCode == 200 && response.data != null) {
        final list = response.data is List<dynamic>
            ? (response.data as List<dynamic>)
            : (response.data['payload'] as List<dynamic>? ?? []);
        return list.map((a) => a as Map<String, dynamic>).toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Atribui ou desatribui um atendente à conversa
  static Future<bool> assignConversation({
    required int accountId,
    required int conversationId,
    int? assigneeId,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final response = await dio.post(
        '/api/v1/accounts/$accountId/conversations/$conversationId/assignments',
        data: {'assignee_id': assigneeId},
      );
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Busca os dados completos de um contato (incluindo additional_attributes e custom_attributes)
  static Future<Map<String, dynamic>?> getContactById({
    required int accountId,
    required int contactId,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final res = await dio.get('/api/v1/accounts/$accountId/contacts/$contactId');
      if (res.statusCode == 200 && res.data != null) {
        final payload = res.data is Map ? (res.data['payload'] ?? res.data) : null;
        if (payload is Map) {
          return Map<String, dynamic>.from(payload);
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Atualiza os atributos (`additional_attributes` e/ou `custom_attributes`) de um contato preservando campos existentes
  static Future<bool> updateContactAttributes({
    required int accountId,
    required int contactId,
    Map<String, dynamic>? additionalAttributes,
    Map<String, dynamic>? customAttributes,
  }) async {
    final dio = await ApiClient.getInstance();
    final body = <String, dynamic>{};
    if (additionalAttributes != null) body['additional_attributes'] = additionalAttributes;
    if (customAttributes != null) body['custom_attributes'] = customAttributes;
    if (body.isEmpty) return false;
    try {
      final res = await dio.put(
        '/api/v1/accounts/$accountId/contacts/$contactId',
        data: body,
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Garante silenciosamente que uma label exista na conta Chatwoot (sem falhar caso o agente não seja admin)
  static Future<void> ensureAccountLabelExists({
    required int accountId,
    required String title,
    String color = '#38BDF8',
  }) async {
    try {
      final existing = await getAccountLabels(accountId);
      final alreadyExists = existing.any(
        (l) => (l['title'] ?? l['name'] ?? '').toString().trim().toLowerCase() == title.toLowerCase(),
      );
      if (alreadyExists) return;
      final dio = await ApiClient.getInstance();
      await dio.post(
        '/api/v1/accounts/$accountId/labels',
        data: {
          'title': title,
          'description': 'Índice automático de lembretes (Chatwoot Helper)',
          'color': color,
          'show_on_sidebar': false,
        },
      );
    } catch (_) {}
  }

  /// Busca as labels (etiquetas) atuais de um contato
  static Future<List<String>> getContactLabels({
    required int accountId,
    required int contactId,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final res = await dio.get('/api/v1/accounts/$accountId/contacts/$contactId/labels');
      if (res.statusCode == 200 && res.data != null) {
        final payload = res.data is Map ? (res.data['payload'] ?? res.data['labels']) : res.data;
        if (payload is List) {
          return payload.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
        }
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  /// Atualiza a lista completa de labels de um contato
  static Future<bool> updateContactLabels({
    required int accountId,
    required int contactId,
    required List<String> labels,
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      final clean = labels.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
      final res = await dio.post(
        '/api/v1/accounts/$accountId/contacts/$contactId/labels',
        data: {'labels': clean},
      );
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  /// Busca todas as labels cadastradas na conta do Chatwoot
  static Future<List<Map<String, dynamic>>> getAccountLabels(int accountId) async {
    final dio = await ApiClient.getInstance();
    try {
      final res = await dio.get('/api/v1/accounts/$accountId/labels');
      if (res.statusCode == 200 && res.data != null) {
        final payload = res.data is Map ? (res.data['payload'] ?? res.data) : res.data;
        if (payload is List) {
          return payload.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
        }
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  /// Filtra e retorna todos os contatos da conta que possuem uma label específica (paginação automática + fallback)
  static Future<List<Map<String, dynamic>>> fetchContactsWithLabel({
    required int accountId,
    required String label,
    int maxPages = 20,
  }) async {
    final dio = await ApiClient.getInstance();
    final List<Map<String, dynamic>> allContacts = [];
    final seenIds = <int>{};

    // 1. Tentativa principal: POST /contacts/filter (schema completo Chatwoot v2/v3/v4)
    for (int page = 1; page <= maxPages; page++) {
      try {
        final res = await dio.post(
          '/api/v1/accounts/$accountId/contacts/filter?page=$page',
          data: {
            'payload': [
              {
                'attribute_key': 'labels',
                'attribute_model': 'standard',
                'filter_operator': 'equal_to',
                'values': [label],
                'query_operator': null,
                'custom_attribute_type': '',
              }
            ],
          },
        );
        if (res.statusCode == 200 && res.data != null) {
          final payload = res.data is Map ? res.data['payload'] : res.data;
          if (payload is List && payload.isNotEmpty) {
            int addedInPage = 0;
            for (final item in payload) {
              if (item is Map) {
                final map = Map<String, dynamic>.from(item);
                final id = map['id'] is int ? map['id'] as int : int.tryParse(map['id']?.toString() ?? '0') ?? 0;
                if (id > 0 && seenIds.add(id)) {
                  allContacts.add(map);
                  addedInPage++;
                }
              }
            }
            if (payload.length < 15 || addedInPage == 0) break;
          } else {
            break;
          }
        } else {
          break;
        }
      } catch (_) {
        break;
      }
    }

    // 2. Fallback: GET /contacts?labels[]=<label> caso o servidor não retorne via /contacts/filter
    if (allContacts.isEmpty) {
      final encoded = Uri.encodeQueryComponent(label);
      for (int page = 1; page <= maxPages; page++) {
        try {
          final res = await dio.get('/api/v1/accounts/$accountId/contacts?labels[]=$encoded&page=$page');
          if (res.statusCode == 200 && res.data != null) {
            final payload = res.data is Map ? res.data['payload'] : res.data;
            if (payload is List && payload.isNotEmpty) {
              int addedInPage = 0;
              for (final item in payload) {
                if (item is Map) {
                  final map = Map<String, dynamic>.from(item);
                  final id = map['id'] is int ? map['id'] as int : int.tryParse(map['id']?.toString() ?? '0') ?? 0;
                  if (id > 0 && seenIds.add(id)) {
                    allContacts.add(map);
                    addedInPage++;
                  }
                }
              }
              if (payload.length < 15 || addedInPage == 0) break;
            } else {
              break;
            }
          } else {
            break;
          }
        } catch (_) {
          break;
        }
      }
    }

    return allContacts;
  }

  /// Normaliza número de telefone para o padrão E.164 (ex: +55...)
  static String formatPhoneE164(String rawPhone, {String defaultCountryCode = '55'}) {
    final digits = rawPhone.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';
    if (rawPhone.trim().startsWith('+')) return '+$digits';
    if (digits.length >= 12 && digits.startsWith(defaultCountryCode)) {
      return '+$digits';
    }
    return '+$defaultCountryCode$digits';
  }

  /// Envia uma mensagem (com anexo opcional) para um contato (usado no Disparo em Massa) reutilizando conversa existente ou criando nova
  static Future<Map<String, dynamic>> sendMassMessageToContact({
    required int accountId,
    required int inboxId,
    int? contactId,
    required String name,
    required String phone,
    required String message,
    File? attachment,
    String defaultCountryCode = '55',
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      int? resolvedContactId = (contactId != null && contactId > 0) ? contactId : null;
      final cleanCountry = defaultCountryCode.replaceAll(RegExp(r'\D'), '');
      final formattedPhone = phone.trim().isNotEmpty
          ? formatPhoneE164(phone, defaultCountryCode: cleanCountry.isNotEmpty ? cleanCountry : '55')
          : '';

      // 1. Se não tiver contactId, procura pelo telefone ou cria o contato
      if (resolvedContactId == null && formattedPhone.isNotEmpty) {
        final found = await searchContactsApi(accountId: accountId, query: formattedPhone);
        if (found.isNotEmpty) {
          resolvedContactId = found.first['id'] is int
              ? found.first['id'] as int
              : int.tryParse(found.first['id']?.toString() ?? '');
        }
      }

      if (resolvedContactId == null && formattedPhone.isNotEmpty) {
        try {
          final createRes = await dio.post(
            '/api/v1/accounts/$accountId/contacts',
            data: {
              'inbox_id': inboxId,
              'name': name.isNotEmpty ? name : formattedPhone,
              'phone_number': formattedPhone,
            },
          );
          if (createRes.statusCode == 200 || createRes.statusCode == 201) {
            final payload = createRes.data['payload'];
            final contactObj = (payload is Map && payload['contact'] is Map)
                ? payload['contact']
                : (payload is Map ? payload : createRes.data);
            resolvedContactId = contactObj['id'] is int
                ? contactObj['id'] as int
                : int.tryParse(contactObj['id']?.toString() ?? '');
          }
        } catch (_) {}
      }

      if (resolvedContactId == null) {
        return {'success': false, 'error': 'Contato não encontrado/criado'};
      }

      // 2. Procura uma conversa existente do contato na caixa de entrada selecionada
      int? targetConvId;
      final convs = await getContactConversations(accountId: accountId, contactId: resolvedContactId);
      final sameInboxConvs = convs.where((c) => c.inboxId == inboxId).toList();
      if (sameInboxConvs.isNotEmpty) {
        final openConv = sameInboxConvs.where((c) => c.status == 'open' || c.status == 'pending').toList();
        targetConvId = openConv.isNotEmpty ? openConv.first.id : sameInboxConvs.first.id;
      }

      // 3. Se não houver conversa nesta caixa, vincula contact_inbox e cria conversa
      if (targetConvId == null) {
        String? sourceId;
        try {
          final linkRes = await dio.post(
            '/api/v1/accounts/$accountId/contacts/$resolvedContactId/contact_inboxes',
            data: {'inbox_id': inboxId},
          );
          if (linkRes.statusCode == 200 || linkRes.statusCode == 201) {
            sourceId = linkRes.data['source_id']?.toString();
          }
        } catch (_) {}

        final createConvData = <String, dynamic>{
          'inbox_id': inboxId,
          'contact_id': resolvedContactId,
          'status': 'open',
        };
        if (sourceId != null && sourceId.isNotEmpty) {
          createConvData['source_id'] = sourceId;
        }

        final convRes = await dio.post(
          '/api/v1/accounts/$accountId/conversations',
          data: createConvData,
        );
        if (convRes.statusCode == 200 || convRes.statusCode == 201) {
          final d = convRes.data;
          targetConvId = d['id'] is int ? d['id'] as int : int.tryParse(d['id']?.toString() ?? '');
        }
      }

      if (targetConvId == null) {
        return {'success': false, 'error': 'Não foi possível criar conversa na caixa selecionada'};
      }

      // 4. Envia a mensagem (com anexo opcional) na conversa
      final sent = await sendMessage(
        accountId: accountId,
        conversationId: targetConvId,
        content: message,
        attachmentFile: attachment,
      );

      if (sent != null) {
        return {'success': true, 'conversationId': targetConvId, 'contactId': resolvedContactId};
      }
      return {'success': false, 'error': 'Falha ao enviar mensagem'};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Abre uma conversa existente ou cria uma nova conversa para um contato/telefone em uma caixa de entrada específica
  static Future<Map<String, dynamic>> openOrCreateConversation({
    required int accountId,
    required int inboxId,
    int? contactId,
    String? name,
    String? phone,
    String? inboxName,
    String defaultCountryCode = '55',
  }) async {
    final dio = await ApiClient.getInstance();
    try {
      int? resolvedContactId = (contactId != null && contactId > 0) ? contactId : null;
      final cleanCountry = defaultCountryCode.replaceAll(RegExp(r'\D'), '');
      final formattedPhone = (phone != null && phone.trim().isNotEmpty)
          ? formatPhoneE164(phone, defaultCountryCode: cleanCountry.isNotEmpty ? cleanCountry : '55')
          : '';
      final displayName = (name != null && name.trim().isNotEmpty)
          ? name.trim()
          : (formattedPhone.isNotEmpty ? formattedPhone : 'Novo Contato');

      // 1. Se não tiver contactId, procura contato existente pelo telefone
      if (resolvedContactId == null && formattedPhone.isNotEmpty) {
        final found = await searchContactsApi(accountId: accountId, query: formattedPhone);
        if (found.isNotEmpty) {
          final targetDigits = formattedPhone.replaceAll(RegExp(r'\D'), '');
          Map<String, dynamic>? exact;
          for (final c in found) {
            final pDigits = (c['phone_number']?.toString() ?? '').replaceAll(RegExp(r'\D'), '');
            if (pDigits.isNotEmpty && pDigits == targetDigits) {
              exact = c;
              break;
            }
          }
          final chosen = exact ?? found.first;
          resolvedContactId = chosen['id'] is int
              ? chosen['id'] as int
              : int.tryParse(chosen['id']?.toString() ?? '');
        }
      }

      // 2. Se ainda não existir, cria o contato no Chatwoot
      if (resolvedContactId == null && formattedPhone.isNotEmpty) {
        try {
          final createRes = await dio.post(
            '/api/v1/accounts/$accountId/contacts',
            data: {
              'inbox_id': inboxId,
              'name': displayName,
              'phone_number': formattedPhone,
            },
          );
          if (createRes.statusCode == 200 || createRes.statusCode == 201) {
            final payload = createRes.data is Map ? createRes.data['payload'] : null;
            final contactObj = (payload is Map && payload['contact'] is Map)
                ? payload['contact']
                : (payload is Map ? payload : createRes.data);
            if (contactObj is Map) {
              resolvedContactId = contactObj['id'] is int
                  ? contactObj['id'] as int
                  : int.tryParse(contactObj['id']?.toString() ?? '');
            }
          }
        } catch (e) {
          return {'success': false, 'error': 'Não foi possível criar o contato ($e)'};
        }
      }

      if (resolvedContactId == null) {
        return {'success': false, 'error': 'Contato não encontrado ou telefone inválido.'};
      }

      // 3. Verifica se já existe conversa deste contato nesta caixa de entrada
      final convs = await getContactConversations(accountId: accountId, contactId: resolvedContactId);
      final sameInboxConvs = convs.where((c) => c.inboxId == inboxId).toList();
      if (sameInboxConvs.isNotEmpty) {
        final openConv = sameInboxConvs.where((c) => c.status == 'open' || c.status == 'pending').toList();
        var chosen = openConv.isNotEmpty ? openConv.first : sameInboxConvs.first;
        if (chosen.inboxName == null && inboxName != null) {
          chosen = chosen.copyWith(inboxName: inboxName);
        }
        return {'success': true, 'conversation': chosen};
      }

      // 4. Caso não exista conversa nessa caixa, vincula contact_inbox e cria conversa
      String? sourceId;
      try {
        final linkRes = await dio.post(
          '/api/v1/accounts/$accountId/contacts/$resolvedContactId/contact_inboxes',
          data: {'inbox_id': inboxId},
        );
        if (linkRes.statusCode == 200 || linkRes.statusCode == 201) {
          sourceId = linkRes.data is Map ? linkRes.data['source_id']?.toString() : null;
        }
      } catch (_) {}

      final createConvData = <String, dynamic>{
        'inbox_id': inboxId,
        'contact_id': resolvedContactId,
        'status': 'open',
      };
      if (sourceId != null && sourceId.isNotEmpty) {
        createConvData['source_id'] = sourceId;
      }

      final convRes = await dio.post(
        '/api/v1/accounts/$accountId/conversations',
        data: createConvData,
      );

      if (convRes.statusCode == 200 || convRes.statusCode == 201) {
        final d = convRes.data;
        final newConvId = d is Map
            ? (d['id'] is int ? d['id'] as int : int.tryParse(d['id']?.toString() ?? ''))
            : null;
        if (newConvId != null && newConvId > 0) {
          var fullConv = await getConversationById(accountId: accountId, conversationId: newConvId);
          if (fullConv != null) {
            if (fullConv.inboxName == null && inboxName != null) {
              fullConv = fullConv.copyWith(inboxName: inboxName);
            }
            return {'success': true, 'conversation': fullConv};
          }
          if (d is Map) {
            var parsed = Conversation.fromJson(Map<String, dynamic>.from(d));
            if (parsed.inboxName == null && inboxName != null) {
              parsed = parsed.copyWith(inboxName: inboxName);
            }
            return {'success': true, 'conversation': parsed};
          }
        }
      }

      return {'success': false, 'error': 'Não foi possível criar a conversa nesta caixa de entrada.'};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }
}

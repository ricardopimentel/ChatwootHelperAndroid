package com.chatwoot.helper.app;

import android.content.Context;
import android.content.SharedPreferences;
import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;
import org.json.JSONObject;

import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Map;
import java.util.concurrent.Executors;

public class ChatwootFirebaseMessagingService extends FirebaseMessagingService {

    @Override
    public void onMessageReceived(RemoteMessage remoteMessage) {
        super.onMessageReceived(remoteMessage);

        try {
            Context appCtx = getApplicationContext();
            if (!ChatwootNotificationHelper.isNotificationsEnabled(appCtx)) {
                return;
            }

            String title = null;
            String body = null;
            int conversationId = -1;
            int accountId = -1;
            int inboxId = -1;
            String inboxName = null;
            String senderName = null;
            String avatarUrl = null;
            long messageId = 0;
            String notificationType = null;

            if (remoteMessage.getNotification() != null) {
                title = remoteMessage.getNotification().getTitle();
                body = remoteMessage.getNotification().getBody();
            }

            Map<String, String> data = remoteMessage.getData();
            if (data != null && !data.isEmpty()) {
                if (title == null || title.isEmpty()) {
                    title = data.get("title");
                }
                if (body == null || body.isEmpty()) {
                    body = data.get("body") != null ? data.get("body") : data.get("content");
                }
                if (data.containsKey("message_id")) {
                    try { messageId = Long.parseLong(data.get("message_id")); } catch (Exception ignored) {}
                } else if (data.containsKey("id")) {
                    try { messageId = Long.parseLong(data.get("id")); } catch (Exception ignored) {}
                }
                if (data.containsKey("conversation_id")) {
                    try { conversationId = Integer.parseInt(data.get("conversation_id")); } catch (Exception ignored) {}
                }
                if (data.containsKey("account_id")) {
                    try { accountId = Integer.parseInt(data.get("account_id")); } catch (Exception ignored) {}
                }
                if (data.containsKey("inbox_id")) {
                    try { inboxId = Integer.parseInt(data.get("inbox_id")); } catch (Exception ignored) {}
                }
                if (data.containsKey("inbox_name")) {
                    inboxName = data.get("inbox_name");
                }
                if (data.containsKey("notification_type")) {
                    notificationType = data.get("notification_type");
                }
                if (data.containsKey("sender_name")) {
                    senderName = data.get("sender_name");
                }
                if (data.containsKey("avatar_url")) {
                    avatarUrl = data.get("avatar_url");
                } else if (data.containsKey("thumbnail")) {
                    avatarUrl = data.get("thumbnail");
                }

                // Chatwoot serializa a notificação completa dentro de data["notification"]
                if (data.containsKey("notification")) {
                    try {
                        String rawNotif = data.get("notification");
                        if (rawNotif != null && !rawNotif.isEmpty()) {
                            JSONObject notifObj = new JSONObject(rawNotif);

                            if (conversationId <= 0 && notifObj.has("conversation_id")) {
                                conversationId = notifObj.optInt("conversation_id", -1);
                            }
                            if (accountId <= 0 && notifObj.has("account_id")) {
                                accountId = notifObj.optInt("account_id", -1);
                            }
                            if (inboxId <= 0 && notifObj.has("inbox_id")) {
                                inboxId = notifObj.optInt("inbox_id", -1);
                            }
                            if (notificationType == null && notifObj.has("notification_type")) {
                                notificationType = notifObj.optString("notification_type", null);
                            }

                            if (notifObj.has("push_message_title")) {
                                String pushTitle = notifObj.optString("push_message_title");
                                if (pushTitle != null && !pushTitle.isEmpty()) {
                                    title = pushTitle;
                                }
                            }

                            // Extrai primary_actor (Message ou Conversation)
                            JSONObject actor = notifObj.optJSONObject("primary_actor");
                            if (actor != null) {
                                if (messageId <= 0 && actor.has("id")) {
                                    messageId = actor.optLong("id", 0);
                                }
                                if (conversationId <= 0 && actor.has("conversation_id")) {
                                    conversationId = actor.optInt("conversation_id", -1);
                                } else if (conversationId <= 0 && actor.has("id")) {
                                    conversationId = actor.optInt("id", -1);
                                }
                                if (inboxId <= 0 && actor.has("inbox_id")) {
                                    inboxId = actor.optInt("inbox_id", -1);
                                }

                                if ((body == null || body.isEmpty()) && actor.has("content")) {
                                    body = actor.optString("content");
                                }

                                // Se o primary_actor for Message, o sender está direto em actor.sender
                                JSONObject sender = actor.optJSONObject("sender");
                                if (sender == null) {
                                    // Se for Conversation, o sender pode estar em actor.meta.sender
                                    JSONObject meta = actor.optJSONObject("meta");
                                    if (meta != null) {
                                        sender = meta.optJSONObject("sender");
                                    }
                                }

                                if (sender != null) {
                                    if (senderName == null && sender.has("name")) {
                                        senderName = sender.optString("name", null);
                                    }
                                    if (avatarUrl == null) {
                                        avatarUrl = sender.optString("thumbnail", null);
                                        if (avatarUrl == null || avatarUrl.isEmpty()) {
                                            avatarUrl = sender.optString("avatar_url", null);
                                        }
                                    }
                                }
                            }
                        }
                    } catch (Exception ignored) {}
                }
            }

            // Respeita filtro de apenas menções (@)
            if (ChatwootNotificationHelper.isOnlyMentionsEnabled(appCtx)) {
                boolean isMention = (body != null && body.contains("@")) || "conversation_mention".equals(notificationType);
                if (!isMention) return;
            }

            // Se inboxId não veio no push, consulta a conversa na API para validar o filtro e obter o rótulo da caixa
            if (inboxId <= 0 && conversationId > 0) {
                inboxId = ChatwootNotificationHelper.fetchConversationInboxId(appCtx, accountId, conversationId);
            }

            // Aplica filtro por Caixas de Entrada selecionadas nos Ajustes
            if (!ChatwootNotificationHelper.isInboxAllowed(appCtx, inboxId)) {
                return;
            }

            // Resolve o nome/rótulo da caixa de entrada
            if ((inboxName == null || inboxName.isEmpty()) && inboxId > 0) {
                inboxName = ChatwootNotificationHelper.resolveInboxName(appCtx, inboxId, accountId);
            }

            if (conversationId <= 0) {
                conversationId = (int) (System.currentTimeMillis() % 100000);
            }

            if (title == null || title.isEmpty()) {
                title = senderName != null ? senderName : "Chatwoot Helper";
            }
            if (body == null || body.isEmpty()) {
                body = "Nova mensagem recebida";
            }

            // Exibe notificação de forma totalmente nativa com rótulo da Caixa de Entrada
            ChatwootNotificationHelper.showMessagingNotification(
                appCtx,
                conversationId,
                accountId,
                title,
                body,
                senderName,
                avatarUrl,
                messageId,
                inboxName
            );
        } catch (Exception e) {
            e.printStackTrace();
        }
    }

    @Override
    public void onNewToken(String token) {
        super.onNewToken(token);
        try {
            SharedPreferences prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            prefs.edit().putString("flutter.pref_fcm_token", token).apply();

            // Tenta registrar o token imediatamente na API do Chatwoot em background
            Executors.newSingleThreadExecutor().execute(() -> {
                autoRegisterFcmTokenInChatwoot(getApplicationContext(), token);
            });
        } catch (Exception ignored) {}
    }

    private static void autoRegisterFcmTokenInChatwoot(Context context, String fcmToken) {
        try {
            SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            String baseUrl = prefs.getString("flutter.chatwoot_url", "");
            if (baseUrl == null || baseUrl.isEmpty()) {
                baseUrl = prefs.getString("chatwoot_url", "");
            }
            String token = prefs.getString("flutter.chatwoot_token", "");
            if (token == null || token.isEmpty()) {
                token = prefs.getString("chatwoot_token", "");
            }

            if (baseUrl == null || baseUrl.isEmpty() || token == null || token.isEmpty()) return;
            if (baseUrl.endsWith("/")) baseUrl = baseUrl.substring(0, baseUrl.length() - 1);

            URL url = new URL(baseUrl + "/api/v1/notification_subscriptions");
            HttpURLConnection conn = (HttpURLConnection) url.openConnection();
            conn.setRequestMethod("POST");
            conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
            conn.setRequestProperty("Accept", "application/json");
            conn.setRequestProperty("api_access_token", token);
            conn.setDoOutput(true);
            conn.setConnectTimeout(8000);
            conn.setReadTimeout(10000);

            JSONObject body = new JSONObject();
            body.put("subscription_type", "fcm");

            JSONObject attrs = new JSONObject();
            attrs.put("deviceName", "Android Device");
            attrs.put("devicePlatform", "android");
            attrs.put("device_name", "Android App");
            attrs.put("device_platform", "android");
            attrs.put("push_token", fcmToken);
            body.put("subscription_attributes", attrs);

            OutputStream os = conn.getOutputStream();
            os.write(body.toString().getBytes("UTF-8"));
            os.flush();
            os.close();

            conn.getResponseCode();
            conn.disconnect();
        } catch (Exception ignored) {}
    }
}

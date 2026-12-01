package com.chatwoot.helper.app;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Bundle;
import androidx.core.app.NotificationManagerCompat;
import androidx.core.app.RemoteInput;

import org.json.JSONObject;

import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.Executors;

public class NotificationActionReceiver extends BroadcastReceiver {
    public static final String ACTION_REPLY = "com.chatwoot.helper.ACTION_REPLY";
    public static final String ACTION_MARK_READ = "com.chatwoot.helper.ACTION_MARK_READ";

    public static final String EXTRA_CONVERSATION_ID = "conversation_id";
    public static final String EXTRA_ACCOUNT_ID = "account_id";
    public static final String EXTRA_TITLE = "title";

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || intent.getAction() == null) return;

        final int conversationId = intent.getIntExtra(EXTRA_CONVERSATION_ID, -1);
        final int accountId = intent.getIntExtra(EXTRA_ACCOUNT_ID, -1);
        final String title = intent.getStringExtra(EXTRA_TITLE);

        if (conversationId <= 0) return;

        if (ACTION_REPLY.equals(intent.getAction())) {
            Bundle remoteInput = RemoteInput.getResultsFromIntent(intent);
            if (remoteInput != null) {
                CharSequence replySequence = remoteInput.getCharSequence(ChatwootNotificationHelper.KEY_TEXT_REPLY);
                if (replySequence != null && replySequence.length() > 0) {
                    final String replyText = replySequence.toString();

                    // 1. Atualiza visualmente a notificação para mostrar o que foi respondido
                    ChatwootNotificationHelper.appendOutgoingReply(context, conversationId, replyText);
                    ChatwootNotificationHelper.showMessagingNotification(context, conversationId, accountId, title, "", "Você");

                    // 2. Dispara requisição HTTP em background para o Chatwoot
                    Executors.newSingleThreadExecutor().execute(() -> {
                        sendReplyToChatwoot(context, conversationId, accountId, replyText);
                    });
                }
            }
        } else if (ACTION_MARK_READ.equals(intent.getAction())) {
            // Cancela a notificação imediatamente
            NotificationManagerCompat.from(context).cancel(conversationId);
            ChatwootNotificationHelper.clearConversationHistory(context, conversationId);

            // Marca como lida no Chatwoot em background
            Executors.newSingleThreadExecutor().execute(() -> {
                markAsReadInChatwoot(context, conversationId, accountId);
            });
        }
    }

    private void sendReplyToChatwoot(Context context, int conversationId, int accountId, String content) {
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

            int savedAccountId = -1;
            try {
                savedAccountId = (int) prefs.getLong("flutter.chatwoot_account_id", -1);
            } catch (Exception e1) {
                try {
                    savedAccountId = prefs.getInt("flutter.chatwoot_account_id", -1);
                } catch (Exception ignored) {}
            }
            if (savedAccountId <= 0) {
                try {
                    savedAccountId = (int) prefs.getLong("chatwoot_account_id", -1);
                } catch (Exception e2) {
                    try {
                        savedAccountId = prefs.getInt("chatwoot_account_id", -1);
                    } catch (Exception ignored) {}
                }
            }

            int effectiveAccountId = accountId > 0 ? accountId : savedAccountId;
            if (baseUrl == null || baseUrl.isEmpty() || token == null || token.isEmpty() || effectiveAccountId <= 0) {
                return;
            }

            if (baseUrl.endsWith("/")) {
                baseUrl = baseUrl.substring(0, baseUrl.length() - 1);
            }

            String endpoint = baseUrl + "/api/v1/accounts/" + effectiveAccountId + "/conversations/" + conversationId + "/messages";
            URL url = new URL(endpoint);
            HttpURLConnection conn = (HttpURLConnection) url.openConnection();
            conn.setRequestMethod("POST");
            conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
            conn.setRequestProperty("Accept", "application/json");
            conn.setRequestProperty("api_access_token", token);
            conn.setDoOutput(true);
            conn.setConnectTimeout(10000);
            conn.setReadTimeout(15000);

            JSONObject body = new JSONObject();
            body.put("content", content);
            body.put("message_type", "outgoing");
            body.put("private", false);

            byte[] input = body.toString().getBytes(StandardCharsets.UTF_8);
            try (OutputStream os = conn.getOutputStream()) {
                os.write(input, 0, input.length);
            }

            conn.getResponseCode();
            conn.disconnect();
        } catch (Exception e) {
            e.printStackTrace();
        }
    }

    private void markAsReadInChatwoot(Context context, int conversationId, int accountId) {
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

            int savedAccountId = -1;
            try {
                savedAccountId = (int) prefs.getLong("flutter.chatwoot_account_id", -1);
            } catch (Exception e1) {
                try {
                    savedAccountId = prefs.getInt("flutter.chatwoot_account_id", -1);
                } catch (Exception ignored) {}
            }
            if (savedAccountId <= 0) {
                try {
                    savedAccountId = (int) prefs.getLong("chatwoot_account_id", -1);
                } catch (Exception e2) {
                    try {
                        savedAccountId = prefs.getInt("chatwoot_account_id", -1);
                    } catch (Exception ignored) {}
                }
            }

            int effectiveAccountId = accountId > 0 ? accountId : savedAccountId;
            if (baseUrl == null || baseUrl.isEmpty() || token == null || token.isEmpty() || effectiveAccountId <= 0) {
                return;
            }

            if (baseUrl.endsWith("/")) {
                baseUrl = baseUrl.substring(0, baseUrl.length() - 1);
            }

            String endpoint = baseUrl + "/api/v1/accounts/" + effectiveAccountId + "/conversations/" + conversationId + "/update_last_seen";
            URL url = new URL(endpoint);
            HttpURLConnection conn = (HttpURLConnection) url.openConnection();
            conn.setRequestMethod("POST");
            conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
            conn.setRequestProperty("Accept", "application/json");
            conn.setRequestProperty("api_access_token", token);
            conn.setConnectTimeout(8000);
            conn.setReadTimeout(10000);

            conn.getResponseCode();
            conn.disconnect();
        } catch (Exception e) {
            e.printStackTrace();
        }
    }
}

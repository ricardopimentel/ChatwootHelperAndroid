package com.chatwoot.helper.app;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.SystemClock;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.concurrent.Executors;

public class ChatwootAlarmReceiver extends BroadcastReceiver {
    private static final int ALARM_REQ_CODE = 7771;
    private static final String PREFS_SYNC = "ChatwootSyncPrefs";

    public static void schedulePeriodicAlarm(Context context) {
        try {
            AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
            if (am == null) return;

            Intent intent = new Intent(context, ChatwootAlarmReceiver.class);
            int flags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                flags |= PendingIntent.FLAG_IMMUTABLE;
            }
            PendingIntent pi = PendingIntent.getBroadcast(context, ALARM_REQ_CODE, intent, flags);

            // Reschedule para rodar periodicamente (a cada 25 segundos) mesmo com o app fechado e tela bloqueada (Samsung One UI / S23 Ultra)
            long triggerAtMillis = System.currentTimeMillis() + (25 * 1000);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                Intent showIntent = new Intent(context, MainActivity.class);
                int showFlags = PendingIntent.FLAG_UPDATE_CURRENT;
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    showFlags |= PendingIntent.FLAG_IMMUTABLE;
                }
                PendingIntent showPi = PendingIntent.getActivity(context, 0, showIntent, showFlags);
                AlarmManager.AlarmClockInfo clockInfo = new AlarmManager.AlarmClockInfo(triggerAtMillis, showPi);
                try {
                    am.setAlarmClock(clockInfo, pi);
                } catch (SecurityException se) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        try {
                            am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
                        } catch (Exception e) {
                            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
                        }
                    } else {
                        am.set(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
                    }
                } catch (Exception e) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
                    } else {
                        am.set(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
                    }
                }
            } else {
                am.set(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
            }
        } catch (Exception ignored) {}
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        // Reagenda o próximo ciclo para manter a verificação contínua em segundo plano
        schedulePeriodicAlarm(context);

        Executors.newSingleThreadExecutor().execute(() -> {
            checkNewMessages(context);
        });
    }

    private void checkNewMessages(Context context) {
        android.os.PowerManager pm = (android.os.PowerManager) context.getSystemService(Context.POWER_SERVICE);
        android.os.PowerManager.WakeLock wakeLock = null;
        if (pm != null) {
            try {
                wakeLock = pm.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "chatwoot:alarm_wakelock");
                wakeLock.acquire(8000);
            } catch (Exception ignored) {}
        }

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

            int accountId = -1;
            try {
                accountId = (int) prefs.getLong("flutter.chatwoot_account_id", -1);
            } catch (Exception e1) {
                try {
                    accountId = prefs.getInt("flutter.chatwoot_account_id", -1);
                } catch (Exception ignored) {}
            }
            if (accountId <= 0) {
                try {
                    accountId = (int) prefs.getLong("chatwoot_account_id", -1);
                } catch (Exception e2) {
                    try {
                        accountId = prefs.getInt("chatwoot_account_id", -1);
                    } catch (Exception ignored) {}
                }
            }

            if (baseUrl == null || baseUrl.isEmpty() || token == null || token.isEmpty() || accountId <= 0) {
                return;
            }

            if (!ChatwootNotificationHelper.isNotificationsEnabled(context)) {
                return;
            }

            if (baseUrl.endsWith("/")) {
                baseUrl = baseUrl.substring(0, baseUrl.length() - 1);
            }

            String endpoint = baseUrl + "/api/v1/accounts/" + accountId + "/conversations?status=open";
            URL url = new URL(endpoint);
            HttpURLConnection conn = (HttpURLConnection) url.openConnection();
            conn.setRequestMethod("GET");
            conn.setRequestProperty("Accept", "application/json");
            conn.setRequestProperty("api_access_token", token);
            conn.setConnectTimeout(8000);
            conn.setReadTimeout(10000);

            if (conn.getResponseCode() != 200) {
                conn.disconnect();
                return;
            }

            BufferedReader reader = new BufferedReader(new InputStreamReader(conn.getInputStream()));
            StringBuilder sb = new StringBuilder();
            String line;
            while ((line = reader.readLine()) != null) {
                sb.append(line);
            }
            reader.close();
            conn.disconnect();

            JSONObject response = new JSONObject(sb.toString());
            JSONObject data = response.optJSONObject("data");
            if (data == null) return;

            JSONArray payload = data.optJSONArray("payload");
            if (payload == null) return;

            SharedPreferences syncPrefs = context.getSharedPreferences(PREFS_SYNC, Context.MODE_PRIVATE);

            for (int i = 0; i < payload.length(); i++) {
                JSONObject conv = payload.getJSONObject(i);
                int convId = conv.optInt("id", -1);
                int inboxId = conv.optInt("inbox_id", -1);
                int unreadCount = conv.optInt("unread_count", 0);

                if (convId <= 0) continue;

                // Filtra pela seleção de Caixas de Entrada configurada nos Ajustes
                if (!ChatwootNotificationHelper.isInboxAllowed(context, inboxId)) {
                    continue;
                }

                // Extrai última mensagem do endpoint de conversas (last_non_activity_message)
                String lastContent = "";
                long lastMsgId = 0;
                int messageType = 0;

                JSONObject lastMsg = conv.optJSONObject("last_non_activity_message");
                if (lastMsg == null) {
                    lastMsg = conv.optJSONObject("last_message");
                }
                if (lastMsg == null) {
                    JSONArray messages = conv.optJSONArray("messages");
                    if (messages != null && messages.length() > 0) {
                        lastMsg = messages.getJSONObject(messages.length() - 1);
                    }
                }

                if (lastMsg != null) {
                    lastContent = lastMsg.optString("content", "");
                    lastMsgId = lastMsg.optLong("id", 0);
                    messageType = lastMsg.optInt("message_type", 0);
                }

                // Se a última mensagem for de saída (enviada pelo atendente), não notifica
                if (messageType == 1) continue;

                // Se não tiver mensagem nova ou não tiver unread_count, pula
                if (lastMsgId <= 0 && unreadCount <= 0) continue;

                // Nome do contato e foto de perfil (avatar)
                String contactName = "Cliente";
                String avatarUrl = null;
                JSONObject meta = conv.optJSONObject("meta");
                if (meta != null) {
                    JSONObject sender = meta.optJSONObject("sender");
                    if (sender != null) {
                        contactName = sender.optString("name", "Cliente");
                        avatarUrl = sender.optString("thumbnail", null);
                        if (avatarUrl == null || avatarUrl.isEmpty()) {
                            avatarUrl = sender.optString("avatar_url", null);
                        }
                    }
                }

                // Verifica preferência de apenas menções (@)
                if (ChatwootNotificationHelper.isOnlyMentionsEnabled(context)) {
                    if (lastContent == null || !lastContent.contains("@")) {
                        continue;
                    }
                }

                // Verifica se já notificamos essa mensagem específica
                long lastNotified = syncPrefs.getLong("last_notif_msg_" + convId, 0);
                if (lastMsgId > 0 && lastMsgId != lastNotified) {
                    syncPrefs.edit().putLong("last_notif_msg_" + convId, lastMsgId).apply();

                    String inboxName = ChatwootNotificationHelper.resolveInboxName(context, inboxId, accountId);

                    ChatwootNotificationHelper.showMessagingNotification(
                        context,
                        convId,
                        accountId,
                        contactName,
                        lastContent != null && !lastContent.isEmpty() ? lastContent : "Nova mensagem",
                        contactName,
                        avatarUrl,
                        lastMsgId,
                        inboxName
                    );
                }
            }

        } catch (Exception e) {
            android.util.Log.e("ChatwootAlarm", "Erro ao checar mensagens em background: " + e.getMessage());
        } finally {
            if (wakeLock != null && wakeLock.isHeld()) {
                try { wakeLock.release(); } catch (Exception ignored) {}
            }
        }
    }
}

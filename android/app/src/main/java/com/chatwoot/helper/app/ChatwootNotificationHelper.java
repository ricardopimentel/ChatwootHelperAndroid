package com.chatwoot.helper.app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffXfermode;
import android.graphics.Rect;
import android.graphics.RectF;
import android.media.AudioAttributes;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;
import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import androidx.core.app.Person;
import androidx.core.app.RemoteInput;
import androidx.core.graphics.drawable.IconCompat;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executors;

public class ChatwootNotificationHelper {
    public static final String CHANNEL_ID = "chatwoot_messages_v3";
    public static final String[] ALL_CHANNEL_IDS = {
        "chatwoot_messages_v3",
        "chatwoot_messages_v2",
        "chatwoot_messages",
        "fcm_fallback_notification_channel"
    };
    public static final String KEY_TEXT_REPLY = "key_text_reply";
    private static final String PREFS_NAME = "ChatwootNotifPrefs";
    private static final String PREFS_DEDUP = "ChatwootDedupPrefs";
    private static volatile int activeConversationId = -1;

    public static void setActiveConversationId(int conversationId) {
        activeConversationId = conversationId;
    }

    public static int getActiveConversationId() {
        return activeConversationId;
    }

    public static synchronized boolean shouldNotify(Context context, int conversationId, long messageId, String content) {
        // Se a conversa estiver aberta na tela do usuário, não polui a barra de notificações
        if (conversationId > 0 && conversationId == activeConversationId) {
            android.util.Log.d("ChatwootNotif", "Notificação suprimida porque conversa " + conversationId + " está aberta na tela.");
            return false;
        }

        if (context == null) return true;
        SharedPreferences prefs = context.getSharedPreferences(PREFS_DEDUP, Context.MODE_PRIVATE);

        String key;
        if (messageId > 0) {
            key = "msg_" + conversationId + "_" + messageId;
        } else {
            int contentHash = (content != null) ? content.trim().hashCode() : 0;
            key = "hash_" + conversationId + "_" + contentHash;
        }

        long now = System.currentTimeMillis();
        long lastNotified = prefs.getLong(key, 0);

        // Se já foi notificado nas últimas 12 horas, descarta para evitar duplicidade
        if (lastNotified > 0 && (now - lastNotified) < (12 * 60 * 60 * 1000)) {
            android.util.Log.d("ChatwootNotif", "Notificação descartada por duplicidade: key=" + key);
            return false;
        }

        prefs.edit().putLong(key, now).apply();
        return true;
    }

    public static void createNotificationChannel(Context context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;

            Uri soundUri;
            try {
                soundUri = Uri.parse(ContentResolver.SCHEME_ANDROID_RESOURCE + "://" + context.getPackageName() + "/" + R.raw.chatwoot_notification);
            } catch (Exception e) {
                soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION);
            }

            AudioAttributes audioAttributes = new AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_COMMUNICATION_INSTANT)
                .build();

            for (String chId : ALL_CHANNEL_IDS) {
                NotificationChannel channel = new NotificationChannel(
                    chId,
                    "Mensagens do Chatwoot",
                    NotificationManager.IMPORTANCE_HIGH
                );
                channel.setDescription("Notificações de conversas estilo WhatsApp");
                channel.enableVibration(true);
                channel.setVibrationPattern(new long[]{0, 250, 150, 250});
                channel.setShowBadge(true);
                channel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
                channel.setSound(soundUri, audioAttributes);
                nm.createNotificationChannel(channel);
            }
        }
    }

    private static int getSmallIconId(Context context) {
        try {
            int id = context.getResources().getIdentifier("ic_notification", "drawable", context.getPackageName());
            if (id != 0) return id;
        } catch (Exception ignored) {}
        return R.mipmap.ic_launcher;
    }

    public static void showMessagingNotification(Context context, int conversationId, int accountId, String title, String body, String senderName) {
        showMessagingNotification(context, conversationId, accountId, title, body, senderName, null, 0, null);
    }

    public static void showMessagingNotification(Context context, int conversationId, int accountId, String title, String body, String senderName, String avatarUrl) {
        showMessagingNotification(context, conversationId, accountId, title, body, senderName, avatarUrl, 0, null);
    }

    public static void showMessagingNotification(Context context, int conversationId, int accountId, String title, String body, String senderName, String avatarUrl, long messageId) {
        showMessagingNotification(context, conversationId, accountId, title, body, senderName, avatarUrl, messageId, null);
    }

    public static void showMessagingNotification(Context context, int conversationId, int accountId, String title, String body, String senderName, String avatarUrl, long messageId, String inboxName) {
        // Executa em thread assíncrona para permitir download de fotos de perfil sem travar a UI ou gerar NetworkOnMainThreadException
        Executors.newSingleThreadExecutor().execute(() -> {
            buildAndShowMessagingNotification(context, conversationId, accountId, title, body, senderName, avatarUrl, messageId, inboxName);
        });
    }

    public static boolean isNotificationsEnabled(Context context) {
        if (context == null) return true;
        try {
            SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            return prefs.getBoolean("flutter.pref_notif_enabled", true);
        } catch (Exception e) {
            return true;
        }
    }

    public static boolean isOnlyMentionsEnabled(Context context) {
        if (context == null) return false;
        try {
            SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            return prefs.getBoolean("flutter.pref_notif_only_mentions", false);
        } catch (Exception e) {
            return false;
        }
    }

    public static boolean isInboxFilterEnabled(Context context) {
        if (context == null) return false;
        try {
            SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            return prefs.getBoolean("flutter.pref_notif_inbox_filter_enabled", false);
        } catch (Exception e) {
            return false;
        }
    }

    public static boolean isInboxAllowed(Context context, int inboxId) {
        if (context == null) return true;
        try {
            SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            boolean filterEnabled = prefs.getBoolean("flutter.pref_notif_inbox_filter_enabled", false);
            if (!filterEnabled) return true;

            String rawAllowed = prefs.getString("flutter.pref_notif_allowed_inbox_ids", "[]");
            if (rawAllowed == null || rawAllowed.isEmpty()) return false;
            JSONArray arr = new JSONArray(rawAllowed);
            if (arr.length() == 0) return false;
            if (inboxId <= 0) return false;

            for (int i = 0; i < arr.length(); i++) {
                if (arr.optInt(i, -1) == inboxId) {
                    return true;
                }
            }
            return false;
        } catch (Exception e) {
            return true;
        }
    }

    public static int getSavedAccountId(Context context) {
        if (context == null) return -1;
        SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
        int accountId = -1;
        try {
            accountId = (int) prefs.getLong("flutter.chatwoot_account_id", -1);
        } catch (Exception e1) {
            try { accountId = prefs.getInt("flutter.chatwoot_account_id", -1); } catch (Exception ignored) {}
        }
        if (accountId <= 0) {
            try {
                accountId = (int) prefs.getLong("chatwoot_account_id", -1);
            } catch (Exception e2) {
                try { accountId = prefs.getInt("chatwoot_account_id", -1); } catch (Exception ignored) {}
            }
        }
        return accountId;
    }

    public static int fetchConversationInboxId(Context context, int accountId, int conversationId) {
        if (context == null || conversationId <= 0) return -1;
        try {
            SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            String baseUrl = prefs.getString("flutter.chatwoot_url", "");
            if (baseUrl == null || baseUrl.isEmpty()) baseUrl = prefs.getString("chatwoot_url", "");
            String token = prefs.getString("flutter.chatwoot_token", "");
            if (token == null || token.isEmpty()) token = prefs.getString("chatwoot_token", "");
            int accId = accountId > 0 ? accountId : getSavedAccountId(context);

            if (baseUrl == null || baseUrl.isEmpty() || token == null || token.isEmpty() || accId <= 0) return -1;
            if (baseUrl.endsWith("/")) baseUrl = baseUrl.substring(0, baseUrl.length() - 1);

            URL url = new URL(baseUrl + "/api/v1/accounts/" + accId + "/conversations/" + conversationId);
            HttpURLConnection conn = (HttpURLConnection) url.openConnection();
            conn.setRequestMethod("GET");
            conn.setRequestProperty("Accept", "application/json");
            conn.setRequestProperty("api_access_token", token);
            conn.setConnectTimeout(6000);
            conn.setReadTimeout(6000);

            if (conn.getResponseCode() == 200) {
                java.io.BufferedReader br = new java.io.BufferedReader(new java.io.InputStreamReader(conn.getInputStream()));
                StringBuilder sb = new StringBuilder();
                String line;
                while ((line = br.readLine()) != null) sb.append(line);
                br.close();
                conn.disconnect();

                JSONObject obj = new JSONObject(sb.toString());
                int ibxId = obj.optInt("inbox_id", -1);
                if (ibxId <= 0 && obj.has("payload")) {
                    JSONObject p = obj.optJSONObject("payload");
                    if (p != null) ibxId = p.optInt("inbox_id", -1);
                }
                return ibxId;
            }
            conn.disconnect();
        } catch (Exception ignored) {}
        return -1;
    }

    public static String resolveInboxName(Context context, int inboxId, int accountId) {
        if (context == null || inboxId <= 0) return null;
        try {
            SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            String rawMap = prefs.getString("flutter.pref_inboxes_map_json", "");
            if (rawMap != null && !rawMap.isEmpty()) {
                JSONObject mapObj = new JSONObject(rawMap);
                String cached = mapObj.optString(String.valueOf(inboxId), "");
                if (cached != null && !cached.trim().isEmpty()) {
                    return cached.trim();
                }
            }

            // Fallback: busca lista de caixas de entrada da API e atualiza cache
            String baseUrl = prefs.getString("flutter.chatwoot_url", "");
            if (baseUrl == null || baseUrl.isEmpty()) baseUrl = prefs.getString("chatwoot_url", "");
            String token = prefs.getString("flutter.chatwoot_token", "");
            if (token == null || token.isEmpty()) token = prefs.getString("chatwoot_token", "");
            int accId = accountId > 0 ? accountId : getSavedAccountId(context);

            if (baseUrl == null || baseUrl.isEmpty() || token == null || token.isEmpty() || accId <= 0) return null;
            if (baseUrl.endsWith("/")) baseUrl = baseUrl.substring(0, baseUrl.length() - 1);

            URL url = new URL(baseUrl + "/api/v1/accounts/" + accId + "/inboxes");
            HttpURLConnection conn = (HttpURLConnection) url.openConnection();
            conn.setRequestMethod("GET");
            conn.setRequestProperty("Accept", "application/json");
            conn.setRequestProperty("api_access_token", token);
            conn.setConnectTimeout(6000);
            conn.setReadTimeout(6000);

            if (conn.getResponseCode() == 200) {
                java.io.BufferedReader br = new java.io.BufferedReader(new java.io.InputStreamReader(conn.getInputStream()));
                StringBuilder sb = new StringBuilder();
                String line;
                while ((line = br.readLine()) != null) sb.append(line);
                br.close();
                conn.disconnect();

                JSONObject resp = new JSONObject(sb.toString());
                JSONArray list = resp.optJSONArray("payload");
                if (list != null) {
                    JSONObject newMap = new JSONObject();
                    String foundName = null;
                    for (int i = 0; i < list.length(); i++) {
                        JSONObject ibx = list.optJSONObject(i);
                        if (ibx == null) continue;
                        int id = ibx.optInt("id", -1);
                        String name = ibx.optString("name", "").trim();
                        if (id > 0 && !name.isEmpty()) {
                            newMap.put(String.valueOf(id), name);
                            if (id == inboxId) foundName = name;
                        }
                    }
                    if (newMap.length() > 0) {
                        prefs.edit().putString("flutter.pref_inboxes_map_json", newMap.toString()).apply();
                    }
                    return foundName;
                }
            } else {
                conn.disconnect();
            }
        } catch (Exception ignored) {}
        return null;
    }

    private static void buildAndShowMessagingNotification(Context context, int conversationId, int accountId, String title, String body, String senderName, String avatarUrl, long messageId, String inboxName) {
        if (!shouldNotify(context, conversationId, messageId, body)) {
            return;
        }
        android.os.PowerManager pm = (android.os.PowerManager) context.getSystemService(Context.POWER_SERVICE);
        android.os.PowerManager.WakeLock wakeLock = null;
        if (pm != null) {
            try {
                wakeLock = pm.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "chatwoot:notif_wakelock");
                wakeLock.acquire(5000);
            } catch (Exception ignored) {}
        }

        try {
            createNotificationChannel(context);

            // 1. Carrega ou atualiza histórico de mensagens da conversa no SharedPreferences
            SharedPreferences notifPrefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
            String historyKey = "conv_history_" + conversationId;
            String rawJson = notifPrefs.getString(historyKey, "[]");

            List<MessageItem> messages = new ArrayList<>();
            try {
                JSONArray arr = new JSONArray(rawJson);
                for (int i = 0; i < arr.length(); i++) {
                    JSONObject obj = arr.getJSONObject(i);
                    messages.add(new MessageItem(
                        obj.optString("sender"),
                        obj.optString("text"),
                        obj.optLong("time")
                    ));
                }
            } catch (Exception ignored) {}

            String effectiveSender = (senderName != null && !senderName.trim().isEmpty()) ? senderName.trim() : (title != null ? title.trim() : "Cliente");
            String effectiveBody = (body != null && !body.trim().isEmpty()) ? body.trim() : "Nova mensagem";

            // Se for nova mensagem do cliente (não resposta local vazia)
            if (!effectiveBody.isEmpty()) {
                messages.add(new MessageItem(effectiveSender, effectiveBody, System.currentTimeMillis()));
            }

            // Mantém as últimas 10 mensagens para exibir no histórico da notificação
            if (messages.size() > 10) {
                messages = messages.subList(messages.size() - 10, messages.size());
            }

            // Salva histórico atualizado
            try {
                JSONArray arr = new JSONArray();
                for (MessageItem item : messages) {
                    JSONObject obj = new JSONObject();
                    obj.put("sender", item.sender);
                    obj.put("text", item.text);
                    obj.put("time", item.timestamp);
                    arr.put(obj);
                }
                notifPrefs.edit().putString(historyKey, arr.toString()).apply();
            } catch (Exception ignored) {}

            // 2. Foto de Perfil do Contato (Avatar circular como no WhatsApp)
            Bitmap avatarBitmap = getCircularAvatarBitmap(context, avatarUrl, effectiveSender);
            IconCompat avatarIcon = avatarBitmap != null ? IconCompat.createWithBitmap(avatarBitmap) : null;

            // 3. Constrói o MessagingStyle sem duplicar o nome do contato e sem cortar o nome da Caixa de Entrada:
            // - Topo (ConversationTitle): somente o rótulo da Caixa de Entrada (sempre inteiro, mesmo se o nome do contato for longo)
            // - Remetente (Person): nome do contato exibido uma única vez logo abaixo
            String cleanInbox = (inboxName != null && !inboxName.trim().isEmpty()) ? inboxName.trim() : null;
            String displayTitle = cleanInbox != null ? cleanInbox : effectiveSender;

            Person userPerson = new Person.Builder().setName("Você").build();
            NotificationCompat.MessagingStyle style = new NotificationCompat.MessagingStyle(userPerson);
            if (cleanInbox != null) {
                // Mantém setGroupConversation(false) para exibir apenas 1 foto circular no topo,
                // enquanto exibe a Caixa de Entrada na linha 1 e o Nome do Contato uma única vez na linha 2
                style.setConversationTitle(cleanInbox);
                style.setGroupConversation(false);
            } else {
                style.setConversationTitle(null);
                style.setGroupConversation(false);
            }

            for (MessageItem item : messages) {
                Person senderPerson;
                if ("Você".equals(item.sender)) {
                    senderPerson = userPerson;
                } else {
                    Person.Builder pBuilder = new Person.Builder().setName(item.sender);
                    if (avatarIcon != null) {
                        pBuilder.setIcon(avatarIcon);
                    }
                    senderPerson = pBuilder.build();
                }
                style.addMessage(new NotificationCompat.MessagingStyle.Message(
                    item.text,
                    item.timestamp,
                    senderPerson
                ));
            }

            // 4. PendingIntent para abrir DIRETO a conversa no app ao tocar
            Intent openIntent = new Intent(context, MainActivity.class);
            openIntent.setAction("OPEN_CHAT_" + conversationId);
            openIntent.setFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_NEW_TASK);
            openIntent.putExtra("conversationId", conversationId);
            int flags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                flags |= PendingIntent.FLAG_IMMUTABLE;
            }
            PendingIntent contentPendingIntent = PendingIntent.getActivity(context, conversationId, openIntent, flags);

            // 5. Ação "Responder" com RemoteInput (Direct Reply na barra de notificações)
            RemoteInput remoteInput = new RemoteInput.Builder(KEY_TEXT_REPLY)
                .setLabel("Responder...")
                .build();

            Intent replyIntent = new Intent(context, NotificationActionReceiver.class);
            replyIntent.setAction(NotificationActionReceiver.ACTION_REPLY);
            replyIntent.putExtra(NotificationActionReceiver.EXTRA_CONVERSATION_ID, conversationId);
            replyIntent.putExtra(NotificationActionReceiver.EXTRA_ACCOUNT_ID, accountId);
            replyIntent.putExtra(NotificationActionReceiver.EXTRA_TITLE, title);

            int replyFlags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                replyFlags |= PendingIntent.FLAG_MUTABLE;
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                replyFlags |= PendingIntent.FLAG_IMMUTABLE;
            }

            PendingIntent replyPendingIntent = PendingIntent.getBroadcast(
                context,
                conversationId + 1000,
                replyIntent,
                replyFlags
            );

            NotificationCompat.Action replyAction = new NotificationCompat.Action.Builder(
                0,
                "Responder",
                replyPendingIntent
            ).addRemoteInput(remoteInput)
             .setAllowGeneratedReplies(true)
             .build();

            // 6. Ação "Marcar como lida"
            Intent readIntent = new Intent(context, NotificationActionReceiver.class);
            readIntent.setAction(NotificationActionReceiver.ACTION_MARK_READ);
            readIntent.putExtra(NotificationActionReceiver.EXTRA_CONVERSATION_ID, conversationId);
            readIntent.putExtra(NotificationActionReceiver.EXTRA_ACCOUNT_ID, accountId);

            PendingIntent readPendingIntent = PendingIntent.getBroadcast(
                context,
                conversationId + 2000,
                readIntent,
                flags
            );

            NotificationCompat.Action readAction = new NotificationCompat.Action.Builder(
                0,
                "Marcar como lida",
                readPendingIntent
            ).build();

            int iconId = getSmallIconId(context);

            Uri soundUri;
            try {
                soundUri = Uri.parse(ContentResolver.SCHEME_ANDROID_RESOURCE + "://" + context.getPackageName() + "/" + R.raw.chatwoot_notification);
            } catch (Exception e) {
                soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION);
            }

            // 7. Monta a Notificação da Conversa individual com Avatar em Destaque + Rótulo da Caixa de Entrada
            NotificationCompat.Builder builder = new NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(iconId)
                .setStyle(style)
                .setContentTitle(displayTitle)
                .setContentText(effectiveBody)
                .setContentIntent(contentPendingIntent)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setSound(soundUri)
                .setDefaults(NotificationCompat.DEFAULT_VIBRATE | NotificationCompat.DEFAULT_LIGHTS)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .addAction(replyAction)
                .addAction(readAction);

            // Define a foto de perfil circular como LargeIcon na notificação (estilo WhatsApp)
            if (avatarBitmap != null) {
                builder.setLargeIcon(avatarBitmap);
            }

            NotificationManagerCompat nm = NotificationManagerCompat.from(context);
            nm.notify(conversationId, builder.build());

        } catch (Throwable t) {
            android.util.Log.e("ChatwootNotif", "Erro em showMessagingNotification, aplicando fallback simples: " + t.getMessage(), t);
            try {
                // Fallback robusto nativo
                NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm != null) {
                    Intent openIntent = new Intent(context, MainActivity.class);
                    openIntent.setAction("OPEN_CHAT_" + conversationId);
                    openIntent.setFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_NEW_TASK);
                    openIntent.putExtra("conversationId", conversationId);
                    int flags = PendingIntent.FLAG_UPDATE_CURRENT;
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        flags |= PendingIntent.FLAG_IMMUTABLE;
                    }
                    PendingIntent pi = PendingIntent.getActivity(context, conversationId, openIntent, flags);

                    Notification.Builder fb = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                        ? new Notification.Builder(context, CHANNEL_ID)
                        : new Notification.Builder(context);

                    fb.setSmallIcon(R.mipmap.ic_launcher)
                      .setContentTitle(title != null ? title : "Chatwoot Helper")
                      .setContentText(body != null ? body : "Nova mensagem")
                      .setAutoCancel(true)
                      .setContentIntent(pi);

                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.JELLY_BEAN) {
                        fb.setStyle(new Notification.BigTextStyle().bigText(body != null ? body : ""));
                        fb.setPriority(Notification.PRIORITY_HIGH);
                    }
                    fb.setDefaults(Notification.DEFAULT_ALL);
                    nm.notify(conversationId, fb.build());
                }
            } catch (Throwable t2) {
                android.util.Log.e("ChatwootNotif", "Falha definitiva ao disparar notificacao: " + t2.getMessage(), t2);
            }
        } finally {
            if (wakeLock != null && wakeLock.isHeld()) {
                try { wakeLock.release(); } catch (Exception ignored) {}
            }
        }
    }

    /**
     * Obtém ou gera uma foto de perfil circular para a notificação (estilo WhatsApp).
     */
    public static Bitmap getCircularAvatarBitmap(Context context, String avatarUrl, String senderName) {
        Bitmap src = null;
        if (avatarUrl != null && !avatarUrl.trim().isEmpty()) {
            String cleanUrl = avatarUrl.trim();
            // Se a URL for relativa (ex: /rails/active_storage/blobs/redirect/...), concatena com o baseUrl
            if (cleanUrl.startsWith("/")) {
                try {
                    SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
                    String baseUrl = prefs.getString("flutter.chatwoot_url", "");
                    if (baseUrl == null || baseUrl.isEmpty()) {
                        baseUrl = prefs.getString("chatwoot_url", "");
                    }
                    if (baseUrl != null && !baseUrl.isEmpty()) {
                        if (baseUrl.endsWith("/")) baseUrl = baseUrl.substring(0, baseUrl.length() - 1);
                        cleanUrl = baseUrl + cleanUrl;
                    }
                } catch (Exception ignored) {}
            }

            if (cleanUrl.startsWith("http://") || cleanUrl.startsWith("https://")) {
                try {
                    URL url = new URL(cleanUrl);
                    HttpURLConnection conn = (HttpURLConnection) url.openConnection();
                    conn.setConnectTimeout(1200);
                    conn.setReadTimeout(1500);
                    conn.setInstanceFollowRedirects(true);
                    conn.setDoInput(true);
                    conn.connect();
                    if (conn.getResponseCode() == 200) {
                        InputStream is = conn.getInputStream();
                        src = BitmapFactory.decodeStream(is);
                        is.close();
                    }
                    conn.disconnect();
                } catch (Exception ignored) {}
            }
        }

        if (src != null) {
            return toCircularBitmap(src);
        }

        // Se o contato não tiver foto ou falhar o download, gera avatar circular com inicial estilizada (estilo WhatsApp)
        return generateInitialsAvatar(senderName);
    }

    private static Bitmap toCircularBitmap(Bitmap bitmap) {
        int width = bitmap.getWidth();
        int height = bitmap.getHeight();
        int size = Math.min(width, height);

        Bitmap output = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(output);

        final Paint paint = new Paint();
        final Rect rect = new Rect((width - size) / 2, (height - size) / 2, (width + size) / 2, (height + size) / 2);
        final Rect dest = new Rect(0, 0, size, size);
        final RectF rectF = new RectF(dest);

        paint.setAntiAlias(true);
        canvas.drawARGB(0, 0, 0, 0);
        canvas.drawOval(rectF, paint);

        paint.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.SRC_IN));
        canvas.drawBitmap(bitmap, rect, dest, paint);

        return output;
    }

    private static Bitmap generateInitialsAvatar(String name) {
        int size = 140;
        Bitmap bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);

        // Cores vibrantes estilo WhatsApp / Google
        int[] palette = {
            0xFF10B981, // Verde
            0xFF3B82F6, // Azul
            0xFF8B5CF6, // Roxo
            0xFFEC4899, // Rosa
            0xFFF59E0B, // Âmbar
            0xFF06B6D4, // Ciano
            0xFFEF4444  // Vermelho
        };

        String cleanName = (name != null && !name.trim().isEmpty()) ? name.trim() : "C";
        int colorIndex = Math.abs(cleanName.hashCode()) % palette.length;
        int bgColor = palette[colorIndex];

        Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        bgPaint.setColor(bgColor);
        canvas.drawCircle(size / 2f, size / 2f, size / 2f, bgPaint);

        String initial = cleanName.substring(0, 1).toUpperCase();
        Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        textPaint.setColor(0xFFFFFFFF);
        textPaint.setTextSize(64f);
        textPaint.setFakeBoldText(true);
        textPaint.setTextAlign(Paint.Align.CENTER);

        Rect bounds = new Rect();
        textPaint.getTextBounds(initial, 0, initial.length(), bounds);
        float y = (size / 2f) + (bounds.height() / 2f) - bounds.bottom;

        canvas.drawText(initial, size / 2f, y, textPaint);
        return bitmap;
    }

    public static void clearConversationHistory(Context context, int conversationId) {
        SharedPreferences notifPrefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        notifPrefs.edit().remove("conv_history_" + conversationId).apply();
    }

    public static void appendOutgoingReply(Context context, int conversationId, String replyText) {
        SharedPreferences notifPrefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        String historyKey = "conv_history_" + conversationId;
        String rawJson = notifPrefs.getString(historyKey, "[]");

        try {
            JSONArray arr = new JSONArray(rawJson);
            JSONObject obj = new JSONObject();
            obj.put("sender", "Você");
            obj.put("text", replyText);
            obj.put("time", System.currentTimeMillis());
            arr.put(obj);
            notifPrefs.edit().putString(historyKey, arr.toString()).apply();
        } catch (Exception ignored) {}
    }

    private static class MessageItem {
        final String sender;
        final String text;
        final long timestamp;

        MessageItem(String sender, String text, long timestamp) {
            this.sender = sender;
            this.text = text;
            this.timestamp = timestamp;
        }
    }
}

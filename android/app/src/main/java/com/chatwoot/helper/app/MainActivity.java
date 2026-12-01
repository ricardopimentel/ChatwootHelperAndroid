package com.chatwoot.helper.app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.OpenableColumns;
import android.webkit.MimeTypeMap;
import androidx.annotation.NonNull;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

public class MainActivity extends FlutterActivity {
    private static final String CHANNEL = "com.chatwoot.helper/share";
    private static final String NOTIF_CHANNEL = "com.chatwoot.helper/notifications";
    private static final String NOTIF_CHANNEL_ID = "chatwoot_messages_v3";

    private MethodChannel shareChannel;
    private MethodChannel notifChannel;
    private final List<Map<String, String>> sharedMediaList = new ArrayList<>();
    private Integer pendingConversationId = null;
    private Integer pendingContactId = null;
    private Integer pendingTabIndex = null;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        checkIntentForConversation(getIntent());
    }

    private void checkIntentForConversation(Intent intent) {
        if (intent != null && intent.hasExtra("conversationId")) {
            int cid = intent.getIntExtra("conversationId", -1);
            if (cid > 0) {
                pendingConversationId = cid;
            }
        }
        if (intent != null && intent.hasExtra("contactId")) {
            int contactId = intent.getIntExtra("contactId", -1);
            if (contactId > 0) {
                pendingContactId = contactId;
            }
        }
        if (intent != null && intent.hasExtra("openTab")) {
            int tabIdx = intent.getIntExtra("openTab", -1);
            if (tabIdx >= 0) {
                pendingTabIndex = tabIdx;
            }
        }
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);

        // Inicia verificação periódica em segundo plano de backup
        ChatwootAlarmReceiver.schedulePeriodicAlarm(this);

        // 1. Canal de Compartilhamento (Share Target)
        shareChannel = new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), CHANNEL);
        shareChannel.setMethodCallHandler((call, result) -> {
            if ("getSharedMedia".equals(call.method)) {
                result.success(new ArrayList<>(sharedMediaList));
            } else if ("clearSharedMedia".equals(call.method)) {
                sharedMediaList.clear();
                result.success(true);
            } else {
                result.notImplemented();
            }
        });

        // 2. Canal de Notificações Nativas do Android
        createNotificationChannel();
        notifChannel = new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), NOTIF_CHANNEL);
        MassSenderForegroundService.setActionListener(action -> runOnUiThread(() -> {
            if (notifChannel != null) {
                notifChannel.invokeMethod("onMassSenderAction", action);
            }
        }));
        notifChannel.setMethodCallHandler((call, result) -> {
            if ("showNotification".equals(call.method)) {
                int id = call.argument("id") != null ? ((Number) call.argument("id")).intValue() : (int) (System.currentTimeMillis() % 100000);
                String title = call.argument("title");
                String body = call.argument("body");
                Integer convId = call.argument("conversationId");
                String inboxName = call.argument("inboxName");
                String avatarUrl = call.argument("avatarUrl");
                boolean sound = call.argument("sound") == null || Boolean.TRUE.equals(call.argument("sound"));
                boolean vibrate = call.argument("vibrate") == null || Boolean.TRUE.equals(call.argument("vibrate"));
                showNotification(id, title, body, convId, inboxName, avatarUrl, sound, vibrate);
                result.success(true);
            } else if ("getInitialConversationId".equals(call.method)) {
                result.success(pendingConversationId);
                pendingConversationId = null;
            } else if ("getInitialContactId".equals(call.method)) {
                result.success(pendingContactId);
                pendingContactId = null;
            } else if ("getInitialTab".equals(call.method)) {
                result.success(pendingTabIndex);
                pendingTabIndex = null;
            } else if ("startOrUpdateMassSenderNotification".equals(call.method)) {
                int processed = call.argument("processed") != null ? ((Number) call.argument("processed")).intValue() : 0;
                int total = call.argument("total") != null ? ((Number) call.argument("total")).intValue() : 1;
                int successCount = call.argument("successCount") != null ? ((Number) call.argument("successCount")).intValue() : 0;
                int errorCount = call.argument("errorCount") != null ? ((Number) call.argument("errorCount")).intValue() : 0;
                String statusText = call.argument("statusText");
                String inboxName = call.argument("inboxName");
                boolean isPaused = Boolean.TRUE.equals(call.argument("isPaused"));

                Intent svcIntent = new Intent(this, MassSenderForegroundService.class);
                svcIntent.setAction(MassSenderForegroundService.ACTION_START_OR_UPDATE);
                svcIntent.putExtra("processed", processed);
                svcIntent.putExtra("total", total);
                svcIntent.putExtra("successCount", successCount);
                svcIntent.putExtra("errorCount", errorCount);
                svcIntent.putExtra("statusText", statusText != null ? statusText : "");
                svcIntent.putExtra("inboxName", inboxName != null ? inboxName : "");
                svcIntent.putExtra("isPaused", isPaused);

                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(svcIntent);
                    } else {
                        startService(svcIntent);
                    }
                    result.success(true);
                } catch (Exception e) {
                    result.success(false);
                }
            } else if ("finishMassSenderNotification".equals(call.method)) {
                int successCount = call.argument("successCount") != null ? ((Number) call.argument("successCount")).intValue() : 0;
                int errorCount = call.argument("errorCount") != null ? ((Number) call.argument("errorCount")).intValue() : 0;
                int total = call.argument("total") != null ? ((Number) call.argument("total")).intValue() : 0;
                boolean cancelled = Boolean.TRUE.equals(call.argument("cancelled"));
                String inboxName = call.argument("inboxName");

                Intent svcIntent = new Intent(this, MassSenderForegroundService.class);
                svcIntent.setAction(MassSenderForegroundService.ACTION_FINISH);
                svcIntent.putExtra("successCount", successCount);
                svcIntent.putExtra("errorCount", errorCount);
                svcIntent.putExtra("total", total);
                svcIntent.putExtra("cancelled", cancelled);
                svcIntent.putExtra("inboxName", inboxName != null ? inboxName : "");

                try {
                    startService(svcIntent);
                    result.success(true);
                } catch (Exception e) {
                    result.success(false);
                }
            } else if ("syncReminderAlarms".equals(call.method)) {
                @SuppressWarnings("unchecked")
                List<Map<String, Object>> alarms = (List<Map<String, Object>>) call.argument("alarms");
                ReminderAlarmReceiver.syncAlarms(this, alarms);
                result.success(true);
            } else if ("clearInitialConversationId".equals(call.method)) {
                pendingConversationId = null;
                result.success(true);
            } else if ("setActiveConversationId".equals(call.method)) {
                int convId = call.argument("conversationId") != null ? ((Number) call.argument("conversationId")).intValue() : -1;
                ChatwootNotificationHelper.setActiveConversationId(convId);
                result.success(true);
            } else if ("cancelNotification".equals(call.method)) {
                int id = ((Number) call.argument("id")).intValue();
                NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm != null) nm.cancel(id);
                result.success(true);
            } else if ("cancelAll".equals(call.method)) {
                NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm != null) nm.cancelAll();
                result.success(true);
            } else if ("isBatteryOptimizationIgnored".equals(call.method)) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    android.os.PowerManager pm = (android.os.PowerManager) getSystemService(Context.POWER_SERVICE);
                    boolean isIgnored = pm != null && pm.isIgnoringBatteryOptimizations(getPackageName());
                    result.success(isIgnored);
                } else {
                    result.success(true);
                }
            } else if ("requestIgnoreBatteryOptimizations".equals(call.method)) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    try {
                        Intent intent = new Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS);
                        intent.setData(Uri.parse("package:" + getPackageName()));
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                        startActivity(intent);
                        result.success(true);
                    } catch (Exception e) {
                        try {
                            Intent intent = new Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS);
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                            startActivity(intent);
                            result.success(true);
                        } catch (Exception e2) {
                            result.success(false);
                        }
                    }
                } else {
                    result.success(true);
                }
            } else if ("openAppSettings".equals(call.method)) {
                try {
                    Intent intent = new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
                    intent.setData(Uri.parse("package:" + getPackageName()));
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    startActivity(intent);
                    result.success(true);
                } catch (Exception e) {
                    result.success(false);
                }
            } else {
                result.notImplemented();
            }
        });

        // Se o app foi aberto através de um compartilhamento
        handleIntent(getIntent());
    }

    private void createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel channel = new NotificationChannel(
                NOTIF_CHANNEL_ID,
                "Mensagens do Chatwoot",
                NotificationManager.IMPORTANCE_HIGH
            );
            channel.setDescription("Notificações de novas mensagens e atendimentos");
            channel.enableVibration(true);
            channel.setShowBadge(true);

            Uri customSound = Uri.parse(ContentResolver.SCHEME_ANDROID_RESOURCE + "://" + getPackageName() + "/" + R.raw.chatwoot_notification);
            android.media.AudioAttributes audioAttributes = new android.media.AudioAttributes.Builder()
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION_COMMUNICATION_INSTANT)
                .build();
            channel.setSound(customSound, audioAttributes);
            NotificationManager nm = getSystemService(NotificationManager.class);
            if (nm != null) {
                nm.createNotificationChannel(channel);
            }
        }
    }

    private void showNotification(int id, String title, String body, Integer conversationId, String inboxName, String avatarUrl, boolean sound, boolean vibrate) {
        int convId = conversationId != null ? conversationId : id;
        try {
            ChatwootNotificationHelper.showMessagingNotification(this, convId, -1, title, body, null, avatarUrl, 0, inboxName);
        } catch (Throwable t) {
            try {
                NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm != null) {
                    Intent intent = new Intent(this, MainActivity.class);
                    intent.setAction(Intent.ACTION_MAIN);
                    intent.addCategory(Intent.CATEGORY_LAUNCHER);
                    intent.setFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
                    intent.putExtra("conversationId", convId);
                    int flags = PendingIntent.FLAG_UPDATE_CURRENT;
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        flags |= PendingIntent.FLAG_IMMUTABLE;
                    }
                    PendingIntent pendingIntent = PendingIntent.getActivity(this, id, intent, flags);
                    Notification.Builder builder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                        ? new Notification.Builder(this, NOTIF_CHANNEL_ID)
                        : new Notification.Builder(this);

                    builder.setSmallIcon(R.mipmap.ic_launcher)
                        .setContentTitle(title != null ? title : "Chatwoot Helper")
                        .setContentText(body != null ? body : "Nova mensagem recebida")
                        .setAutoCancel(true)
                        .setContentIntent(pendingIntent);

                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.JELLY_BEAN) {
                        builder.setStyle(new Notification.BigTextStyle().bigText(body != null ? body : ""));
                        builder.setPriority(Notification.PRIORITY_HIGH);
                    }
                    if (vibrate) {
                        builder.setVibrate(new long[]{0, 250, 150, 250});
                    }
                    if (sound) {
                        builder.setDefaults(Notification.DEFAULT_SOUND);
                    }
                    nm.notify(convId, builder.build());
                }
            } catch (Throwable ignored) {}
        }
    }

    @Override
    protected void onNewIntent(@NonNull Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleIntent(intent);
        checkIntentForConversation(intent);

        if (intent != null && intent.hasExtra("conversationId")) {
            int cid = intent.getIntExtra("conversationId", -1);
            if (cid > 0) {
                pendingConversationId = cid;
                if (notifChannel != null) {
                    notifChannel.invokeMethod("onOpenConversation", cid);
                }
            }
        }

        if (intent != null && intent.hasExtra("contactId")) {
            int contactId = intent.getIntExtra("contactId", -1);
            if (contactId > 0) {
                pendingContactId = contactId;
                if (notifChannel != null) {
                    notifChannel.invokeMethod("onOpenContact", contactId);
                }
            }
        }

        if (intent != null && intent.hasExtra("openTab")) {
            int tabIdx = intent.getIntExtra("openTab", -1);
            if (tabIdx >= 0) {
                pendingTabIndex = tabIdx;
                if (notifChannel != null) {
                    notifChannel.invokeMethod("onOpenTab", tabIdx);
                }
            }
        }

        if (shareChannel != null && !sharedMediaList.isEmpty()) {
            shareChannel.invokeMethod("onSharedMediaReceived", new ArrayList<>(sharedMediaList));
        }
    }

    private void handleIntent(Intent intent) {
        if (intent == null) return;
        String action = intent.getAction();
        String type = intent.getType();

        if (Intent.ACTION_SEND.equals(action) && type != null) {
            sharedMediaList.clear();
            if ("text/plain".equals(type) || !intent.hasExtra(Intent.EXTRA_STREAM)) {
                String sharedText = intent.getStringExtra(Intent.EXTRA_TEXT);
                if (sharedText != null && !sharedText.trim().isEmpty()) {
                    Map<String, String> item = new HashMap<>();
                    item.put("type", "text");
                    item.put("text", sharedText);
                    sharedMediaList.add(item);
                }
            } else {
                Uri streamUri = intent.getParcelableExtra(Intent.EXTRA_STREAM);
                if (streamUri != null) {
                    Map<String, String> item = processUri(streamUri, type);
                    if (item != null) {
                        String sharedText = intent.getStringExtra(Intent.EXTRA_TEXT);
                        if (sharedText != null) item.put("text", sharedText);
                        sharedMediaList.add(item);
                    }
                }
            }
        } else if (Intent.ACTION_SEND_MULTIPLE.equals(action) && type != null) {
            sharedMediaList.clear();
            ArrayList<Uri> streamUris = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM);
            if (streamUris != null) {
                for (Uri uri : streamUris) {
                    Map<String, String> item = processUri(uri, type);
                    if (item != null) {
                        sharedMediaList.add(item);
                    }
                }
            }
        }
    }

    private Map<String, String> processUri(Uri uri, String fallbackMimeType) {
        if (uri == null) return null;
        try {
            ContentResolver resolver = getContentResolver();
            String mimeType = resolver.getType(uri);
            if (mimeType == null) mimeType = fallbackMimeType;

            String fileName = null;
            try (Cursor cursor = resolver.query(uri, null, null, null, null)) {
                if (cursor != null && cursor.moveToFirst()) {
                    int nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                    if (nameIndex != -1) {
                        fileName = cursor.getString(nameIndex);
                    }
                }
            } catch (Exception ignored) {}

            if (fileName == null || fileName.isEmpty()) {
                String ext = null;
                if (mimeType != null) {
                    ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(mimeType);
                }
                fileName = "share_" + System.currentTimeMillis() + (ext != null ? "." + ext : "");
            }

            File cacheDir = new File(getCacheDir(), "shared_media");
            if (!cacheDir.exists()) {
                cacheDir.mkdirs();
            }

            File destFile = new File(cacheDir, fileName);
            try (InputStream in = resolver.openInputStream(uri);
                 FileOutputStream out = new FileOutputStream(destFile)) {
                if (in == null) return null;
                byte[] buffer = new byte[8192];
                int bytesRead;
                while ((bytesRead = in.read(buffer)) != -1) {
                    out.write(buffer, 0, bytesRead);
                }
                out.flush();
            }

            Map<String, String> item = new HashMap<>();
            item.put("type", "file");
            item.put("path", destFile.getAbsolutePath());
            item.put("name", fileName);
            item.put("mimeType", mimeType != null ? mimeType : "*/*");
            return item;
        } catch (Exception e) {
            e.printStackTrace();
            return null;
        }
    }
}

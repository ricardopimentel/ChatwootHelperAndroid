package com.chatwoot.helper.app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.graphics.Color;
import android.media.AudioAttributes;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.IBinder;
import android.os.PowerManager;
import androidx.annotation.Nullable;
import androidx.core.app.NotificationCompat;

public class MassSenderForegroundService extends Service {
    public static final String CHANNEL_LIVE_ID = "chatwoot_mass_sender_live_v1";
    public static final String CHANNEL_DONE_ID = "chatwoot_mass_sender_done_v1";
    public static final int NOTIF_ID_LIVE = 88410;
    public static final int NOTIF_ID_DONE = 88411;

    public static final String ACTION_START_OR_UPDATE = "com.chatwoot.helper.app.MASS_SENDER_UPDATE";
    public static final String ACTION_FINISH = "com.chatwoot.helper.app.MASS_SENDER_FINISH";
    public static final String ACTION_TOGGLE_PAUSE = "com.chatwoot.helper.app.MASS_SENDER_TOGGLE_PAUSE";
    public static final String ACTION_CANCEL = "com.chatwoot.helper.app.MASS_SENDER_CANCEL";

    public interface ActionListener {
        void onAction(String action);
    }

    private static volatile ActionListener actionListener;
    private PowerManager.WakeLock wakeLock;
    private boolean isForegroundStarted = false;

    public static void setActionListener(ActionListener listener) {
        actionListener = listener;
    }

    @Nullable
    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        createChannels(this);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent == null) {
            return START_NOT_STICKY;
        }

        String action = intent.getAction();
        if (ACTION_TOGGLE_PAUSE.equals(action)) {
            if (actionListener != null) {
                actionListener.onAction("toggle_pause");
            }
            return START_NOT_STICKY;
        }

        if (ACTION_CANCEL.equals(action)) {
            if (actionListener != null) {
                actionListener.onAction("cancel");
            }
            return START_NOT_STICKY;
        }

        if (ACTION_FINISH.equals(action)) {
            int successCount = intent.getIntExtra("successCount", 0);
            int errorCount = intent.getIntExtra("errorCount", 0);
            int total = intent.getIntExtra("total", 0);
            boolean cancelled = intent.getBooleanExtra("cancelled", false);
            String inboxName = intent.getStringExtra("inboxName");

            releaseWakeLock();
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    stopForeground(STOP_FOREGROUND_REMOVE);
                } else {
                    stopForeground(true);
                }
            } catch (Exception ignored) {}
            isForegroundStarted = false;

            showFinishedNotification(this, successCount, errorCount, total, cancelled, inboxName);
            stopSelf();
            return START_NOT_STICKY;
        }

        // ACTION_START_OR_UPDATE
        acquireWakeLock();

        int processed = intent.getIntExtra("processed", 0);
        int total = Math.max(1, intent.getIntExtra("total", 1));
        int successCount = intent.getIntExtra("successCount", 0);
        int errorCount = intent.getIntExtra("errorCount", 0);
        String statusText = intent.getStringExtra("statusText");
        String inboxName = intent.getStringExtra("inboxName");
        boolean isPaused = intent.getBooleanExtra("isPaused", false);

        Notification notif = buildLiveNotification(
                this,
                processed,
                total,
                successCount,
                errorCount,
                statusText != null ? statusText : "Enviando mensagens...",
                inboxName,
                isPaused
        );

        if (!isForegroundStarted) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(NOTIF_ID_LIVE, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
                } else {
                    startForeground(NOTIF_ID_LIVE, notif);
                }
                isForegroundStarted = true;
            } catch (Exception e) {
                NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm != null) nm.notify(NOTIF_ID_LIVE, notif);
            }
        } else {
            NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm != null) nm.notify(NOTIF_ID_LIVE, notif);
        }

        return START_NOT_STICKY;
    }

    @Override
    public void onDestroy() {
        releaseWakeLock();
        isForegroundStarted = false;
        super.onDestroy();
    }

    private void acquireWakeLock() {
        try {
            if (wakeLock == null) {
                PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
                if (pm != null) {
                    wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "chatwoot:mass_sender_wakelock");
                    wakeLock.setReferenceCounted(false);
                }
            }
            if (wakeLock != null && !wakeLock.isHeld()) {
                // Limite de segurança de 2 horas para disparos grandes
                wakeLock.acquire(2 * 60 * 60 * 1000L);
            }
        } catch (Exception ignored) {}
    }

    private void releaseWakeLock() {
        try {
            if (wakeLock != null && wakeLock.isHeld()) {
                wakeLock.release();
            }
        } catch (Exception ignored) {}
    }

    public static void createChannels(Context context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;

            // Canal Vivo (silencioso, visível em tempo real na barra e tela bloqueada)
            NotificationChannel liveChannel = new NotificationChannel(
                    CHANNEL_LIVE_ID,
                    "Disparo em Massa (Ao Vivo)",
                    NotificationManager.IMPORTANCE_DEFAULT
            );
            liveChannel.setDescription("Notificação viva com barra de progresso dos disparos em andamento");
            liveChannel.setSound(null, null);
            liveChannel.enableVibration(false);
            liveChannel.setShowBadge(false);
            liveChannel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            nm.createNotificationChannel(liveChannel);

            // Canal de Conclusão (com som suave ao terminar)
            Uri soundUri;
            try {
                soundUri = Uri.parse(ContentResolver.SCHEME_ANDROID_RESOURCE + "://" + context.getPackageName() + "/" + R.raw.chatwoot_notification);
            } catch (Exception e) {
                soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION);
            }
            AudioAttributes audioAttrs = new AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .build();

            NotificationChannel doneChannel = new NotificationChannel(
                    CHANNEL_DONE_ID,
                    "Conclusão de Disparos",
                    NotificationManager.IMPORTANCE_HIGH
            );
            doneChannel.setDescription("Aviso quando o envio em massa é finalizado");
            doneChannel.enableVibration(true);
            doneChannel.setSound(soundUri, audioAttrs);
            doneChannel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            nm.createNotificationChannel(doneChannel);
        }
    }

    private static int getSmallIconId(Context context) {
        try {
            int id = context.getResources().getIdentifier("ic_notification", "drawable", context.getPackageName());
            if (id != 0) return id;
        } catch (Exception ignored) {}
        return R.mipmap.ic_launcher;
    }

    private static PendingIntent buildOpenDisparosIntent(Context context) {
        Intent openIntent = new Intent(context, MainActivity.class);
        openIntent.setAction("OPEN_MASS_SENDER_TAB");
        openIntent.setFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_NEW_TASK);
        openIntent.putExtra("openTab", 2);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            flags |= PendingIntent.FLAG_IMMUTABLE;
        }
        return PendingIntent.getActivity(context, 88401, openIntent, flags);
    }

    private static PendingIntent buildServiceActionIntent(Context context, String action, int reqCode) {
        Intent i = new Intent(context, MassSenderForegroundService.class);
        i.setAction(action);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            flags |= PendingIntent.FLAG_IMMUTABLE;
        }
        return PendingIntent.getService(context, reqCode, i, flags);
    }

    private static Notification buildLiveNotification(
            Context context,
            int processed,
            int total,
            int successCount,
            int errorCount,
            String statusText,
            String inboxName,
            boolean isPaused
    ) {
        createChannels(context);
        int percent = total > 0 ? Math.min(100, Math.round((processed * 100f) / total)) : 0;
        String cleanInbox = (inboxName != null && !inboxName.trim().isEmpty()) ? inboxName.trim() : null;

        String titlePrefix = isPaused ? "Disparo Pausado" : "Disparo em Massa";
        String title = titlePrefix + " • " + processed + "/" + total + " (" + percent + "%)";
        String statsLine = "✓ " + successCount + " enviados • ✕ " + errorCount + " falhas";
        String fullBody = statusText + "\n" + statsLine;

        PendingIntent contentPi = buildOpenDisparosIntent(context);
        PendingIntent pausePi = buildServiceActionIntent(context, ACTION_TOGGLE_PAUSE, 88402);
        PendingIntent cancelPi = buildServiceActionIntent(context, ACTION_CANCEL, 88403);
        int iconId = getSmallIconId(context);

        // Android 16 (API 36+): Usa Notification.ProgressStyle (Notificação Viva / Live Update estilo Delivery/Now Bar)
        if (Build.VERSION.SDK_INT >= 36) {
            try {
                Notification.ProgressStyle progressStyle = new Notification.ProgressStyle()
                        .setStyledByProgress(true)
                        .setProgress(processed);

                int segmentColor = isPaused
                        ? Color.parseColor("#F59E0B")
                        : Color.parseColor("#38BDF8");

                progressStyle.addProgressSegment(
                        new Notification.ProgressStyle.Segment(Math.max(1, total)).setColor(segmentColor)
                );

                Bundle extras = new Bundle();
                extras.putBoolean("android.requestPromotedOngoing", true);

                Notification.Builder b = new Notification.Builder(context, CHANNEL_LIVE_ID)
                        .setSmallIcon(iconId)
                        .setContentTitle(title)
                        .setContentText(statusText)
                        .setStyle(progressStyle)
                        .setOngoing(true)
                        .setOnlyAlertOnce(true)
                        .setColor(segmentColor)
                        .setVisibility(Notification.VISIBILITY_PUBLIC)
                        .setCategory(Notification.CATEGORY_PROGRESS)
                        .setContentIntent(contentPi)
                        .setShortCriticalText(processed + "/" + total)
                        .addExtras(extras)
                        .addAction(new Notification.Action.Builder(null, isPaused ? "Retomar" : "Pausar", pausePi).build())
                        .addAction(new Notification.Action.Builder(null, "Cancelar", cancelPi).build());

                if (cleanInbox != null) {
                    b.setSubText(cleanInbox);
                }

                return b.build();
            } catch (Throwable ignored) {
                // Fallback seguro caso o OEM não suporte ProgressStyle completo
            }
        }

        // Android 8 a 15 (e fallback universal): Barra de progresso viva contínua + ações Pausar/Cancelar
        NotificationCompat.Builder builder = new NotificationCompat.Builder(context, CHANNEL_LIVE_ID)
                .setSmallIcon(iconId)
                .setContentTitle(title)
                .setContentText(statusText)
                .setStyle(new NotificationCompat.BigTextStyle().bigText(fullBody))
                .setProgress(total, processed, false)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setColor(isPaused ? Color.parseColor("#F59E0B") : Color.parseColor("#38BDF8"))
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setContentIntent(contentPi)
                .addAction(0, isPaused ? "Retomar" : "Pausar", pausePi)
                .addAction(0, "Cancelar", cancelPi);

        if (cleanInbox != null) {
            builder.setSubText(cleanInbox);
        }

        return builder.build();
    }

    private static void showFinishedNotification(
            Context context,
            int successCount,
            int errorCount,
            int total,
            boolean cancelled,
            String inboxName
    ) {
        createChannels(context);
        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;

        // Remove notificação viva residual se existir
        nm.cancel(NOTIF_ID_LIVE);

        String title = cancelled ? "Disparo Cancelado" : "Disparo em Massa Concluído ✓";
        String body = "✓ " + successCount + " de " + total + " enviados" + (errorCount > 0 ? " • ✕ " + errorCount + " falhas" : "");

        NotificationCompat.Builder builder = new NotificationCompat.Builder(context, CHANNEL_DONE_ID)
                .setSmallIcon(getSmallIconId(context))
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setColor(cancelled ? Color.parseColor("#F59E0B") : Color.parseColor("#10B981"))
                .setContentIntent(buildOpenDisparosIntent(context));

        if (inboxName != null && !inboxName.trim().isEmpty()) {
            builder.setSubText(inboxName.trim());
        }

        nm.notify(NOTIF_ID_DONE, builder.build());
    }
}

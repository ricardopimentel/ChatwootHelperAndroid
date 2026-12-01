package com.chatwoot.helper.app;

import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.media.AudioAttributes;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;
import androidx.core.app.NotificationCompat;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.List;
import java.util.Map;

public class ReminderAlarmReceiver extends BroadcastReceiver {
    public static final String CHANNEL_ID = "chatwoot_reminders_v1";
    private static final String PREFS_NAME = "ChatwootReminderAlarms";
    private static final String KEY_ALARMS_JSON = "scheduled_alarms_json";
    private static final String ACTION_FIRE_REMINDER = "com.chatwoot.helper.app.ACTION_FIRE_REMINDER";

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null) return;
        String action = intent.getAction();

        if (Intent.ACTION_BOOT_COMPLETED.equals(action)
                || "android.intent.action.QUICKBOOT_POWERON".equals(action)
                || "com.htc.intent.action.QUICKBOOT_POWERON".equals(action)) {
            rescheduleFromPrefs(context);
            return;
        }

        int requestCode = intent.getIntExtra("requestCode", (int) (System.currentTimeMillis() % 100000));
        int contactId = intent.getIntExtra("contactId", -1);
        String title = intent.getStringExtra("title");
        String body = intent.getStringExtra("body");

        if (title == null || title.isEmpty()) {
            title = "Lembrete de Contato";
        }
        if (body == null) {
            body = "";
        }

        showReminderNotification(context, requestCode, contactId, title, body);
    }

    public static void createReminderChannel(Context context) {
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
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .build();

            NotificationChannel channel = new NotificationChannel(
                    CHANNEL_ID,
                    "Lembretes de Contatos",
                    NotificationManager.IMPORTANCE_HIGH
            );
            channel.setDescription("Alertas agendados para lembretes de contatos no Chatwoot");
            channel.enableVibration(true);
            channel.setVibrationPattern(new long[]{0, 300, 150, 300});
            channel.setShowBadge(true);
            channel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            channel.setSound(soundUri, audioAttributes);
            nm.createNotificationChannel(channel);
        }
    }

    private static void showReminderNotification(Context context, int notifId, int contactId, String title, String body) {
        createReminderChannel(context);

        Intent openIntent = new Intent(context, MainActivity.class);
        openIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        if (contactId > 0) {
            openIntent.putExtra("contactId", contactId);
        }

        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            flags |= PendingIntent.FLAG_IMMUTABLE;
        }
        PendingIntent pendingIntent = PendingIntent.getActivity(context, notifId, openIntent, flags);

        int iconId = R.mipmap.ic_launcher;
        try {
            int custom = context.getResources().getIdentifier("ic_notification", "drawable", context.getPackageName());
            if (custom != 0) iconId = custom;
        } catch (Exception ignored) {}

        NotificationCompat.Builder builder = new NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(iconId)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(new NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setAutoCancel(true)
                .setDefaults(NotificationCompat.DEFAULT_VIBRATE)
                .setContentIntent(pendingIntent);

        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm != null) {
            nm.notify(notifId, builder.build());
        }
    }

    public static void syncAlarms(Context context, List<Map<String, Object>> alarmsList) {
        if (context == null) return;
        createReminderChannel(context);

        SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);

        // 1. Cancela alarmes previamente agendados
        try {
            String prevJson = prefs.getString(KEY_ALARMS_JSON, "[]");
            JSONArray prevArr = new JSONArray(prevJson);
            for (int i = 0; i < prevArr.length(); i++) {
                JSONObject obj = prevArr.optJSONObject(i);
                if (obj != null) {
                    int rc = obj.optInt("requestCode", -1);
                    if (rc > 0 && am != null) {
                        cancelSingleAlarm(context, am, rc);
                    }
                }
            }
        } catch (Exception ignored) {}

        // 2. Agenda todos os alarmes futuros recebidos
        JSONArray newArr = new JSONArray();
        long now = System.currentTimeMillis();

        if (alarmsList != null && am != null) {
            for (Map<String, Object> item : alarmsList) {
                try {
                    Object rcObj = item.get("requestCode");
                    Object cidObj = item.get("contactId");
                    Object trigObj = item.get("triggerAtMillis");
                    String title = item.get("title") != null ? String.valueOf(item.get("title")) : "Lembrete";
                    String body = item.get("body") != null ? String.valueOf(item.get("body")) : "";

                    if (rcObj == null || trigObj == null) continue;
                    int rc = ((Number) rcObj).intValue();
                    int contactId = cidObj != null ? ((Number) cidObj).intValue() : -1;
                    long triggerAt = ((Number) trigObj).longValue();

                    if (triggerAt <= now) continue;

                    scheduleSingleAlarm(context, am, rc, contactId, title, body, triggerAt);

                    JSONObject obj = new JSONObject();
                    obj.put("requestCode", rc);
                    obj.put("contactId", contactId);
                    obj.put("title", title);
                    obj.put("body", body);
                    obj.put("triggerAtMillis", triggerAt);
                    newArr.put(obj);
                } catch (Exception ignored) {}
            }
        }

        prefs.edit().putString(KEY_ALARMS_JSON, newArr.toString()).apply();
    }

    private static void rescheduleFromPrefs(Context context) {
        try {
            SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
            AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
            if (am == null) return;

            String savedJson = prefs.getString(KEY_ALARMS_JSON, "[]");
            JSONArray arr = new JSONArray(savedJson);
            long now = System.currentTimeMillis();
            for (int i = 0; i < arr.length(); i++) {
                JSONObject obj = arr.optJSONObject(i);
                if (obj == null) continue;
                int rc = obj.optInt("requestCode", -1);
                int cid = obj.optInt("contactId", -1);
                String title = obj.optString("title", "Lembrete");
                String body = obj.optString("body", "");
                long triggerAt = obj.optLong("triggerAtMillis", 0);
                if (rc > 0 && triggerAt > now) {
                    scheduleSingleAlarm(context, am, rc, cid, title, body, triggerAt);
                }
            }
        } catch (Exception ignored) {}
    }

    private static void scheduleSingleAlarm(Context context, AlarmManager am, int requestCode, int contactId, String title, String body, long triggerAtMillis) {
        Intent intent = new Intent(context, ReminderAlarmReceiver.class);
        intent.setAction(ACTION_FIRE_REMINDER);
        intent.putExtra("requestCode", requestCode);
        intent.putExtra("contactId", contactId);
        intent.putExtra("title", title);
        intent.putExtra("body", body);

        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            flags |= PendingIntent.FLAG_IMMUTABLE;
        }
        PendingIntent pi = PendingIntent.getBroadcast(context, requestCode, intent, flags);

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                if (am.canScheduleExactAlarms()) {
                    am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
                } else {
                    am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
            } else {
                am.setExact(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
            }
        } catch (SecurityException e) {
            am.set(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi);
        }
    }

    private static void cancelSingleAlarm(Context context, AlarmManager am, int requestCode) {
        Intent intent = new Intent(context, ReminderAlarmReceiver.class);
        intent.setAction(ACTION_FIRE_REMINDER);
        int flags = PendingIntent.FLAG_NO_CREATE;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            flags |= PendingIntent.FLAG_IMMUTABLE;
        }
        PendingIntent pi = PendingIntent.getBroadcast(context, requestCode, intent, flags);
        if (pi != null) {
            am.cancel(pi);
            pi.cancel();
        }
    }
}

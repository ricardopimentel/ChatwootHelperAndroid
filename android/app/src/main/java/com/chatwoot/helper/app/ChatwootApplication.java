package com.chatwoot.helper.app;

import io.flutter.app.FlutterApplication;

public class ChatwootApplication extends FlutterApplication {
    @Override
    public void onCreate() {
        super.onCreate();
        // Garante que o canal de notificações exista antes de qualquer push ou serviço ser invocado
        ChatwootNotificationHelper.createNotificationChannel(this);
        ChatwootAlarmReceiver.schedulePeriodicAlarm(this);
    }
}

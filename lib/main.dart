import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'core/constants/app_colors.dart';
import 'core/constants/app_theme.dart';
import 'core/services/notification_service.dart';
import 'core/theme/app_liquid_glass.dart';
import 'views/splash_screen.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
    await NotificationService.handleRemoteMessage(message);
  } catch (_) {}
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Inicializa localização pt_BR para DateFormat
  try {
    await initializeDateFormatting('pt_BR', null);
  } catch (_) {}

  // Inicializa engine e shaders do Liquid Glass (iOS 26)
  await AppLiquidGlass.init();

  // Inicializa o Firebase para Push Notifications em segundo plano
  try {
    await Firebase.initializeApp().timeout(const Duration(seconds: 4));
    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
  } catch (_) {}

  // Tratamento global de erros para evitar telas vermelhas
  ErrorWidget.builder = (FlutterErrorDetails details) {
    debugPrint('Flutter ErrorWidget capturado: ${details.exception}');
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF131D31),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF1E293B)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.info_outline_rounded, size: 15, color: Color(0xFF94A3B8)),
          SizedBox(width: 8),
          Text(
            'Mensagem indisponível',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
          ),
        ],
      ),
    );
  };

  // Configura a barra de status e navegação do Android no tema escuro
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: AppColors.bgSecondary,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  runApp(const ChatwootHelperApp());
}

class ChatwootHelperApp extends StatelessWidget {
  const ChatwootHelperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Chatwoot Helper',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: const SplashScreen(),
    );
  }
}

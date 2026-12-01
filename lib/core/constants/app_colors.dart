import 'package:flutter/material.dart';

/// Cores do tema Chatwoot Helper fiéis à extensão
class AppColors {
  // Fundos
  static const Color bgPrimary = Color(0xFF0B0F19);
  static const Color bgSecondary = Color(0xFF131B2E);
  static const Color bgTertiary = Color(0xFF1E2942);
  static const Color bgInput = Color(0xFF0F172A);

  // Bordas e Divisores
  static const Color border = Color(0x14FFFFFF); // rgba(255, 255, 255, 0.08)
  static const Color borderLight = Color(0x28FFFFFF);

  // Tipografia
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);

  // Cores de Ação e Destaque
  static const Color primary = Color(0xFF2B6CB0);
  static const Color primaryLight = Color(0xFF3A75A4);
  static const Color accent = Color(0xFF38BDF8);

  // Status
  static const Color success = Color(0xFF10B981); // Verde para conversas/resolvido
  static const Color warning = Color(0xFFF59E0B); // Âmbar para reabrir/lembretes
  static const Color danger = Color(0xFFEF4444);  // Vermelho para erros/exclusão
  static const Color info = Color(0xFF0284C7);    // Azul informativo

  // Menções (@)
  static const Color mentionBadgeBg = Color(0xFF342576);
  static const Color mentionPurple = Color(0xFFA855F7);
  static const Color mentionText = Color(0xFFD6D3F1);

  // Balões de Mensagem
  static const Color outgoingBubble = Color(0xFF1E3A5F);
  static const Color incomingBubble = Color(0xFF162032);
}

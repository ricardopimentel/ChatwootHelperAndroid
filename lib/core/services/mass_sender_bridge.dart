import 'package:flutter/foundation.dart';

class MassSenderTarget {
  final int? contactId;
  final String name;
  final String phone;
  final String? reminderTitle;
  final String? reminderDescription;

  const MassSenderTarget({
    this.contactId,
    required this.name,
    required this.phone,
    this.reminderTitle,
    this.reminderDescription,
  });
}

/// Ponte reativa para enviar contatos filtrados da aba Lembretes diretamente para a aba Disparos
class MassSenderBridge {
  static final ValueNotifier<List<MassSenderTarget>?> pendingTargetsNotifier =
      ValueNotifier<List<MassSenderTarget>?>(null);
  static final ValueNotifier<String?> pendingSourceLabelNotifier = ValueNotifier<String?>(null);
  static final ValueNotifier<int?> switchTabRequestNotifier = ValueNotifier<int?>(null);

  static void sendTargetsToMassSender({
    required List<MassSenderTarget> targets,
    required String sourceLabel,
  }) {
    pendingSourceLabelNotifier.value = sourceLabel;
    pendingTargetsNotifier.value = List<MassSenderTarget>.from(targets);
    // Índice 2 = Aba Disparos no HomeScreen
    switchTabRequestNotifier.value = 2;
  }

  static void clearPending() {
    pendingTargetsNotifier.value = null;
    pendingSourceLabelNotifier.value = null;
  }
}

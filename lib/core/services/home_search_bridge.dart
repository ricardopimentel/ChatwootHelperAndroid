import 'package:flutter/foundation.dart';

/// Ponte leve entre o botão de busca flutuante iOS 26 (`LiquidGlassTabBarAction`)
/// na `HomeScreen` e as telas de Conversas e Lembretes.
class HomeSearchBridge {
  HomeSearchBridge._();

  /// Estado atual da busca aberta na aba Conversas (índice 0).
  static final ValueNotifier<bool> chatsSearchOpen = ValueNotifier<bool>(false);

  /// Estado atual da busca aberta na aba Lembretes (índice 1).
  static final ValueNotifier<bool> remindersSearchOpen = ValueNotifier<bool>(false);

  /// Modo de entrada ativo na aba Disparos: `0` = CSV, `1` = Manual.
  static final ValueNotifier<int> massSenderInputMode = ValueNotifier<int>(0);

  /// Disparadores incrementais para alternar a busca ou ação contextual de cada aba.
  static final ValueNotifier<int> chatsToggleTick = ValueNotifier<int>(0);
  static final ValueNotifier<int> remindersToggleTick = ValueNotifier<int>(0);
  static final ValueNotifier<int> massSenderPrimaryActionTick = ValueNotifier<int>(0);

  /// Solicita alternar a busca da aba ativa (0 = Conversas, 1 = Lembretes).
  static void requestToggleForTab(int tabIndex) {
    if (tabIndex == 0) {
      chatsToggleTick.value = chatsToggleTick.value + 1;
    } else if (tabIndex == 1) {
      remindersToggleTick.value = remindersToggleTick.value + 1;
    }
  }

  /// Dispara a ação principal da aba Disparos (Importar CSV ou Adicionar Manual conforme modo ativo).
  static void requestMassSenderPrimaryAction() {
    massSenderPrimaryActionTick.value = massSenderPrimaryActionTick.value + 1;
  }
}

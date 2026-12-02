# Padrão de Modal — Seleção de Contatos e Envio (Encaminhamento / Compartilhamento)

Referência oficial: `lib/widgets/forward_message_modal.dart`

## 1. Estética e Tokens Visuais (Vidro Fosco Uniforme)
- **Container externo**:
  - `ClipRRect(borderRadius: BorderRadius.vertical(top: Radius.circular(28)))`
  - `BackdropFilter(filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22))`
  - Borda externa: `Colors.white.withOpacity(0.24)` (`width: 1.0`)
  - Sombra suave: `BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 24, offset: Offset(0, -4))`
- **Parte superior (Cabeçalho + Busca + Chips de Caixas)**:
  - Fundo uniforme acinzentado fosco (sem degradê diagonal para escuro): `Colors.white.withOpacity(0.14)`
  - Borda inferior: `Colors.white.withOpacity(0.14)` (`width: 0.8`)
  - **Alça de deslizamento** centralizada no topo: `40x4`, `borderRadius: 2`, `Colors.white.withOpacity(0.32)`
  - **Ícone do título com preenchimento translúcido**: container `padding: 8`, `Colors.white.withOpacity(0.12)`, `borderRadius: 12`, borda `Colors.white.withOpacity(0.22)` (`width: 0.8`), ícone branco `20px`
- **Parte inferior (Lista de Contatos / Conversas Ativas)**:
  - Fundo uniforme mais fosco e harmônico com o topo: `Colors.white.withOpacity(0.105)`
  - Divisores entre itens: `Colors.white.withOpacity(0.08)` (`height: 1`)
  - Avatar sem foto (fallback): círculo vidro neutro `Colors.white.withOpacity(0.14)` + borda `Colors.white.withOpacity(0.24)` + iniciais brancas
- **Barra inferior de ação (exibida ao marcar 1+ contatos)**:
  - Fundo uniforme igual ao topo: `Colors.white.withOpacity(0.14)`
  - Borda superior: `Colors.white.withOpacity(0.16)` (`width: 0.8`)
- **Regra de cores (Azul exclusivo)**:
  - Azul (`#255784` → `#3A75A4`) **somente** para as **caixas de seleção marcadas** (círculo `24x24` com check branco) e o **botão principal de envio** (`ElevatedButton` `#255784`).

## 2. Fluxo Funcional (Caixa de Entrada + Conversas Ativas + Busca de Contatos)
1. **Seleção de Caixa de Entrada**:
   - Chips das caixas disponíveis abaixo do campo de busca (sem opção ambígua `"Todas"` e sem seletor duplicado no topo).
   - Caixa padrão já vem pré-selecionada.
2. **Lista Padrão (busca vazia)**:
   - Exibe somente **Conversas Ativas** (`status: 'open'`) da caixa selecionada (`CONVERSAS ATIVAS (N)`).
3. **Pesquisa de Contatos (campo preenchido)**:
   - Pesquisa na API de contatos do Chatwoot (`ChatwootService.searchContactsApi`) com debounce de `300ms`, mesclando/deduplicando com contatos ativos da caixa selecionada (`CONTATOS ENCONTRADOS (N)`).
   - Se o usuário digitar um telefone válido (`>= 8` dígitos) sem correspondência exata, oferece opção selecionável para enviar diretamente para esse número pela caixa selecionada.
4. **Seleção Múltipla Persistente**:
   - Sem botões individuais de envio por linha; tocar na linha marca/desmarca o contato.
   - Seleções permanecem salvas em `Map<String, _ForwardTarget>` mesmo ao fazer múltiplas pesquisas ou trocar de caixa.
   - Faixa horizontal de chips removíveis acima do botão principal de envio + botão `Limpar` no topo.
5. **Envio em Lote**:
   - Reaproveita conversa ativa se `conversationId != null`; caso contrário, usa `ChatwootService.openOrCreateConversation` para localizar ou criar a conversa na caixa selecionada antes de enviar a mensagem/mídia.

## 3. Próxima Aplicação Planejada
- **Menu de Compartilhamento (Share Target)**: `lib/views/share/share_target_screen.dart`

# Chatwoot Helper - Aplicativo Android (Flutter)

Aplicativo Android desenvolvido em Flutter para gerenciar e atender conversas do **Chatwoot**, replicando e expandindo as funcionalidades da extensão **Chatwoot Helper**.

---

## 📱 Funcionalidades Implementadas

1. **Autenticação & Conexão Segura**:
   - Conexão flexível via URL da instância e Token de Acesso do Agente (API Key).
   - Armazenamento com criptografia nativa (`flutter_secure_storage`).

2. **Atendimento em Tempo Real & Filtros**:
   - Listagem com abas: **Em Progresso**, **Minhas**, **Menções (@)** e **Concluídas**.
   - Barra de pesquisa instantânea por nome, telefone ou trecho da última mensagem.
   - Balões de conversa no padrão *Dark Glassmorphism* idêntico à extensão.

3. **Finalizar ou Reabrir Conversas**:
   - Diálogo estilizado de confirmação com ícones de status (verde esmeralda / âmbar).
   - Suporte a envio de transcrição automática por e-mail.

4. **Assistente de Inteligência Artificial (Google Gemini)**:
   - Geração de sugestões de resposta contextuais e empáticas com 1 toque.
   - Correção e aprimoramento de tom (formal, amigável ou direto).

5. **Gestão de Lembretes**:
   - Criação de lembretes com data/hora vinculados a contatos.
   - Conclusão rápida com checkbox e exportação para CSV.

6. **Disparo em Massa (Planilha CSV)**:
   - Seleção de arquivos `.csv` com identificação automática de colunas (`Nome`, `Telefone`).
   - Personalização de texto com interpolação de `{nome}`.
   - Intervalo randômico anti-bloqueio configurável.

---

## 🚀 Como Executar ou Gerar o APK

### 1. Pré-requisitos
- Flutter SDK 3.x instalado e adicionado ao PATH do Windows.
- Android SDK (já configurado no seu sistema em `%LOCALAPPDATA%\Android\Sdk`).

### 2. Baixar as dependências
```bash
cd d:\Documentos\Projetos\chatwoot_helper_app
flutter pub get
```

### 3. Rodar no celular ou emulador
Conecte o aparelho via cabo USB (com Depuração USB ativada):
```bash
flutter run
```

### 4. Gerar o arquivo APK para distribuição
Para gerar o arquivo `.apk` de instalação direta:
```bash
flutter build apk --release
```
O arquivo gerado estará em:
`build/app/outputs/flutter-apk/app-release.apk`

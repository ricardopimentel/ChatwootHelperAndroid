import 'package:flutter/material.dart';
import '../core/constants/app_colors.dart';
import '../core/network/api_client.dart';
import '../core/services/notification_service.dart';
import '../core/storage/storage_service.dart';
import '../services/chatwoot_service.dart';
import 'home_screen.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  // Modo de login: 0 = E-mail e Senha, 1 = Token Manual
  int _authMode = 0;

  final _urlController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _tokenController = TextEditingController();
  final _geminiKeyController = TextEditingController();

  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _urlController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _tokenController.dispose();
    _geminiKeyController.dispose();
    super.dispose();
  }

  Future<void> _handleAuth() async {
    final url = _urlController.text.trim();

    if (url.isEmpty) {
      setState(() => _errorMessage = 'Por favor, informe a URL da sua instância Chatwoot.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      if (_authMode == 0) {
        // Login com E-mail e Senha
        final email = _emailController.text.trim();
        final password = _passwordController.text;

        if (email.isEmpty || password.isEmpty) {
          setState(() {
            _errorMessage = 'Informe o e-mail e a senha cadastrados no Chatwoot.';
            _isLoading = false;
          });
          return;
        }

        final result = await ChatwootService.loginWithPassword(
          url: url,
          email: email,
          password: password,
        );

        if (result == null || result['token'] == null) {
          setState(() {
            _errorMessage = 'Falha na autenticação. Verifique o servidor, e-mail e senha.';
            _isLoading = false;
          });
          return;
        }

        final token = result['token'] as String;
        final user = result['user'] as Map<String, dynamic>? ?? {};
        final accounts = result['accounts'] as List<dynamic>? ?? [];

        int? defaultAccountId;
        if (accounts.isNotEmpty) {
          final firstAcc = accounts.first as Map<String, dynamic>;
          defaultAccountId = firstAcc['id'] is int ? firstAcc['id'] : int.tryParse(firstAcc['id']?.toString() ?? '');
        }

        final userId = user['id'] is int ? user['id'] : int.tryParse(user['id']?.toString() ?? '');
        final userName = user['name'] as String?;
        final userEmail = user['email'] as String? ?? email;

        await StorageService.saveCredentials(
          url: url,
          token: token,
          accountId: defaultAccountId,
          userId: userId,
          userName: userName,
          userEmail: userEmail,
          geminiKey: _geminiKeyController.text.trim().isNotEmpty ? _geminiKeyController.text.trim() : null,
        );
      } else {
        // Login com Token Manual
        final token = _tokenController.text.trim();
        if (token.isEmpty) {
          setState(() {
            _errorMessage = 'Por favor, cole o Token de Acesso (API Key) do seu perfil.';
            _isLoading = false;
          });
          return;
        }

        final profile = await ChatwootService.validateProfile(url: url, token: token);
        if (profile == null) {
          setState(() {
            _errorMessage = 'Não foi possível conectar. Verifique a URL e o Token.';
            _isLoading = false;
          });
          return;
        }

        final accounts = profile['accounts'] as List<dynamic>? ?? [];
        int? defaultAccountId;
        if (accounts.isNotEmpty) {
          final firstAcc = accounts.first as Map<String, dynamic>;
          defaultAccountId = firstAcc['id'] is int ? firstAcc['id'] : int.tryParse(firstAcc['id']?.toString() ?? '');
        }

        final userId = profile['id'] is int ? profile['id'] : int.tryParse(profile['id']?.toString() ?? '');
        final userName = profile['name'] as String?;
        final userEmail = profile['email'] as String?;

        await StorageService.saveCredentials(
          url: url,
          token: token,
          accountId: defaultAccountId,
          userId: userId,
          userName: userName,
          userEmail: userEmail,
          geminiKey: _geminiKeyController.text.trim().isNotEmpty ? _geminiKeyController.text.trim() : null,
        );
      }

      ApiClient.reset();
      NotificationService.initialize().catchError((_) {});

      if (!mounted) return;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const HomeScreen()),
      );
    } catch (e) {
      setState(() {
        _errorMessage = 'Erro ao conectar: $e';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgPrimary,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primary.withOpacity(0.3),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Image.asset(
                      'assets/images/logo.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              const Center(
                child: Text(
                  'Chatwoot Helper',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              const Center(
                child: Text(
                  'Conecte-se para gerenciar conversas e mídias',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.textMuted,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 28),

              // Segmented Tabs: E-mail e Senha / Token
              Container(
                decoration: BoxDecoration(
                  color: AppColors.bgSecondary,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                padding: const EdgeInsets.all(4),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _authMode = 0),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: BoxDecoration(
                            color: _authMode == 0 ? AppColors.primary : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Center(
                            child: Text(
                              'E-mail e Senha',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: _authMode == 0 ? Colors.white : AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _authMode = 1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: BoxDecoration(
                            color: _authMode == 1 ? AppColors.primary : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Center(
                            child: Text(
                              'Token Manual',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: _authMode == 1 ? Colors.white : AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.danger.withOpacity(0.3)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: AppColors.danger, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(color: AppColors.danger, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Campo: URL
              const Text(
                'Servidor / URL da Instância',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _urlController,
                keyboardType: TextInputType.url,
                style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'Ex: https://chatwoot.suaempresa.com',
                  prefixIcon: Icon(Icons.link_rounded, size: 18, color: AppColors.textMuted),
                ),
              ),
              const SizedBox(height: 16),

              if (_authMode == 0) ...[
                // E-mail
                const Text(
                  'E-mail do Usuário',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                  decoration: const InputDecoration(
                    hintText: 'seu.email@empresa.com',
                    prefixIcon: Icon(Icons.mail_outline_rounded, size: 18, color: AppColors.textMuted),
                  ),
                ),
                const SizedBox(height: 16),

                // Senha
                const Text(
                  'Senha de Acesso',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                  decoration: InputDecoration(
                    hintText: '••••••••',
                    prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.textMuted),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                        size: 18,
                        color: AppColors.textMuted,
                      ),
                      onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ] else ...[
                // Token Manual
                const Text(
                  'Token de Acesso do Agente (API Key)',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _tokenController,
                  obscureText: true,
                  style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                  decoration: const InputDecoration(
                    hintText: 'Cole o token obtido no perfil do Chatwoot',
                    prefixIcon: Icon(Icons.key_rounded, size: 18, color: AppColors.textMuted),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Gemini API Key
              const Text(
                'Google Gemini API Key (Opcional)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _geminiKeyController,
                obscureText: true,
                style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'AIzaSy... (para sugestões e redação inteligente)',
                  prefixIcon: Icon(Icons.auto_awesome, size: 18, color: AppColors.textMuted),
                ),
              ),
              const SizedBox(height: 28),

              // Botão Conectar
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _handleAuth,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Text(
                          _authMode == 0 ? 'Entrar e Autenticar' : 'Conectar com Token',
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

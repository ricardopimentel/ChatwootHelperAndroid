import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmojiItem {
  final String emoji;
  final String keywords;
  final int category; // 1..6

  const _EmojiItem(this.emoji, this.keywords, this.category);
}

class EmojiPickerPanel extends StatefulWidget {
  final ValueChanged<String> onEmojiSelected;
  final double height;

  const EmojiPickerPanel({
    super.key,
    required this.onEmojiSelected,
    this.height = 280,
  });

  @override
  State<EmojiPickerPanel> createState() => _EmojiPickerPanelState();
}

class _EmojiPickerPanelState extends State<EmojiPickerPanel> {
  static const _recentPrefsKey = 'cw_recent_emojis_v1';
  static const _maxRecents = 28;
  static const List<String> _defaultPopular = [
    '👍', '🙏', '😊', '❤️', '😂', '✅', '🎉', '🔥', '👏', '😉', '🤝', '👌', '😍', '🙌',
  ];

  final _searchController = TextEditingController();
  int _activeCategory = 1; // 0 = Recentes, 1..6 = Categorias
  List<String> _recentEmojis = [];

  static const List<Map<String, dynamic>> _categories = [
    {'id': 0, 'icon': Icons.access_time_rounded, 'label': 'Recentes'},
    {'id': 1, 'emoji': '😀', 'label': 'Rostos'},
    {'id': 2, 'emoji': '👍', 'label': 'Gestos'},
    {'id': 3, 'emoji': '❤️', 'label': 'Símbolos'},
    {'id': 4, 'emoji': '🐶', 'label': 'Natureza'},
    {'id': 5, 'emoji': '🍔', 'label': 'Comidas'},
    {'id': 6, 'emoji': '💼', 'label': 'Objetos'},
  ];

  static const List<_EmojiItem> _catalog = [
    // 1 - Rostos & Expressões
    _EmojiItem('😀', 'sorriso feliz alegre rir contente smile happy', 1),
    _EmojiItem('😃', 'sorriso feliz alegre rir grande', 1),
    _EmojiItem('😄', 'sorriso feliz rindo alegre', 1),
    _EmojiItem('😁', 'sorriso dentes feliz empolgado', 1),
    _EmojiItem('😆', 'risada gargalhada rir muito haha', 1),
    _EmojiItem('😅', 'suor alivio nervoso rir ufa', 1),
    _EmojiItem('😂', 'chorando rir gargalhada kkk haha engracado lol', 1),
    _EmojiItem('🤣', 'rolando rir gargalhada kkk muito engracado', 1),
    _EmojiItem('😊', 'sorriso timido fofo feliz obrigado gentil', 1),
    _EmojiItem('😇', 'anjo inocente santo bom', 1),
    _EmojiItem('🙂', 'sorriso leve ok tudo bem normal', 1),
    _EmojiItem('🙃', 'invertido ironico sarcasmo ponta cabeca', 1),
    _EmojiItem('😉', 'piscada piscando combinado beleza wink', 1),
    _EmojiItem('😌', 'aliviado calmo paz tranquilo', 1),
    _EmojiItem('😍', 'apaixonado amor coracao olhos lindo amei', 1),
    _EmojiItem('🥰', 'amor carinho apaixonado coracoes fofo', 1),
    _EmojiItem('😘', 'beijo beijinho carinho amor', 1),
    _EmojiItem('😗', 'beijo assobio', 1),
    _EmojiItem('😋', 'delicia gostoso comida fome saboroso', 1),
    _EmojiItem('😛', 'lingua brincadeira zoeira', 1),
    _EmojiItem('😜', 'piscando lingua brincadeira doido', 1),
    _EmojiItem('🤪', 'doido maluco louco zoeira', 1),
    _EmojiItem('🤨', 'desconfiado duvida sobrancelha serio', 1),
    _EmojiItem('🧐', 'investigando monoculo analisando curioso', 1),
    _EmojiItem('🤓', 'nerd oculos estudioso inteligente', 1),
    _EmojiItem('😎', 'oculos sol legal estilo top chefe cool', 1),
    _EmojiItem('🤩', 'estrelas encantado incrivel uau maravilhoso', 1),
    _EmojiItem('🥳', 'festa parabens aniversario comemoracao', 1),
    _EmojiItem('😏', 'malicioso sorrisinho sabido', 1),
    _EmojiItem('😒', 'entediado chato serio desanimado', 1),
    _EmojiItem('😞', 'triste decepcionado desanimado', 1),
    _EmojiItem('😔', 'pensativo triste desculpa pena', 1),
    _EmojiItem('😟', 'preocupado nervoso triste', 1),
    _EmojiItem('😕', 'confuso duvida nao entendi', 1),
    _EmojiItem('🙁', 'triste chateado', 1),
    _EmojiItem('😣', 'esforco sofrendo dor', 1),
    _EmojiItem('😫', 'cansado exausto sono', 1),
    _EmojiItem('😩', 'cansado triste ai meu deus', 1),
    _EmojiItem('🥺', 'por favor pidao fofo emocionado', 1),
    _EmojiItem('😢', 'chorando lagrima triste pena', 1),
    _EmojiItem('😭', 'chorando muito triste desespero', 1),
    _EmojiItem('😤', 'bravo raiva bufando determinado', 1),
    _EmojiItem('😠', 'raiva bravo irritado', 1),
    _EmojiItem('😡', 'muito bravo furioso vermelho raiva', 1),
    _EmojiItem('🤬', 'palavrao furioso muito bravo', 1),
    _EmojiItem('🤯', 'mente explodindo chocado surpreso uau', 1),
    _EmojiItem('😳', 'vergonha corado surpreso chocado', 1),
    _EmojiItem('🥵', 'calor quente suor febre', 1),
    _EmojiItem('🥶', 'frio gelado congelando', 1),
    _EmojiItem('😱', 'susto medo grito chocado meu deus', 1),
    _EmojiItem('😨', 'medo assustado nervoso', 1),
    _EmojiItem('😰', 'ansioso suor preocupado nervoso', 1),
    _EmojiItem('😥', 'aliviado triste suor', 1),
    _EmojiItem('🤗', 'abraco carinho acolhimento bem vindo', 1),
    _EmojiItem('🤔', 'pensando duvida reflexao hmm', 1),
    _EmojiItem('🤭', 'ops rindo escondido surpresa', 1),
    _EmojiItem('🤫', 'silencio segredo shh quieto', 1),
    _EmojiItem('🤥', 'mentira pinoquio nariz', 1),
    _EmojiItem('😐', 'neutro sem reacao serio', 1),
    _EmojiItem('😑', 'sem paciencia serio cansado', 1),
    _EmojiItem('😬', 'constrangido tenso eita ops', 1),
    _EmojiItem('🙄', 'revirando olhos paciencia aff', 1),
    _EmojiItem('😮', 'surpreso boca aberta uau', 1),
    _EmojiItem('😲', 'chocado admirado uau', 1),
    _EmojiItem('🥱', 'bocejo sono cansado tedio', 1),
    _EmojiItem('😴', 'dormindo sono boa noite zzz', 1),
    _EmojiItem('🤤', 'babando comida delicia', 1),
    _EmojiItem('😵', 'tonto confuso zonzo', 1),
    _EmojiItem('🤐', 'boca fechada segredo ziper', 1),
    _EmojiItem('🤢', 'enjoo nojo mal estar', 1),
    _EmojiItem('🤧', 'espirro gripe resfriado saude', 1),
    _EmojiItem('😷', 'mascara doente medico saude', 1),
    _EmojiItem('🤒', 'febre termometro doente', 1),
    _EmojiItem('🤕', 'machucado curativo dor', 1),
    _EmojiItem('🤑', 'dinheiro rico cifrao lucro vendas', 1),
    _EmojiItem('🤠', 'cowboy chapeu sertanejo', 1),
    _EmojiItem('🤡', 'palhaco zoeira', 1),
    _EmojiItem('👻', 'fantasma susto halloween', 1),
    _EmojiItem('💀', 'caveira morto risada', 1),
    _EmojiItem('🤖', 'robo ia bot automacao tecnologia', 1),

    // 2 - Gestos & Pessoas
    _EmojiItem('👍', 'joinha ok positivo curti legal sim beleza combinado like', 2),
    _EmojiItem('👎', 'negativo nao descurti ruim dislike', 2),
    _EmojiItem('👌', 'ok perfeito certo combinado show', 2),
    _EmojiItem('✌️', 'paz vitoria dois tranquilo', 2),
    _EmojiItem('🤞', 'dedos cruzados sorte torcendo', 2),
    _EmojiItem('🤟', 'te amo rock gesto', 2),
    _EmojiItem('🤘', 'rock metal legal', 2),
    _EmojiItem('🤙', 'hang loose tranquilo me liga telefone', 2),
    _EmojiItem('👈', 'esquerda apontar aqui', 2),
    _EmojiItem('👉', 'direita apontar veja aqui link', 2),
    _EmojiItem('👆', 'cima apontar acima leia', 2),
    _EmojiItem('👇', 'baixo apontar abaixo link clique', 2),
    _EmojiItem('☝️', 'atencao importante dica um dedo', 2),
    _EmojiItem('✋', 'pare mao ola cinco', 2),
    _EmojiItem('🤚', 'mao pare oi', 2),
    _EmojiItem('👋', 'tchau oi ola aceno bem vindo saudacao', 2),
    _EmojiItem('💪', 'forca foco academia parabens voce consegue', 2),
    _EmojiItem('✍️', 'escrevendo anotando assinatura contrato', 2),
    _EmojiItem('🙏', 'obrigado por favor gratidao oracao amem deus', 2),
    _EmojiItem('🤝', 'acordo parceria fechado negocio aperto mao combinado', 2),
    _EmojiItem('👏', 'palmas parabens aplausos otimo excelente', 2),
    _EmojiItem('🙌', 'comemoracao oba viva gratidao sucesso', 2),
    _EmojiItem('👐', 'maos abertas abraco', 2),
    _EmojiItem('🤲', 'maos juntas pedido', 2),
    _EmojiItem('✊', 'punho forca resistencia', 2),
    _EmojiItem('👊', 'soco tamo junto parceria', 2),
    _EmojiItem('🫡', 'continencia sim senhor entendido respeito', 2),
    _EmojiItem('🫶', 'coracao maos amor carinho gratidao', 2),
    _EmojiItem('👀', 'olhos olhando vendo de olho curioso', 2),
    _EmojiItem('🧠', 'cerebro ideia inteligente mente ia', 2),
    _EmojiItem('👤', 'pessoa usuario contato cliente perfil', 2),
    _EmojiItem('👥', 'grupo equipe time clientes pessoas', 2),

    // 3 - Corações, Símbolos & Status
    _EmojiItem('❤️', 'coracao vermelho amor gostei amei heart love', 3),
    _EmojiItem('🧡', 'coracao laranja amor', 3),
    _EmojiItem('💛', 'coracao amarelo amizade amor', 3),
    _EmojiItem('💚', 'coracao verde saude esperanca', 3),
    _EmojiItem('💙', 'coracao azul confianca amor', 3),
    _EmojiItem('💜', 'coracao roxo amor carinho', 3),
    _EmojiItem('🖤', 'coracao preto', 3),
    _EmojiItem('🤍', 'coracao branco paz', 3),
    _EmojiItem('💔', 'coracao partido triste', 3),
    _EmojiItem('💕', 'dois coracoes amor carinho', 3),
    _EmojiItem('💖', 'coracao brilhante amor', 3),
    _EmojiItem('✨', 'brilho magica ia novo especial destaque', 3),
    _EmojiItem('⭐', 'estrela favorito avaliacao nota 5', 3),
    _EmojiItem('🌟', 'estrela brilhante destaque', 3),
    _EmojiItem('🔥', 'fogo quente top incrivel promocao oferta fire', 3),
    _EmojiItem('💥', 'explosao impacto novidade boom', 3),
    _EmojiItem('⚡', 'raio rapido energia instantaneo urgente', 3),
    _EmojiItem('💯', 'cem porcento perfeito nota 100 total', 3),
    _EmojiItem('✅', 'check verde certo confirmado concluido ok aprovado', 3),
    _EmojiItem('❌', 'erro xis vermelho cancelado errado nao', 3),
    _EmojiItem('⚠️', 'alerta aviso atencao cuidado perigo', 3),
    _EmojiItem('❗', 'exclamacao importante atencao urgente', 3),
    _EmojiItem('❓', 'interrogacao duvida pergunta', 3),
    _EmojiItem('ℹ️', 'informacao ajuda detalhes', 3),
    _EmojiItem('🔴', 'bolinha vermelha ocupado ao vivo', 3),
    _EmojiItem('🟢', 'bolinha verde online disponivel ativo', 3),
    _EmojiItem('🟡', 'bolinha amarela pendente aguardando', 3),
    _EmojiItem('🔵', 'bolinha azul', 3),
    _EmojiItem('➡️', 'seta direita proximo avance', 3),
    _EmojiItem('⬇️', 'seta baixo abaixo download', 3),
    _EmojiItem('🔄', 'atualizar sincronizar recarregar', 3),
    _EmojiItem('🎉', 'festa parabens comemoracao confete sucesso', 3),
    _EmojiItem('🎊', 'confete festa comemoracao', 3),
    _EmojiItem('🎈', 'balao festa aniversario', 3),
    _EmojiItem('🎁', 'presente brinde bonus surpresa', 3),
    _EmojiItem('🏆', 'trofeu campeao vencedor premio sucesso', 3),
    _EmojiItem('🚀', 'foguete lancamento rapido crescimento disparo', 3),

    // 4 - Animais & Natureza
    _EmojiItem('🐶', 'cachorro cao pet dog', 4),
    _EmojiItem('🐱', 'gato gatinho pet cat', 4),
    _EmojiItem('🐻', 'urso fofo', 4),
    _EmojiItem('🐼', 'panda fofo', 4),
    _EmojiItem('🦁', 'leao forca rei', 4),
    _EmojiItem('🐯', 'tigre', 4),
    _EmojiItem('🦊', 'raposa', 4),
    _EmojiItem('🐰', 'coelho pascoa', 4),
    _EmojiItem('🐵', 'macaco', 4),
    _EmojiItem('🙈', 'macaco olhos tapados vergonha nao vi', 4),
    _EmojiItem('🙉', 'macaco ouvidos', 4),
    _EmojiItem('🙊', 'macaco boca ops segredo', 4),
    _EmojiItem('🦋', 'borboleta natureza', 4),
    _EmojiItem('🐝', 'abelha mel', 4),
    _EmojiItem('🐢', 'tartaruga devagar lento', 4),
    _EmojiItem('🐬', 'golfinho mar', 4),
    _EmojiItem('🌸', 'flor cerejeira primavera rosa', 4),
    _EmojiItem('🌹', 'rosa flor amor romantico', 4),
    _EmojiItem('🌻', 'girassol flor sol alegria', 4),
    _EmojiItem('🌺', 'flor hibisco', 4),
    _EmojiItem('🍀', 'trevo quatro folhas sorte', 4),
    _EmojiItem('🌱', 'planta crescimento inicio', 4),
    _EmojiItem('☀️', 'sol bom dia calor verao dia', 4),
    _EmojiItem('🌤️', 'sol nuvem bom dia tarde', 4),
    _EmojiItem('🌙', 'lua boa noite dormir', 4),
    _EmojiItem('🌈', 'arco iris cores esperanca', 4),
    _EmojiItem('🌧️', 'chuva tempo', 4),
    _EmojiItem('🌊', 'onda mar praia', 4),

    // 5 - Comidas & Bebidas
    _EmojiItem('☕', 'cafe bom dia pausa trabalho espresso', 5),
    _EmojiItem('🍵', 'cha quente', 5),
    _EmojiItem('🥤', 'suco refrigerante bebida', 5),
    _EmojiItem('🍺', 'cerveja chopp sextou bar', 5),
    _EmojiItem('🍻', 'brinde cerveja comemoracao saude', 5),
    _EmojiItem('🥂', 'brinde champanhe festa ano novo', 5),
    _EmojiItem('🍷', 'vinho jantar', 5),
    _EmojiItem('🍕', 'pizza comida jantar', 5),
    _EmojiItem('🍔', 'hamburguer lanche comida', 5),
    _EmojiItem('🍟', 'batata frita lanche', 5),
    _EmojiItem('🌭', 'cachorro quente lanche', 5),
    _EmojiItem('🥪', 'sanduiche lanche', 5),
    _EmojiItem('🥗', 'salada saudavel almoco', 5),
    _EmojiItem('🍝', 'macarrao massa almoco', 5),
    _EmojiItem('🍣', 'sushi japones comida', 5),
    _EmojiItem('🥩', 'carne churrasco almoco', 5),
    _EmojiItem('🍰', 'bolo sobremesa aniversario doce', 5),
    _EmojiItem('🎂', 'bolo aniversario parabens vela festa', 5),
    _EmojiItem('🍫', 'chocolate doce', 5),
    _EmojiItem('🍦', 'sorvete gelado sobremesa', 5),
    _EmojiItem('🍩', 'rosquinha donut doce', 5),
    _EmojiItem('🍪', 'biscoito cookie', 5),
    _EmojiItem('🍎', 'maca fruta saude', 5),
    _EmojiItem('🍓', 'morango fruta', 5),
    _EmojiItem('🍉', 'melancia fruta', 5),
    _EmojiItem('🍌', 'banana fruta', 5),
    _EmojiItem('🍿', 'pipoca cinema filme', 5),

    // 6 - Objetos, Trabalho & Atendimento
    _EmojiItem('💼', 'trabalho maleta negocio escritorio', 6),
    _EmojiItem('📱', 'celular telefone smartphone whatsapp app', 6),
    _EmojiItem('💻', 'computador notebook pc trabalho', 6),
    _EmojiItem('📞', 'ligacao telefone atendimento contato', 6),
    _EmojiItem('📧', 'email correio mensagem', 6),
    _EmojiItem('📩', 'mensagem recebida email envio', 6),
    _EmojiItem('💬', 'conversa chat balao mensagem', 6),
    _EmojiItem('📄', 'documento arquivo pdf folha contrato', 6),
    _EmojiItem('📋', 'lista formulario cadastro checklist', 6),
    _EmojiItem('📎', 'anexo clipe arquivo enviar', 6),
    _EmojiItem('📁', 'pasta arquivos documentos', 6),
    _EmojiItem('📅', 'calendario data agenda agendamento reuniao', 6),
    _EmojiItem('⏰', 'alarme relogio horario lembrete prazo', 6),
    _EmojiItem('⏳', 'ampulheta aguardando espera tempo', 6),
    _EmojiItem('📌', 'fixar pin importante lembrete', 6),
    _EmojiItem('📍', 'localizacao endereco mapa onde', 6),
    _EmojiItem('🔔', 'sino notificacao alerta lembrete', 6),
    _EmojiItem('🔒', 'cadeado seguro privado senha', 6),
    _EmojiItem('🔑', 'chave acesso senha liberado', 6),
    _EmojiItem('💰', 'dinheiro pagamento pix valor financeiro', 6),
    _EmojiItem('💵', 'dinheiro nota pagamento', 6),
    _EmojiItem('💳', 'cartao credito debito pagamento', 6),
    _EmojiItem('🧾', 'nota fiscal recibo comprovante boleto', 6),
    _EmojiItem('📦', 'pacote entrega encomenda pedido caixa', 6),
    _EmojiItem('🚚', 'entrega frete caminhao envio', 6),
    _EmojiItem('🛒', 'carrinho compras loja pedido', 6),
    _EmojiItem('🏷️', 'etiqueta preco promocao desconto tag', 6),
    _EmojiItem('📊', 'grafico relatorio dados resultados', 6),
    _EmojiItem('📈', 'crescimento lucro alta vendas', 6),
    _EmojiItem('💡', 'ideia dica solucao lampada', 6),
    _EmojiItem('🔧', 'ferramenta suporte tecnico manutencao ajuste', 6),
    _EmojiItem('⚙️', 'configuracao ajustes engrenagem sistema', 6),
    _EmojiItem('📷', 'camera foto imagem', 6),
    _EmojiItem('🎥', 'video gravacao camera', 6),
    _EmojiItem('🎤', 'microfone audio voz gravar', 6),
    _EmojiItem('🎧', 'fone atendimento suporte ouvir', 6),
    _EmojiItem('🎓', 'formatura matricula curso escola faculdade educacao', 6),
    _EmojiItem('📚', 'livros estudo curso material escola', 6),
    _EmojiItem('🏥', 'hospital saude consulta clinica', 6),
    _EmojiItem('🏠', 'casa endereco moradia home', 6),
  ];

  @override
  void initState() {
    super.initState();
    _loadRecents();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadRecents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_recentPrefsKey) ?? [];
      if (mounted) {
        setState(() {
          _recentEmojis = saved;
          if (saved.isNotEmpty) {
            _activeCategory = 0; // Abre direto nos recentes se o usuário já tiver histórico
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _recordRecent(String emoji) async {
    final updated = List<String>.from(_recentEmojis);
    updated.remove(emoji);
    updated.insert(0, emoji);
    if (updated.length > _maxRecents) {
      updated.removeRange(_maxRecents, updated.length);
    }
    if (mounted) {
      setState(() => _recentEmojis = updated);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentPrefsKey, updated);
    } catch (_) {}
  }

  Future<void> _clearRecents() async {
    HapticFeedback.lightImpact();
    setState(() => _recentEmojis = []);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_recentPrefsKey);
    } catch (_) {}
  }

  String _normalize(String text) {
    const withDia = 'ÀÁÂÃÄÅàáâãäåÒÓÔÕÖØòóôõöøÈÉÊËèéêëÇçÌÍÎÏìíîïÙÚÛÜùúûüÿÑñ';
    const withoutDia = 'AAAAAAaaaaaaOOOOOOooooooEEEEeeeeCcIIIIiiiiUUUUuuuuyNn';
    var res = text;
    for (int i = 0; i < withDia.length; i++) {
      res = res.replaceAll(withDia[i], withoutDia[i]);
    }
    return res.toLowerCase().trim();
  }

  List<String> _getSearchResults(String query) {
    final q = _normalize(query);
    if (q.isEmpty) return const [];
    final terms = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final seen = <String>{};
    final out = <String>[];
    for (final item in _catalog) {
      final hay = '${item.emoji} ${_normalize(item.keywords)}';
      if (terms.every((t) => hay.contains(t))) {
        if (seen.add(item.emoji)) out.add(item.emoji);
      }
    }
    return out;
  }

  List<String> _getCategoryEmojis(int categoryId) {
    if (categoryId == 0) {
      return _recentEmojis.isNotEmpty ? _recentEmojis : _defaultPopular;
    }
    return _catalog.where((e) => e.category == categoryId).map((e) => e.emoji).toList();
  }

  void _handleTapEmoji(String emoji) {
    HapticFeedback.selectionClick();
    _recordRecent(emoji);
    widget.onEmojiSelected(emoji);
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchController.text.trim();
    final isSearching = query.isNotEmpty;
    final searchResults = isSearching ? _getSearchResults(query) : const <String>[];
    final currentList = isSearching ? searchResults : _getCategoryEmojis(_activeCategory);
    final showQuickRecentsStrip = !isSearching && _activeCategory != 0 && _recentEmojis.isNotEmpty;

    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        color: const Color(0xFF0B1220).withOpacity(0.55),
        border: Border(
          bottom: BorderSide(color: Colors.white.withOpacity(0.14), width: 0.8),
        ),
      ),
      child: Column(
        children: [
          // 1. Barra de Pesquisa de Emojis
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            child: Container(
              height: 36,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.10),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withOpacity(0.20), width: 0.9),
              ),
              child: TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 12.5, color: Colors.white),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Pesquisar emoji (ex: feliz, ok, coração, festa...)',
                  hintStyle: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.50)),
                  prefixIcon: Icon(Icons.search_rounded, size: 17, color: Colors.white.withOpacity(0.75)),
                  prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 34),
                  suffixIcon: isSearching
                      ? IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                          icon: Icon(Icons.close_rounded, size: 16, color: Colors.white.withOpacity(0.75)),
                          onPressed: () {
                            _searchController.clear();
                            setState(() {});
                          },
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                ),
              ),
            ),
          ),

          // 2. Abas de Categorias (incluindo Recentes)
          if (!isSearching)
            Container(
              height: 36,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.04),
                border: Border(
                  top: BorderSide(color: Colors.white.withOpacity(0.08), width: 0.6),
                  bottom: BorderSide(color: Colors.white.withOpacity(0.12), width: 0.8),
                ),
              ),
              child: Row(
                children: _categories.map((cat) {
                  final id = cat['id'] as int;
                  final isActive = _activeCategory == id;
                  final hasIcon = cat.containsKey('icon');
                  return Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _activeCategory = id),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: isActive ? const Color(0xFF3A75A4) : Colors.transparent,
                              width: 2.4,
                            ),
                          ),
                        ),
                        child: hasIcon
                            ? Icon(
                                cat['icon'] as IconData,
                                size: 18,
                                color: isActive ? Colors.white : Colors.white.withOpacity(0.48),
                              )
                            : Opacity(
                                opacity: isActive ? 1.0 : 0.55,
                                child: Text(
                                  cat['emoji'] as String,
                                  style: const TextStyle(fontSize: 17),
                                ),
                              ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),

          // 3. Faixa rápida de Recentes (quando está em outra categoria e já existem recentes)
          if (showQuickRecentsStrip)
            Container(
              padding: const EdgeInsets.fromLTRB(10, 5, 10, 4),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.08), width: 0.6)),
              ),
              child: Row(
                children: [
                  Text(
                    'RECENTES',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white.withOpacity(0.50),
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 30,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _recentEmojis.take(12).length,
                        separatorBuilder: (_, __) => const SizedBox(width: 4),
                        itemBuilder: (_, idx) {
                          final em = _recentEmojis[idx];
                          return GestureDetector(
                            onTap: () => _handleTapEmoji(em),
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              width: 30,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.07),
                                shape: BoxShape.circle,
                              ),
                              child: Text(em, style: const TextStyle(fontSize: 17)),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Cabeçalho da aba Recentes (com botão Limpar)
          if (!isSearching && _activeCategory == 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 10, 2),
              child: Row(
                children: [
                  Text(
                    _recentEmojis.isNotEmpty ? 'USADOS RECENTEMENTE' : 'MAIS USADOS',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white.withOpacity(0.55),
                      letterSpacing: 0.5,
                    ),
                  ),
                  const Spacer(),
                  if (_recentEmojis.isNotEmpty)
                    GestureDetector(
                      onTap: _clearRecents,
                      child: Text(
                        'Limpar',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withOpacity(0.65),
                        ),
                      ),
                    ),
                ],
              ),
            ),

          // 4. Grade de Emojis
          Expanded(
            child: currentList.isEmpty
                ? Center(
                    child: Text(
                      'Nenhum emoji encontrado para "$query"',
                      style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.55)),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 7,
                      mainAxisSpacing: 4,
                      crossAxisSpacing: 4,
                    ),
                    itemCount: currentList.length,
                    itemBuilder: (_, idx) {
                      final emoji = currentList[idx];
                      return GestureDetector(
                        onTap: () => _handleTapEmoji(emoji),
                        behavior: HitTestBehavior.opaque,
                        child: Center(
                          child: Text(emoji, style: const TextStyle(fontSize: 22)),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../componentes/carteira_visual.dart';

import 'package:flutter/services.dart';

import '../componentes/botao_sair.dart';
import '../componentes/seletor_perfil.dart';
import '../modelos/perfil.dart';
import '../servicos/autenticacao_service.dart';
import '../servicos/service_nfc.dart';
import 'tela_autorizacao_nfc.dart';
import 'tela_camera.dart';
import 'tela_validacao_facial.dart';
import 'tela_visitantes.dart';

/// Perfil de quem já tem cadastro: nome, foto, situação e ações.
/// O cartão do perfil vira (flip) e mostra o cartão de acesso por NFC.
class TelaMeuCadastro extends StatefulWidget {
  const TelaMeuCadastro({
    super.key,
    required this.usuario,
    required this.aoSair,
  });
  final UsuarioAutenticado usuario;
  final Future<void> Function() aoSair;

  @override
  State<TelaMeuCadastro> createState() => _TelaMeuCadastroState();
}

class _TelaMeuCadastroState extends State<TelaMeuCadastro>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const Color _azul = CoresCampus.noite;
  static const Color _verde = CoresCampus.aprovado;
  static const Color _textoPrincipal = CoresCampus.noite;
  static const Color _textoSecundario = CoresCampus.secundario;
  static const int _limiteFoto = 700 * 1024;

  late final DocumentReference<Map<String, dynamic>> _documento;
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _alteracoes;
  late final AnimationController _giro;
  late final CurvedAnimation _giroCurva;
  bool _ocupado = false;
  bool _virado = false;
  Completer<void>? _sessaoCartao;
  String _mensagemCartao = '';

  /// Escolha de perfil de contas criadas antes de existir o campo `perfil`.
  PerfilUsuario? _perfilEscolhido;
  final _nfcService = NfcService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _documento = FirebaseFirestore.instance
        .collection('usuarios')
        .doc(widget.usuario.uid);
    _alteracoes = _documento.snapshots();
    _giro = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    _giroCurva = CurvedAnimation(parent: _giro, curve: Curves.easeInOutCubic);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _encerrarSessao();
    _giroCurva.dispose();
    _giro.dispose();
    super.dispose();
  }

  void _aviso(String mensagem) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(mensagem)));
  }

  // ---------- Cartão de acesso (NFC) ----------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_virado && state != AppLifecycleState.resumed) _fecharCartao();
  }

  void _encerrarSessao() {
    final sessao = _sessaoCartao;
    if (sessao != null && !sessao.isCompleted) sessao.complete();
  }

  void _fecharCartao() {
    _encerrarSessao();
    _giro.reverse();
    setState(() => _virado = false);
  }

  Future<void> _aoTocarCartao({
    required bool autorizado,
    required bool pronto,
  }) async {
    if (_virado) {
      _fecharCartao();
      return;
    }
    if (_ocupado) return;
    if (!autorizado) {
      await _permitirNfc(pronto: pronto);
      return;
    }
    if (!pronto) {
      _aviso('O cartão fica disponível quando o cadastro estiver ativo.');
      return;
    }
    await _abrirCartao();
  }

  Future<void> _permitirNfc({required bool pronto}) async {
    final escolha = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const TelaAutorizacaoNfc()),
    );
    if (escolha != true || !mounted) return;
    final salvou = await _salvarNfc(true);
    if (salvou && pronto && mounted) await _abrirCartao();
  }

  Future<void> _desativarNfc() async {
    final salvou = await _salvarNfc(false);
    if (salvou && _virado && mounted) _fecharCartao();
  }

  Future<bool> _salvarNfc(bool autorizado) async {
    setState(() => _ocupado = true);
    try {
      await _documento.update({
        'nfcAutorizado': autorizado,
        'nfcDecididoEm': FieldValue.serverTimestamp(),
      });
      if (mounted) {
        _aviso(
          autorizado
              ? 'Acesso por NFC permitido.'
              : 'Acesso por NFC desativado.',
        );
      }
      return true;
    } catch (_) {
      if (mounted) _aviso('Não foi possível salvar. Tente novamente.');
      return false;
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _abrirCartao() async {
    if (_ocupado || _virado) return;
    _giro.forward();
    setState(() {
      _virado = true;
      _mensagemCartao = NfcService.isSupportedPlatform
          ? 'Preparando o NFC…'
          : 'Disponível em celulares Android com NFC.';
    });
    if (!NfcService.isSupportedPlatform) return;

    final sessao = Completer<void>();
    _sessaoCartao = sessao;
    setState(() => _ocupado = true);
    var cartaoAtivo = false;
    try {
      final cadastro = await _documento
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 10));
      if (!mounted || sessao.isCompleted) return;
      final dados = cadastro.data();
      if (dados?['nfcAutorizado'] != true ||
          dados?['cadastroConcluido'] != true ||
          dados?['facialStatus'] != 'pronto' ||
          cadastro.metadata.hasPendingWrites) {
        setState(
          () => _mensagemCartao = 'O NFC exige autorização e cadastro ativo.',
        );
        return;
      }

      final aleatorio = math.Random.secure();
      final passe = List.generate(
        16,
        (_) => aleatorio.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await FirebaseFirestore.instance
          .collection('passesNfc')
          .doc(widget.usuario.uid)
          .set({'passe': passe, 'emitidoEm': FieldValue.serverTimestamp()})
          .timeout(const Duration(seconds: 10));
      if (!mounted || sessao.isCompleted) return;
      await _nfcService.iniciarCartao(passe);
      cartaoAtivo = true;
      if (!mounted || sessao.isCompleted) return;
      setState(
        () => _mensagemCartao = 'Aproxime o celular da catraca (até 25 s).',
      );
      await sessao.future.timeout(
        const Duration(seconds: 25),
        onTimeout: () {
          if (mounted && !sessao.isCompleted) {
            setState(() {
              _mensagemCartao = 'Tempo encerrado. Abra o cartão novamente.';
            });
          }
        },
      );
    } on PlatformException catch (erro) {
      if (mounted && !sessao.isCompleted) {
        setState(() => _mensagemCartao = erro.message ?? 'NFC indisponível.');
      }
    } catch (_) {
      if (mounted && !sessao.isCompleted) {
        setState(
          () => _mensagemCartao =
              'Não foi possível preparar o cartão. Tente novamente.',
        );
      }
    } finally {
      try {
        if (cartaoAtivo) await _nfcService.encerrarCartao();
      } catch (erro) {
        debugPrint('Falha ao encerrar o cartão NFC: ${erro.runtimeType}');
      } finally {
        _sessaoCartao = null;
        if (mounted) setState(() => _ocupado = false);
      }
    }
  }

  // ---------- Perfil ----------

  /// Só para contas antigas, sem perfil. As regras do Firestore aceitam
  /// gravar o perfil uma única vez; depois ele só muda pela administração.
  Future<void> _salvarPerfil() async {
    final perfil = _perfilEscolhido;
    if (perfil == null) {
      _aviso('Escolha seu perfil antes de salvar.');
      return;
    }
    setState(() => _ocupado = true);
    try {
      await _documento.update({
        'perfil': perfil.valor,
        'atualizadoEm': FieldValue.serverTimestamp(),
      });
      if (mounted) _aviso('Perfil salvo: ${perfil.rotulo}.');
    } catch (_) {
      if (mounted) _aviso('Não foi possível salvar. Tente novamente.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  void _abrirVisitantes({required String nome, required bool pronto}) {
    if (!pronto) {
      _aviso(
        'O cadastro de visitantes fica disponível quando o seu cadastro '
        'estiver ativo.',
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            TelaVisitantes(usuario: widget.usuario, nomeFuncionario: nome),
      ),
    );
  }

  // ---------- Nome e foto ----------

  Future<void> _editarNome(String nomeAtual) async {
    final novo = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoNome(nomeAtual: nomeAtual),
    );
    if (novo == null || novo == nomeAtual || !mounted) return;
    setState(() => _ocupado = true);
    try {
      await _documento.update({
        'nome': novo,
        'atualizadoEm': FieldValue.serverTimestamp(),
      });
      if (mounted) _aviso('Nome atualizado.');
    } catch (_) {
      if (mounted) _aviso('Não foi possível salvar. Tente novamente.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _trocarFoto(Map<String, dynamic> dados) async {
    final foto = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute<Uint8List>(builder: (_) => const TelaCamera()),
    );
    if (foto == null || foto.isEmpty || !mounted) return;
    if (foto.lengthInBytes > _limiteFoto) {
      _aviso('A foto ficou muito grande. Tente novamente.');
      return;
    }
    setState(() => _ocupado = true);
    try {
      final versao = FirebaseFirestore.instance.collection('usuarios').doc().id;
      await _documento.set({
        'uid': widget.usuario.uid,
        'email': widget.usuario.email,
        'nome': dados['nome'],
        'consentimento': true,
        'cadastroConcluido': false,
        'fotoVersao': versao,
        'facialStatus': 'pendente',
        'facialMensagem': 'Aguardando validação da foto.',
        'facialEmbedding': FieldValue.delete(),
        'facialModelo': FieldValue.delete(),
        'facialFotoHash': FieldValue.delete(),
        'facialResultadoVersao': FieldValue.delete(),
        'facialProcessadoEm': FieldValue.delete(),
        'atualizadoEm': FieldValue.serverTimestamp(),
        'fotoRosto': Blob(foto),
        'fotoTamanhoBytes': foto.lengthInBytes,
        'fotoSalvaEm': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TelaValidacaoFacial(
            documento: _documento,
            versaoFoto: versao,
            aoSair: widget.aoSair,
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        _aviso(
          'Não foi possível salvar. Confira sua conexão e tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  ({String texto, Color cor, IconData icone}) _situacao(
    Map<String, dynamic> dados,
  ) {
    final pronto =
        dados['cadastroConcluido'] == true && dados['facialStatus'] == 'pronto';
    if (pronto) {
      return (texto: 'Cadastro ativo', cor: _verde, icone: Icons.check_circle);
    }
    if (dados['facialStatus'] == 'erro') {
      return (
        texto: 'Precisa de nova foto',
        cor: const Color(0xFFD97706),
        icone: Icons.info_outline,
      );
    }
    return (
      texto: 'Validando foto',
      cor: _azul,
      icone: Icons.hourglass_top_rounded,
    );
  }

  // ---------- Faces do cartão ----------

  Widget _foto(Uint8List? bytes, {required double tamanho}) {
    if (bytes == null) {
      return ColoredBox(
        color: CoresCampus.borda,
        child: Icon(Icons.person, size: tamanho / 2, color: _textoSecundario),
      );
    }
    return Image.memory(
      bytes,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      width: tamanho,
      height: tamanho,
    );
  }

  Widget _credencial({
    required String nome,
    required Uint8List? bytes,
    required ({String texto, Color cor, IconData icone}) situacao,
    required bool autorizado,
    required PerfilUsuario? perfil,
    bool verso = false,
  }) {
    final texto = verso ? Colors.white : CoresCampus.noite;
    final detalhe = verso ? Colors.white70 : CoresCampus.secundario;
    return PainelCredencial(
      cor: verso ? CoresCampus.noite : Colors.white,
      faixa: !verso,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'PUC MINAS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: texto,
            ),
          ),
          const SizedBox(height: 26),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 70,
                  height: 88,
                  child: _foto(bytes, tamanho: 88),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nome,
                      style: TextStyle(
                        fontSize: 22,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: texto,
                      ),
                    ),
                    if (perfil != null)
                      Text(
                        perfil.rotulo,
                        style: TextStyle(fontSize: 14, color: detalhe),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      widget.usuario.email,
                      style: TextStyle(fontSize: 13, color: detalhe),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Divider(height: 1, color: verso ? Colors.white24 : CoresCampus.borda),
          const SizedBox(height: 14),
          Text(
            verso
                ? _mensagemCartao
                : autorizado
                ? 'Toque para usar na catraca'
                : 'Toque para permitir o NFC',
            semanticsLabel: verso ? _mensagemCartao : null,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: texto,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            situacao.texto,
            style: TextStyle(
              fontSize: 12,
              color: verso ? detalhe : situacao.cor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _acao(String titulo, String descricao, VoidCallback acao) {
    return ListTile(
      enabled: !_ocupado,
      onTap: _ocupado ? null : acao,
      title: Text(
        titulo,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        descricao,
        style: const TextStyle(fontSize: 12, color: CoresCampus.secundario),
      ),
      trailing: const Icon(Icons.chevron_right, size: 20),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _alteracoes,
      builder: (context, snapshot) {
        final dados = snapshot.data?.data();
        if (dados == null) {
          return Scaffold(
            appBar: AppBar(actions: [BotaoSair(aoSair: widget.aoSair)]),
            body: Center(
              child: snapshot.hasError
                  ? const Text('Não foi possível carregar seu cadastro.')
                  : const CircularProgressIndicator(),
            ),
          );
        }
        final nome = dados['nome'] as String? ?? '';
        final foto = dados['fotoRosto'];
        final bytes = foto is Blob ? foto.bytes : null;
        final situacao = _situacao(dados);
        final pronto =
            dados['cadastroConcluido'] == true &&
            dados['facialStatus'] == 'pronto';
        final autorizado = dados['nfcAutorizado'] == true;
        final perfil = PerfilUsuario.deValor(dados['perfil']);
        final erro = dados['facialStatus'] == 'erro'
            ? dados['facialMensagem'] as String?
            : null;

        return Scaffold(
          backgroundColor: CoresCampus.fundo,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 342),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Flexible(child: MarcaCampus()),
                          BotaoSair(
                            aoSair: widget.aoSair,
                            habilitado: !_ocupado,
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Minha carteira',
                        style: TextStyle(
                          fontSize: 37,
                          height: 1.12,
                          letterSpacing: -1.11,
                          fontWeight: FontWeight.w700,
                          color: _textoPrincipal,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Semantics(
                        button: true,
                        liveRegion: _virado,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _aoTocarCartao(
                            autorizado: autorizado,
                            pronto: pronto,
                          ),
                          child: _CartaoGiratorio(
                            animacao: _giroCurva,
                            frente: _credencial(
                              nome: nome,
                              bytes: bytes,
                              situacao: situacao,
                              autorizado: autorizado,
                              perfil: perfil,
                            ),
                            verso: _credencial(
                              verso: true,
                              autorizado: autorizado,
                              perfil: perfil,
                              nome: nome,
                              bytes: bytes,
                              situacao: situacao,
                            ),
                          ),
                        ),
                      ),
                      if (_virado)
                        Padding(
                          padding: const EdgeInsets.only(top: 20),
                          child: FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(double.infinity, 54),
                            ),
                            onPressed: _fecharCartao,
                            child: const Text('Voltar à carteira'),
                          ),
                        ),
                      if (erro != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          erro,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: _textoSecundario,
                          ),
                        ),
                      ],
                      if (perfil == null) ...[
                        const SizedBox(height: 20),
                        Text(
                          'Qual é o seu perfil?',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _textoPrincipal,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Seu cadastro ainda não tem perfil. Depois de salvo, '
                          'só a administração pode alterá-lo.',
                          style: TextStyle(
                            fontSize: 11,
                            color: _textoSecundario,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SeletorPerfil(
                          selecionado: _perfilEscolhido,
                          habilitado: !_ocupado,
                          aoEscolher: (valor) =>
                              setState(() => _perfilEscolhido = valor),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: FilledButton(
                            onPressed: _ocupado ? null : _salvarPerfil,
                            child: const Text('Salvar perfil'),
                          ),
                        ),
                      ],
                      if (!_virado) ...[
                        const SizedBox(height: 32),
                        const Text(
                          'Minha conta',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Material(
                          color: Colors.white,
                          child: Column(
                            children: [
                              _acao(
                                'Editar dados',
                                'Nome e informações pessoais',
                                () => _editarNome(nome),
                              ),
                              const Divider(
                                height: 1,
                                indent: 14,
                                endIndent: 14,
                                color: CoresCampus.borda,
                              ),
                              _acao(
                                'Trocar foto',
                                'Reconhecimento facial',
                                () => _trocarFoto(dados),
                              ),
                              const Divider(
                                height: 1,
                                indent: 14,
                                endIndent: 14,
                                color: CoresCampus.borda,
                              ),
                              _acao(
                                autorizado
                                    ? 'Desativar acesso por NFC'
                                    : 'Configurar NFC',
                                'Autorização de uso do celular',
                                autorizado
                                    ? _desativarNfc
                                    : () => _permitirNfc(pronto: pronto),
                              ),
                              if (perfil?.podeCadastrarVisitante ?? false) ...[
                                const Divider(
                                  height: 1,
                                  indent: 14,
                                  endIndent: 14,
                                  color: CoresCampus.borda,
                                ),
                                _acao(
                                  'Visitantes',
                                  'Gerenciar acessos de visitantes',
                                  () => _abrirVisitantes(
                                    nome: nome,
                                    pronto: pronto,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Vira o cartão em torno do eixo vertical (efeito de flip 3D).
class _CartaoGiratorio extends StatelessWidget {
  const _CartaoGiratorio({
    required this.animacao,
    required this.frente,
    required this.verso,
  });
  final Animation<double> animacao;
  final Widget frente;
  final Widget verso;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animacao,
      builder: (context, _) {
        final angulo = animacao.value * math.pi;
        final mostrandoVerso = angulo > math.pi / 2;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0012)
            ..rotateY(angulo),
          child: mostrandoVerso
              // O verso começa espelhado; desvira para ficar legível.
              ? Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()..rotateY(math.pi),
                  child: verso,
                )
              : frente,
        );
      },
    );
  }
}

class _DialogoNome extends StatefulWidget {
  const _DialogoNome({required this.nomeAtual});
  final String nomeAtual;

  @override
  State<_DialogoNome> createState() => _DialogoNomeState();
}

class _DialogoNomeState extends State<_DialogoNome> {
  late final TextEditingController _controlador;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _controlador = TextEditingController(text: widget.nomeAtual);
  }

  @override
  void dispose() {
    _controlador.dispose();
    super.dispose();
  }

  void _salvar() {
    final nome = _controlador.text.trim();
    if (nome.isEmpty || nome.length > 200) {
      setState(() => _erro = 'Digite seu nome, com até 200 caracteres.');
      return;
    }
    Navigator.of(context).pop(nome);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: CoresCampus.fundo,
      scrollable: true,
      title: const Text('Editar dados', style: tituloCampus),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Atualize o nome exibido na carteira.',
            style: TextStyle(color: CoresCampus.secundario),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _controlador,
            autofocus: true,
            keyboardType: TextInputType.name,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _salvar(),
            decoration: InputDecoration(
              labelText: 'Nome completo',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              errorText: _erro,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(onPressed: _salvar, child: const Text('Salvar')),
      ],
    );
  }
}

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../componentes/carteira_visual.dart';

import 'package:flutter/services.dart';

import '../modelos/visitante.dart';
import '../servicos/autenticacao_service.dart';
import '../servicos/service_nfc.dart';
import 'tela_camera.dart';

/// Funcionário cadastra um visitante, que entra por cartão ou pelo rosto.
class TelaCadastroVisitante extends StatefulWidget {
  const TelaCadastroVisitante({
    super.key,
    required this.usuario,
    required this.nomeFuncionario,
  });

  final UsuarioAutenticado usuario;
  final String nomeFuncionario;

  @override
  State<TelaCadastroVisitante> createState() => _TelaCadastroVisitanteState();
}

class _TelaCadastroVisitanteState extends State<TelaCadastroVisitante> {
  static const Color _azul = CoresCampus.noite;
  static const Color _textoPrincipal = CoresCampus.noite;
  static const Color _textoSecundario = CoresCampus.secundario;
  static const Color _borda = CoresCampus.borda;
  static const int _limiteFoto = 700 * 1024;

  final _controladorNome = TextEditingController();
  final _controladorCartao = TextEditingController();
  final _nfcService = NfcService();

  MetodoVisitante _metodo = MetodoVisitante.cartao;
  ValidadeVisitante _validade = ValidadeVisitante.hoje;
  bool _consentimento = false;
  Uint8List? _foto;

  bool _salvando = false;
  bool _lendoCartao = false;
  bool _abrindoCamera = false;
  String? _erroCartao;

  bool get _ocupado => _salvando || _lendoCartao || _abrindoCamera;

  @override
  void dispose() {
    _controladorNome.dispose();
    _controladorCartao.dispose();
    super.dispose();
  }

  void _aviso(String mensagem) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(mensagem)));
  }

  Future<void> _lerCartao() async {
    if (_ocupado) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _lendoCartao = true;
      _erroCartao = null;
    });
    try {
      final cartao = await _nfcService.readCard();
      if (!mounted) return;
      _controladorCartao.text = normalizarUidCartao('${cartao['id']}');
    } on NfcReadException catch (erro) {
      if (mounted) setState(() => _erroCartao = erro.message);
    } catch (_) {
      if (mounted) {
        setState(() => _erroCartao = 'Falha na leitura NFC. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _lendoCartao = false);
    }
  }

  Future<void> _capturarRosto() async {
    if (_ocupado) return;
    if (!_consentimento) {
      _aviso('Confirme a autorização do visitante antes de abrir a câmera.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _abrindoCamera = true);
    try {
      final foto = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute<Uint8List>(builder: (_) => const TelaCamera()),
      );
      if (!mounted || foto == null) return;
      setState(() => _foto = foto);
    } finally {
      if (mounted) setState(() => _abrindoCamera = false);
    }
  }

  Future<void> _salvar() async {
    if (_ocupado) return;
    FocusScope.of(context).unfocus();

    final metodo = _metodo;
    final nome = _controladorNome.text.trim();

    if (nome.isEmpty || nome.length > 200) {
      _aviso('Digite o nome do visitante, com até 200 caracteres.');
      return;
    }
    final dados = <String, dynamic>{
      'nome': nome,
      'cadastradoPor': widget.usuario.uid,
      'cadastradoPorNome': widget.nomeFuncionario,
      'metodo': metodo.valor,
      'ativo': true,
      'validoAte': Timestamp.fromDate(_validade.fim(DateTime.now())),
      'criadoEm': FieldValue.serverTimestamp(),
      'atualizadoEm': FieldValue.serverTimestamp(),
    };

    final visitantes = FirebaseFirestore.instance.collection('visitantes');
    switch (metodo) {
      case MetodoVisitante.cartao:
        final uid = normalizarUidCartao(_controladorCartao.text);
        if (!uidCartaoValido(uid)) {
          _aviso(
            'Informe o código do cartão (de 4 a 20 letras A–F e números) '
            'ou aproxime o cartão para ler.',
          );
          return;
        }
        dados['cartaoUid'] = uid;
      case MetodoVisitante.facial:
        final foto = _foto;
        if (!_consentimento) {
          _aviso('Confirme que o visitante autorizou o uso da imagem facial.');
          return;
        }
        if (foto == null || foto.isEmpty) {
          _aviso('Capture a foto do visitante antes de salvar.');
          return;
        }
        if (foto.lengthInBytes > _limiteFoto) {
          _aviso('A foto ficou muito grande. Tire outra foto.');
          return;
        }
        dados.addAll({
          'consentimento': true,
          'cadastroConcluido': false,
          'fotoVersao': visitantes.doc().id,
          'facialStatus': 'pendente',
          'facialMensagem': 'Aguardando validação da foto.',
          'fotoRosto': Blob(foto),
          'fotoTamanhoBytes': foto.lengthInBytes,
          'fotoSalvaEm': FieldValue.serverTimestamp(),
        });
    }

    setState(() => _salvando = true);
    try {
      await visitantes.add(dados);
      if (!mounted) return;
      _aviso(
        metodo == MetodoVisitante.cartao
            ? 'Visitante cadastrado. O cartão já está liberado.'
            : 'Visitante cadastrado. O acesso por rosto libera quando a '
                  'foto for validada.',
      );
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        _aviso(
          'Não foi possível salvar. Confira sua conexão e tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Widget _rotulo(String texto) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Text(
      texto,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: _textoPrincipal,
      ),
    ),
  );

  InputDecoration _decoracao(String dica) => InputDecoration(
    hintText: dica,
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.all(15),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: _borda),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: _azul, width: 1.5),
    ),
  );

  Widget _blocoCartao() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _rotulo('Código do cartão'),
        TextField(
          controller: _controladorCartao,
          enabled: !_salvando,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9A-Fa-f :\-]')),
          ],
          cursorColor: _azul,
          style: TextStyle(fontSize: 14, color: _textoPrincipal),
          decoration: _decoracao('Ex.: B79F1415'),
        ),
        if (NfcService.isSupportedPlatform) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton.icon(
              onPressed: _ocupado ? null : _lerCartao,
              icon: _lendoCartao
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.contactless_outlined),
              label: Text(
                _lendoCartao ? 'Lendo...' : 'Ler cartão pelo celular',
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: _azul,
                side: const BorderSide(color: _azul, width: 1.5),
                shape: const StadiumBorder(),
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        if (_lendoCartao)
          Semantics(
            liveRegion: true,
            child: Text(
              'Aproxime o cartão da parte de trás do celular.',
              style: TextStyle(fontSize: 12, color: _textoSecundario),
            ),
          )
        else if (_erroCartao case final erro?)
          Semantics(
            liveRegion: true,
            child: Text(
              erro,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          )
        else
          Text(
            'O cartão libera na hora e vale só pelo período escolhido abaixo.',
            style: TextStyle(fontSize: 11, color: _textoSecundario),
          ),
      ],
    );
  }

  Widget _blocoFacial() {
    final foto = _foto;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CheckboxListTile(
          tileColor: CoresCampus.menta,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          value: _consentimento,
          onChanged: _salvando
              ? null
              : (valor) => setState(() {
                  _consentimento = valor ?? false;
                  if (!_consentimento) _foto = null;
                }),
          activeColor: _azul,
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: const EdgeInsets.all(12),
          title: Text(
            'O visitante autorizou o uso do nome e da imagem facial para '
            'controle de acesso.',
            style: TextStyle(fontSize: 12, color: _textoSecundario),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: CoresCampus.borda),
          ),
          child: Column(
            children: [
              if (foto != null)
                SizedBox(
                  width: double.infinity,
                  height: 200,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(foto, fit: BoxFit.contain),
                  ),
                ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: _ocupado ? null : _capturarRosto,
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: Text(
                    foto == null ? 'Capturar rosto' : 'Tirar outra foto',
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _azul,
                    side: const BorderSide(color: _azul, width: 1.5),
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'A foto passa por uma validação antes de liberar o acesso.',
          style: TextStyle(fontSize: 11, color: _textoSecundario),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final metodo = _metodo;
    return Scaffold(
      backgroundColor: CoresCampus.fundo,
      appBar: AppBar(
        title: const MarcaCampus(),
        backgroundColor: CoresCampus.fundo,
        foregroundColor: CoresCampus.noite,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 342),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Novo visitante', style: tituloCampus),
                  const SizedBox(height: 12),
                  Text(
                    metodo == MetodoVisitante.cartao
                        ? 'Entrada por cartão de acesso'
                        : 'Entrada por reconhecimento facial',
                  ),
                  const SizedBox(height: 24),
                  _rotulo('Nome completo do visitante'),
                  TextField(
                    controller: _controladorNome,
                    enabled: !_salvando,
                    keyboardType: TextInputType.name,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.done,
                    cursorColor: _azul,
                    style: TextStyle(fontSize: 14, color: _textoPrincipal),
                    decoration: _decoracao('Digite o nome completo'),
                  ),
                  const SizedBox(height: 18),
                  if (metodo == MetodoVisitante.cartao) _blocoCartao(),
                  if (metodo == MetodoVisitante.facial) _blocoFacial(),
                  const SizedBox(height: 18),
                  _rotulo('Acesso válido por'),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final opcao in ValidadeVisitante.values)
                        ChoiceChip(
                          label: Text(opcao.rotulo),
                          selected: opcao == _validade,
                          onSelected: _salvando
                              ? null
                              : (_) => setState(() => _validade = opcao),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _validade == ValidadeVisitante.hoje
                        ? 'O acesso termina hoje às 23:59.'
                        : 'O acesso termina em '
                              '${formatarDataHora(_validade.fim(DateTime.now()))}.',
                    style: TextStyle(fontSize: 11, color: _textoSecundario),
                  ),
                  TextButton(
                    onPressed: _ocupado
                        ? null
                        : () => setState(
                            () => _metodo = metodo == MetodoVisitante.cartao
                                ? MetodoVisitante.facial
                                : MetodoVisitante.cartao,
                          ),
                    child: Text(
                      metodo == MetodoVisitante.cartao
                          ? 'Usar reconhecimento facial'
                          : 'Usar cartão de acesso',
                    ),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton(
                      onPressed: _ocupado ? null : _salvar,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _azul,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const StadiumBorder(),
                      ),
                      child: _salvando
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              'Cadastrar visitante',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(54),
                    ),
                    onPressed: _ocupado
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Voltar à lista'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

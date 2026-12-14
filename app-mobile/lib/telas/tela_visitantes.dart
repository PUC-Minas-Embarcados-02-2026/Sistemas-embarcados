import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../componentes/carteira_visual.dart';


import '../modelos/visitante.dart';
import '../servicos/autenticacao_service.dart';
import 'tela_cadastro_visitante.dart';

/// Visitantes cadastrados pelo funcionário logado, com a situação de cada um.
class TelaVisitantes extends StatefulWidget {
  const TelaVisitantes({
    super.key,
    required this.usuario,
    required this.nomeFuncionario,
  });

  final UsuarioAutenticado usuario;
  final String nomeFuncionario;

  @override
  State<TelaVisitantes> createState() => _TelaVisitantesState();
}

class _TelaVisitantesState extends State<TelaVisitantes> {
  static const Color _azul = CoresCampus.noite;
  static const Color _textoSecundario = CoresCampus.secundario;

  late final Stream<QuerySnapshot<Map<String, dynamic>>> _alteracoes;
  String? _revogando;

  @override
  void initState() {
    super.initState();
    // Só os visitantes deste funcionário. A ordenação é feita no aparelho
    // para não exigir um índice composto no Firestore.
    _alteracoes = FirebaseFirestore.instance
        .collection('visitantes')
        .where('cadastradoPor', isEqualTo: widget.usuario.uid)
        .snapshots();
  }

  void _aviso(String mensagem) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(mensagem)));
  }

  Future<void> _cadastrar() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => TelaCadastroVisitante(
          usuario: widget.usuario,
          nomeFuncionario: widget.nomeFuncionario,
        ),
      ),
    );
  }

  Future<void> _revogar(QueryDocumentSnapshot<Map<String, dynamic>> doc) async {
    final nome = doc.data()['nome'] as String? ?? 'O visitante';
    final confirmou = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Revogar acesso?'),
        content: Text(
          '$nome não poderá mais entrar. '
          'Para liberar de novo, será preciso cadastrar o visitante outra vez.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Revogar'),
          ),
        ],
      ),
    );
    if (confirmou != true || !mounted) return;
    setState(() => _revogando = doc.id);
    try {
      await doc.reference.update({
        'ativo': false,
        'atualizadoEm': FieldValue.serverTimestamp(),
      });
      if (mounted) _aviso('Acesso revogado.');
    } catch (_) {
      if (mounted) _aviso('Não foi possível revogar. Tente novamente.');
    } finally {
      if (mounted) setState(() => _revogando = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CoresCampus.fundo,
      appBar: AppBar(
        title: const MarcaCampus(),
        backgroundColor: CoresCampus.fundo,
        foregroundColor: CoresCampus.noite,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 28, 24, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text("Visitantes", style: tituloCampus),
                      ),
                      SizedBox(height: 10),
                      Text(
                        "Consulte e cadastre visitantes vinculados ao seu perfil.",
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: _alteracoes,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const Center(
                          child: Text(
                            'Não foi possível carregar os visitantes.',
                          ),
                        );
                      }
                      final consulta = snapshot.data;
                      if (consulta == null) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final agora = DateTime.now();
                      DateTime criado(
                        QueryDocumentSnapshot<Map<String, dynamic>> doc,
                      ) {
                        final valor = doc.data()['criadoEm'];
                        // Gravação ainda pendente: aparece no topo.
                        return valor is Timestamp ? valor.toDate() : agora;
                      }

                      final docs = [...consulta.docs]
                        ..sort((a, b) => criado(b).compareTo(criado(a)));
                      if (docs.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(32),
                          child: Center(
                            child: Text(
                              'Nenhum visitante cadastrado.\n'
                              'Cadastre um visitante para liberar o acesso '
                              'por cartão ou por reconhecimento facial.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: _textoSecundario,
                              ),
                            ),
                          ),
                        );
                      }
                      return ListView.separated(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                        itemCount: docs.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, indice) {
                          final doc = docs[indice];
                          return _ItemVisitante(
                            dados: doc.data(),
                            agora: agora,
                            ocupado: _revogando == doc.id,
                            aoRevogar: () => _revogar(doc),
                          );
                        },
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton.icon(
                      onPressed: _cadastrar,
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                      label: Text(
                        'Novo visitante',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _azul,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 54),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Voltar à carteira'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ItemVisitante extends StatelessWidget {
  const _ItemVisitante({
    required this.dados,
    required this.agora,
    required this.ocupado,
    required this.aoRevogar,
  });

  final Map<String, dynamic> dados;
  final DateTime agora;
  final bool ocupado;
  final VoidCallback aoRevogar;

  static const Color _textoPrincipal = CoresCampus.noite;
  static const Color _textoSecundario = CoresCampus.secundario;

  @override
  Widget build(BuildContext context) {
    final nome = dados['nome'] as String? ?? '';
    final metodo = MetodoVisitante.deValor(dados['metodo']);
    final validoAte = dados['validoAte'] is Timestamp
        ? (dados['validoAte'] as Timestamp).toDate()
        : null;
    final situacao = situacaoVisitante(dados, agora, validoAte);
    final foto = dados['fotoRosto'];
    final bytes = foto is Blob ? foto.bytes : null;
    final uid = dados['cartaoUid'] as String?;

    final detalhe = switch (metodo) {
      MetodoVisitante.cartao when uid != null =>
        'Cartão final ${uid.length > 4 ? uid.substring(uid.length - 4) : uid}',
      MetodoVisitante.cartao => 'Cartão de acesso',
      MetodoVisitante.facial => 'Reconhecimento facial',
      null => '',
    };
    final recusada = dados['facialStatus'] == 'erro' && situacao.ativo;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CoresCampus.borda),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: CoresCampus.borda,
                backgroundImage: bytes == null ? null : MemoryImage(bytes),
                child: bytes == null
                    ? Icon(
                        metodo?.icone ?? Icons.person,
                        color: _textoSecundario,
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nome,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: _textoPrincipal,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detalhe,
                      style: TextStyle(
                        fontSize: 12,
                        color: _textoSecundario,
                      ),
                    ),
                  ],
                ),
              ),
              if (ocupado)
                const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (situacao.ativo)
                IconButton(
                  tooltip: 'Revogar acesso',
                  onPressed: aoRevogar,
                  icon: const Icon(Icons.block, color: _textoSecundario),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(situacao.icone, size: 16, color: situacao.cor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  situacao.texto,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: situacao.cor,
                  ),
                ),
              ),
            ],
          ),
          if (recusada) ...[
            const SizedBox(height: 6),
            Text(
              '${dados['facialMensagem'] ?? 'A foto não pôde ser usada.'} '
              'Revogue este cadastro e cadastre o visitante de novo.',
              style: TextStyle(fontSize: 11, color: _textoSecundario),
            ),
          ],
        ],
      ),
    );
  }
}

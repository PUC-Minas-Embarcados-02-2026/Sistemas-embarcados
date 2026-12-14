import 'package:flutter/material.dart';

import 'carteira_visual.dart';


import '../modelos/perfil.dart';

/// Três cartões para escolher o perfil: aluno, professor ou funcionário.
class SeletorPerfil extends StatelessWidget {
  const SeletorPerfil({
    super.key,
    required this.selecionado,
    required this.aoEscolher,
    this.habilitado = true,
  });

  final PerfilUsuario? selecionado;
  final ValueChanged<PerfilUsuario> aoEscolher;
  final bool habilitado;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final perfil in PerfilUsuario.values) ...[
          if (perfil != PerfilUsuario.values.first) const SizedBox(width: 8),
          Expanded(
            child: _Opcao(
              perfil: perfil,
              ativo: perfil == selecionado,
              habilitado: habilitado,
              aoTocar: () => aoEscolher(perfil),
            ),
          ),
        ],
      ],
    );
  }
}

class _Opcao extends StatelessWidget {
  const _Opcao({
    required this.perfil,
    required this.ativo,
    required this.habilitado,
    required this.aoTocar,
  });

  final PerfilUsuario perfil;
  final bool ativo;
  final bool habilitado;
  final VoidCallback aoTocar;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: ativo,
      label: perfil.rotulo,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: habilitado ? aoTocar : null,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
          decoration: BoxDecoration(
            color: ativo ? CoresCampus.noite : CoresCampus.menta,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: Text(
              perfil.rotulo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: ativo ? FontWeight.w700 : FontWeight.w500,
                color: ativo ? Colors.white : CoresCampus.noite,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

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

  static const Color _azul = Color(0xFF0B4F8A);
  static const Color _textoPrincipal = Color(0xFF1F2937);
  static const Color _textoSecundario = Color(0xFF6B7280);
  static const Color _borda = Color(0xFFD6DEE8);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final perfil in PerfilUsuario.values) ...[
          if (perfil != PerfilUsuario.values.first) const SizedBox(width: 8),
          Expanded(child: _Opcao(
            perfil: perfil,
            ativo: perfil == selecionado,
            habilitado: habilitado,
            aoTocar: () => aoEscolher(perfil),
          )),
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
    final cor = ativo ? SeletorPerfil._azul : SeletorPerfil._textoSecundario;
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
            color: ativo
                ? SeletorPerfil._azul.withValues(alpha: 0.08)
                : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: ativo ? SeletorPerfil._azul : SeletorPerfil._borda,
              width: ativo ? 1.5 : 1,
            ),
          ),
          child: Column(
            children: [
              Icon(perfil.icone, color: cor, size: 24),
              const SizedBox(height: 6),
              Text(
                perfil.rotulo,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: ativo ? FontWeight.w700 : FontWeight.w500,
                  color: ativo ? SeletorPerfil._azul : SeletorPerfil._textoPrincipal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

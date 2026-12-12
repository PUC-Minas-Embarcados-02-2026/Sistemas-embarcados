import 'package:flutter/material.dart';

/// Perfil da pessoa que se cadastra no PUC Access.
enum PerfilUsuario {
  aluno('aluno', 'Aluno', Icons.school_outlined),
  professor('professor', 'Professor', Icons.menu_book_outlined),
  funcionario('funcionario', 'Funcionário', Icons.badge_outlined);

  const PerfilUsuario(this.valor, this.rotulo, this.icone);

  /// Texto gravado no Firestore (campo `perfil` de `usuarios`).
  final String valor;
  final String rotulo;
  final IconData icone;

  /// Só funcionários podem cadastrar visitantes.
  bool get podeCadastrarVisitante => this == PerfilUsuario.funcionario;

  static PerfilUsuario? deValor(Object? valor) {
    for (final perfil in PerfilUsuario.values) {
      if (perfil.valor == valor) return perfil;
    }
    return null;
  }
}

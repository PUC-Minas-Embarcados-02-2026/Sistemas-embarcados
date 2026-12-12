import 'package:flutter/material.dart';

/// Como o visitante entra: cartão de acesso (RFID/NFC) ou reconhecimento facial.
enum MetodoVisitante {
  cartao('cartao', 'Cartão de acesso', Icons.nfc),
  facial('facial', 'Reconhecimento facial', Icons.face_retouching_natural);

  const MetodoVisitante(this.valor, this.rotulo, this.icone);

  /// Texto gravado no Firestore (campo `metodo` de `visitantes`).
  final String valor;
  final String rotulo;
  final IconData icone;

  static MetodoVisitante? deValor(Object? valor) {
    for (final metodo in MetodoVisitante.values) {
      if (metodo.valor == valor) return metodo;
    }
    return null;
  }
}

/// Por quanto tempo o acesso do visitante vale. As regras do Firestore aceitam
/// no máximo 90 dias.
enum ValidadeVisitante {
  hoje('Hoje'),
  seteDias('7 dias'),
  trintaDias('30 dias');

  const ValidadeVisitante(this.rotulo);

  final String rotulo;

  DateTime fim(DateTime agora) => switch (this) {
    ValidadeVisitante.hoje => DateTime(
      agora.year,
      agora.month,
      agora.day,
      23,
      59,
      59,
    ),
    ValidadeVisitante.seteDias => agora.add(const Duration(days: 7)),
    ValidadeVisitante.trintaDias => agora.add(const Duration(days: 30)),
  };
}

/// Normaliza o UID de um cartão: sem espaços, ":" ou "-", em maiúsculas.
/// É o mesmo formato que o serviço Python usa para procurar o cartão.
String normalizarUidCartao(String texto) =>
    texto.replaceAll(RegExp(r'[\s:\-]'), '').toUpperCase();

/// UID válido: de 4 a 20 caracteres hexadecimais (4, 7 ou 10 bytes).
bool uidCartaoValido(String uid) => RegExp(r'^[0-9A-F]{4,20}$').hasMatch(uid);

/// "12/12 18:30".
String formatarDataHora(DateTime data) {
  String dois(int n) => n.toString().padLeft(2, '0');
  return '${dois(data.day)}/${dois(data.month)} '
      '${dois(data.hour)}:${dois(data.minute)}';
}

/// Situação de um visitante para a lista. Função pura, fácil de testar.
({String texto, Color cor, IconData icone, bool ativo}) situacaoVisitante(
  Map<String, dynamic> dados,
  DateTime agora,
  DateTime? validoAte,
) {
  const verde = Color(0xFF1F9D62);
  const azul = Color(0xFF0B4F8A);
  const laranja = Color(0xFFD97706);
  const cinza = Color(0xFF6B7280);

  if (dados['ativo'] != true) {
    return (
      texto: 'Acesso revogado',
      cor: cinza,
      icone: Icons.block,
      ativo: false,
    );
  }
  if (validoAte != null && !validoAte.isAfter(agora)) {
    return (
      texto: 'Expirado',
      cor: cinza,
      icone: Icons.history_toggle_off,
      ativo: false,
    );
  }
  if (MetodoVisitante.deValor(dados['metodo']) == MetodoVisitante.facial) {
    if (dados['facialStatus'] == 'erro') {
      return (
        texto: 'Foto recusada',
        cor: laranja,
        icone: Icons.info_outline,
        ativo: true,
      );
    }
    if (dados['cadastroConcluido'] != true) {
      return (
        texto: 'Validando foto',
        cor: azul,
        icone: Icons.hourglass_top_rounded,
        ativo: true,
      );
    }
  }
  final fim = validoAte == null ? '' : ' até ${formatarDataHora(validoAte)}';
  return (
    texto: 'Ativo$fim',
    cor: verde,
    icone: Icons.check_circle,
    ativo: true,
  );
}

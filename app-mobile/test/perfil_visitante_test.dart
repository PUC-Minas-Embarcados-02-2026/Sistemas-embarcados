import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:puc_access/componentes/seletor_perfil.dart';
import 'package:puc_access/modelos/perfil.dart';
import 'package:puc_access/modelos/visitante.dart';

import 'package:puc_access/telas/tela_cadastro_visitante.dart';
import 'package:puc_access/servicos/autenticacao_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('alternar a entrada do visitante preserva o nome e o código', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: TelaCadastroVisitante(
          usuario: UsuarioAutenticado(uid: 'teste', email: 'teste@example.com'),
          nomeFuncionario: 'Teste',
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'Visitante de teste');
    await tester.enterText(find.byType(TextField).last, 'B79F1415');
    final facial = find.text('Usar reconhecimento facial');
    await tester.ensureVisible(facial);
    await tester.tap(facial);
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(find.text('Capturar rosto'), findsOneWidget);
    final cartao = find.text('Usar cartão de acesso');
    await tester.ensureVisible(cartao);
    await tester.tap(cartao);
    await tester.pumpAndSettle();
    expect(find.text('Visitante de teste'), findsOneWidget);
    expect(find.text('B79F1415'), findsOneWidget);
  });

  group('PerfilUsuario', () {
    test('reconhece os três perfis e ignora valores desconhecidos', () {
      expect(PerfilUsuario.deValor('aluno'), PerfilUsuario.aluno);
      expect(PerfilUsuario.deValor('professor'), PerfilUsuario.professor);
      expect(PerfilUsuario.deValor('funcionario'), PerfilUsuario.funcionario);
      expect(PerfilUsuario.deValor('diretor'), isNull);
      expect(PerfilUsuario.deValor(null), isNull);
    });

    test('só funcionário pode cadastrar visitante', () {
      expect(PerfilUsuario.funcionario.podeCadastrarVisitante, isTrue);
      expect(PerfilUsuario.aluno.podeCadastrarVisitante, isFalse);
      expect(PerfilUsuario.professor.podeCadastrarVisitante, isFalse);
    });
  });

  group('Cartão do visitante', () {
    test('normaliza o UID como o serviço Python', () {
      expect(normalizarUidCartao(' b7:9f-14 15 '), 'B79F1415');
    });

    test('valida de 4 a 20 caracteres hexadecimais', () {
      expect(uidCartaoValido('B79F1415'), isTrue);
      expect(uidCartaoValido('04A1B2C3D4E5F6'), isTrue);
      expect(uidCartaoValido('AB'), isFalse);
      expect(uidCartaoValido('XYZ12345'), isFalse);
      expect(uidCartaoValido('A' * 21), isFalse);
      expect(uidCartaoValido(''), isFalse);
    });
  });

  group('ValidadeVisitante', () {
    final agora = DateTime(2026, 12, 12, 10, 30);

    test('hoje termina às 23:59:59 do mesmo dia', () {
      expect(
        ValidadeVisitante.hoje.fim(agora),
        DateTime(2026, 12, 12, 23, 59, 59),
      );
    });

    test('7 e 30 dias somam os dias a partir de agora', () {
      expect(
        ValidadeVisitante.seteDias.fim(agora),
        DateTime(2026, 12, 19, 10, 30),
      );
      expect(
        ValidadeVisitante.trintaDias.fim(agora),
        DateTime(2027, 1, 11, 10, 30),
      );
    });

    test('nenhuma opção passa do limite de 90 dias das regras', () {
      for (final opcao in ValidadeVisitante.values) {
        expect(
          opcao.fim(agora).difference(agora).inDays,
          lessThanOrEqualTo(90),
        );
      }
    });
  });

  group('situacaoVisitante', () {
    final agora = DateTime(2026, 12, 12, 10, 0);
    final ate = DateTime(2026, 12, 12, 23, 59);

    Map<String, dynamic> cartao() => {'metodo': 'cartao', 'ativo': true};
    Map<String, dynamic> facial() => {
      'metodo': 'facial',
      'ativo': true,
      'cadastroConcluido': true,
      'facialStatus': 'pronto',
    };

    test('cartão vigente fica ativo, com a data final', () {
      final situacao = situacaoVisitante(cartao(), agora, ate);
      expect(situacao.ativo, isTrue);
      expect(situacao.texto, 'Ativo até 12/12 23:59');
    });

    test('revogado e expirado não ficam ativos', () {
      expect(
        situacaoVisitante({...cartao(), 'ativo': false}, agora, ate).texto,
        'Acesso revogado',
      );
      final expirado = situacaoVisitante(
        cartao(),
        agora,
        DateTime(2026, 12, 12, 9, 0),
      );
      expect(expirado.texto, 'Expirado');
      expect(expirado.ativo, isFalse);
    });

    test('rosto acompanha a validação da foto', () {
      expect(
        situacaoVisitante(
          {...facial(), 'cadastroConcluido': false, 'facialStatus': 'pendente'},
          agora,
          ate,
        ).texto,
        'Validando foto',
      );
      expect(
        situacaoVisitante(
          {...facial(), 'cadastroConcluido': false, 'facialStatus': 'erro'},
          agora,
          ate,
        ).texto,
        'Foto recusada',
      );
      expect(
        situacaoVisitante(facial(), agora, ate).texto,
        startsWith('Ativo'),
      );
    });
  });

  testWidgets('SeletorPerfil mostra os três perfis e devolve a escolha', (
    tester,
  ) async {
    PerfilUsuario? escolhido;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SeletorPerfil(
            selecionado: null,
            aoEscolher: (perfil) => escolhido = perfil,
          ),
        ),
      ),
    );

    expect(find.text('Aluno'), findsOneWidget);
    expect(find.text('Professor'), findsOneWidget);
    expect(find.text('Funcionário'), findsOneWidget);

    await tester.tap(find.text('Funcionário'));
    expect(escolhido, PerfilUsuario.funcionario);
  });

  testWidgets('SeletorPerfil desabilitado não aceita toque', (tester) async {
    PerfilUsuario? escolhido;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SeletorPerfil(
            selecionado: PerfilUsuario.aluno,
            habilitado: false,
            aoEscolher: (perfil) => escolhido = perfil,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Professor'));
    expect(escolhido, isNull);
  });
}

import 'package:flutter/material.dart';

import '../componentes/carteira_visual.dart';

import '../componentes/botao_sair.dart';

class TelaConcluida extends StatelessWidget {
  const TelaConcluida({super.key, required this.aoSair});
  final Future<void> Function() aoSair;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const MarcaCampus(),
      actions: [BotaoSair(aoSair: aoSair)],
    ),
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 342),
            child: Column(
              children: [
                const EtapaCadastro(3, 'CONCLUSÃO'),
                const SizedBox(height: 58),
                const CircleAvatar(
                  radius: 65,
                  backgroundColor: CoresCampus.menta,
                  child: Icon(
                    Icons.check_rounded,
                    size: 58,
                    color: CoresCampus.noite,
                  ),
                ),
                const SizedBox(height: 32),
                const Text(
                  'Cadastro realizado com sucesso',
                  textAlign: TextAlign.center,
                  style: tituloCampus,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Seu registro foi concluído e seus dados foram vinculados ao sistema de acesso.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 48),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 54),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Abrir minha carteira'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

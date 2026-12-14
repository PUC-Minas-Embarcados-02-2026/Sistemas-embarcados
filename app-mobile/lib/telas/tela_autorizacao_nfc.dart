import 'package:flutter/material.dart';

import '../componentes/carteira_visual.dart';

/// Pede autorização para usar o celular como cartão de acesso (NFC/RFID).
/// Fecha devolvendo `true` (permitiu), `false` (agora não) ou `null`
/// (voltou sem decidir).
class TelaAutorizacaoNfc extends StatelessWidget {
  const TelaAutorizacaoNfc({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const MarcaCampus()),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 390),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Acesso por NFC',
                          style: tituloCampus.copyWith(fontSize: 29),
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'Autorize o uso do celular como cartão de acesso.',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 22),
                        const Text(
                          'Com seu cadastro ativo, toque no cartão de acesso '
                          'da sua carteira e aproxime o celular do leitor.',
                          style: TextStyle(
                            height: 1.5,
                            fontSize: 15,
                            color: CoresCampus.secundario,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Disponível em celulares Android com emulação de cartão NFC. Você pode desativar a autorização na sua carteira.',
                          style: TextStyle(
                            fontSize: 13,
                            color: CoresCampus.secundario,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                  ),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Permitir'),
                ),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                  ),
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Agora não'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

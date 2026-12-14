import 'package:flutter/material.dart';

import '../componentes/carteira_visual.dart';

/// Aviso mostrado antes de abrir a câmera, com o que atrapalha o
/// reconhecimento do rosto.
class TelaOrientacaoFoto extends StatelessWidget {
  const TelaOrientacaoFoto({super.key, required this.aoContinuar});
  final VoidCallback aoContinuar;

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
                          'Antes de tirar a foto',
                          style: tituloCampus.copyWith(fontSize: 29),
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'Para que seu rosto fique visível na foto',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 22),
                        const Text(
                          'Retire óculos, boné e máscara.\n\nEscolha um local com luz de frente.\n\nSegure o celular na altura dos olhos e mantenha apenas seu rosto no enquadramento.',
                          style: TextStyle(
                            height: 1.5,
                            fontSize: 15,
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
                  onPressed: aoContinuar,
                  child: const Text('Entendi, abrir câmera'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

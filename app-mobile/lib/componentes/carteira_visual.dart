import 'package:flutter/material.dart';

abstract final class CoresCampus {
  static const noite = Color(0xFF122647);
  static const fundo = Color(0xFFF5FAFA);
  static const secundario = Color(0xFF536574);
  static const borda = Color(0xFFD5E4E8);
  static const menta = Color(0xFFE2F5F3);
  static const turquesa = Color(0xFF35D5C5);
  static const aprovado = Color(0xFF19675F);
}

class MarcaCampus extends StatelessWidget {
  const MarcaCampus({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.asset(
            'assets/imagens/logo_pa.png',
            width: 36,
            height: 36,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
          ),
        ),
        const SizedBox(width: 10),
        const Flexible(
          child: Text(
            'PUC Access',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: CoresCampus.noite,
            ),
          ),
        ),
      ],
    );
  }
}

class PainelCredencial extends StatelessWidget {
  const PainelCredencial({
    super.key,
    required this.child,
    this.cor = CoresCampus.menta,
    this.faixa = false,
  });
  final Widget child;
  final Color cor;
  final bool faixa;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(
        minHeight: cor == CoresCampus.menta ? 164 : 264,
      ),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cor,
        borderRadius: BorderRadius.circular(24),
        border: faixa ? Border.all(color: CoresCampus.borda) : null,
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _Ondas(credencial: cor != CoresCampus.menta),
            ),
          ),
          if (faixa)
            const Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 9,
              child: ColoredBox(color: CoresCampus.noite),
            ),
          Padding(padding: const EdgeInsets.all(22), child: child),
        ],
      ),
    );
  }
}

class _Ondas extends CustomPainter {
  const _Ondas({required this.credencial});
  final bool credencial;
  @override
  void paint(Canvas canvas, Size size) {
    final centro = credencial
        ? Offset(size.width - 32.5, 19.5)
        : Offset(size.width - 51.5, 35.5);
    final tinta = Paint()
      ..color = CoresCampus.turquesa
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final raio in [41.75, 52.75, 63.75, 74.75]) {
      canvas.drawCircle(centro, credencial ? raio - 10 : raio, tinta);
    }
  }

  @override
  bool shouldRepaint(_Ondas oldDelegate) =>
      credencial != oldDelegate.credencial;
}

const tituloCampus = TextStyle(
  fontSize: 34,
  height: 1.12,
  letterSpacing: -1,
  fontWeight: FontWeight.w700,
  color: CoresCampus.noite,
);

class EtapaCadastro extends StatelessWidget {
  const EtapaCadastro(this.etapa, this.rotulo, {super.key});
  final int etapa;
  final String rotulo;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Etapa $etapa de 3',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 1; i <= 3; i++) ...[
              if (i > 1) const SizedBox(width: 7),
              Expanded(
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: i <= etapa ? CoresCampus.noite : CoresCampus.borda,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Text(
          rotulo,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: CoresCampus.secundario,
          ),
        ),
      ],
    ),
  );
}

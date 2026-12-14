import 'package:flutter/material.dart';

import 'componentes/carteira_visual.dart';

import 'package:firebase_core/firebase_core.dart';

import 'firebase_options.dart';
import 'servicos/autenticacao_service.dart';
import 'telas/controle_sessao.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  runApp(const PucAccessApp());
}

class PucAccessApp extends StatelessWidget {
  const PucAccessApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PUC Access',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: CoresCampus.fundo,
        colorScheme: ColorScheme.fromSeed(seedColor: CoresCampus.noite)
            .copyWith(
              primary: CoresCampus.noite,
              onPrimary: Colors.white,
              secondary: CoresCampus.noite,
              secondaryContainer: CoresCampus.menta,
              onSecondaryContainer: CoresCampus.noite,
              surface: CoresCampus.fundo,
              onSurface: CoresCampus.noite,
              outline: CoresCampus.borda,
            ),
        appBarTheme: const AppBarTheme(
          backgroundColor: CoresCampus.fundo,
          foregroundColor: CoresCampus.noite,
          surfaceTintColor: Colors.transparent,
          centerTitle: false,
          elevation: 0,
        ),
        fontFamily: 'Inter',
      ),
      home: ControleSessao(autenticacao: AutenticacaoService()),
    );
  }
}

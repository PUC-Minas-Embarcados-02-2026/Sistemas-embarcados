import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_nfc_kit/flutter_nfc_kit.dart';

class NfcReadException implements Exception {
  const NfcReadException(this.message);

  final String message;
}

class NfcService {
  static const _cartaoNfc = MethodChannel('puc_access/cartao_nfc');
  static const _pollTimeout = Duration(seconds: 20);
  static const _timeoutMessage = 'Nenhum cartão detectado. Tente novamente.';
  static bool _reading = false;

  static bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> iniciarCartao(String passe) =>
      _cartaoNfc.invokeMethod('iniciar', {'passe': passe});

  Future<void> encerrarCartao() => _cartaoNfc.invokeMethod('encerrar');

  Future<Map<String, dynamic>> readCard() async {
    if (!isSupportedPlatform) {
      throw const NfcReadException(
        'A leitura está disponível em celulares Android com NFC.',
      );
    }
    if (_reading) {
      throw const NfcReadException('Já existe uma leitura NFC em andamento.');
    }

    _reading = true;
    try {
      final availability = await FlutterNfcKit.nfcAvailability;
      switch (availability) {
        case NFCAvailability.disabled:
          throw const NfcReadException(
            'Ative o NFC nas configurações do celular e tente novamente.',
          );
        case NFCAvailability.not_supported:
          throw const NfcReadException('Este celular não tem suporte a NFC.');
        case NFCAvailability.available:
          break;
      }

      try {
        final tag = await FlutterNfcKit.poll(timeout: _pollTimeout)
            .timeout(_pollTimeout + const Duration(seconds: 1));
        if (tag.id.isEmpty) {
          throw const NfcReadException(
            'O cartão foi detectado, mas o UID não pôde ser lido.',
          );
        }
        return {
          'id': tag.id,
          'type': tag.type.name,
          'standard': tag.standard,
          'ndefAvailable': tag.ndefAvailable,
        };
      } on TimeoutException {
        throw const NfcReadException(_timeoutMessage);
      } on PlatformException catch (error) {
        switch (error.code) {
          case '408':
            throw const NfcReadException(_timeoutMessage);
          case '404':
            throw const NfcReadException(
              'O NFC ficou indisponível. Confira se ele está ativado.',
            );
          default:
            rethrow;
        }
      } finally {
        try {
          await FlutterNfcKit.finish();
        } on PlatformException catch (error) {
          debugPrint('Erro ao encerrar a sessão NFC (${error.code}).');
        }
      }
    } finally {
      _reading = false;
    }
  }
}

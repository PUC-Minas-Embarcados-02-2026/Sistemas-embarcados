import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:puc_access/servicos/service_nfc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('flutter_nfc_kit/method');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('NFC desligado avisa sem tentar encerrar uma sessão', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'getNFCAvailability') return 'disabled';
      throw PlatformException(code: '404');
    });

    await expectLater(
      NfcService().readCard(),
      throwsA(
        isA<NfcReadException>().having(
          (error) => error.message,
          'mensagem',
          contains('Ative o NFC'),
        ),
      ),
    );
    expect(calls, ['getNFCAvailability']);
  });

  test('Tempo esgotado encerra a sessão e permite ler outro cartão', () async {
    final calls = <String>[];
    var attempts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getNFCAvailability':
          return 'available';
        case 'poll':
          if (attempts++ == 0) throw PlatformException(code: '408');
          return jsonEncode({
            'id': '04ABC123',
            'type': 'mifare_ultralight',
            'standard': 'ISO 14443-3 (Type A)',
            'ndefAvailable': false,
          });
        case 'finish':
          return '';
        default:
          throw MissingPluginException();
      }
    });

    final service = NfcService();
    await expectLater(
      service.readCard(),
      throwsA(
        isA<NfcReadException>().having(
          (error) => error.message,
          'mensagem',
          contains('Nenhum cartão detectado'),
        ),
      ),
    );

    final card = await service.readCard();
    expect(card['id'], '04ABC123');
    expect(card['type'], 'mifare_ultralight');
    expect(calls, [
      'getNFCAvailability',
      'poll',
      'finish',
      'getNFCAvailability',
      'poll',
      'finish',
    ]);
  });
}

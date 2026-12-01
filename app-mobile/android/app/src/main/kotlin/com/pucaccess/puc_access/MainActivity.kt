package com.pucaccess.puc_access

import android.content.pm.PackageManager
import android.nfc.NfcAdapter
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var emPrimeiroPlano = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "puc_access/cartao_nfc")
            .setMethodCallHandler { call, result ->
                if (call.method == "encerrar") {
                    CartaoAcessoNfc.encerrar()
                    result.success(null)
                    return@setMethodCallHandler
                }
                if (call.method != "iniciar") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val adapter = NfcAdapter.getDefaultAdapter(this)
                val passe = call.argument<String>("passe").orEmpty()
                when {
                    adapter == null || !packageManager.hasSystemFeature(
                        PackageManager.FEATURE_NFC_HOST_CARD_EMULATION,
                    ) -> result.error("sem_hce", "Este celular não suporta emulação de cartão NFC.", null)
                    !adapter.isEnabled -> result.error("nfc_desligado", "Ative o NFC do celular.", null)
                    !emPrimeiroPlano ->
                        result.error("app_em_segundo_plano", "Abra o PUC Access para usar o NFC.", null)
                    !passe.matches(Regex("[0-9a-f]{32}")) ->
                        result.error("passe_invalido", "Toque novamente para preparar o cartão NFC.", null)
                    else -> {
                        CartaoAcessoNfc.iniciar(passe)
                        result.success(null)
                    }
                }
            }
    }

    override fun onResume() {
        super.onResume()
        emPrimeiroPlano = true
    }

    override fun onPause() {
        emPrimeiroPlano = false
        CartaoAcessoNfc.encerrar()
        super.onPause()
    }
}

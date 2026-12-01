package com.pucaccess.puc_access

import android.nfc.cardemulation.HostApduService
import android.os.Bundle
import android.os.SystemClock

class CartaoAcessoNfc : HostApduService() {
    private var selecionado = false

    override fun processCommandApdu(apdu: ByteArray, extras: Bundle?): ByteArray {
        val passe = passeAtivo?.takeIf { SystemClock.elapsedRealtime() < expiraEm }
        if (passe == null) {
            encerrar()
            selecionado = false
            return byteArrayOf(0x69, 0x85.toByte())
        }
        if (apdu.contentEquals(selecionar) || apdu.contentEquals(selecionar + 0.toByte())) {
            selecionado = true
            return sucesso
        }
        if (!selecionado || !apdu.contentEquals(lerPasse)) {
            selecionado = false
            return byteArrayOf(0x6D, 0)
        }

        selecionado = false
        val resposta = passe + sucesso
        encerrar()
        return resposta
    }

    override fun onDeactivated(reason: Int) {
        selecionado = false
    }

    companion object {
        private const val tamanhoPasse = 16
        private val sucesso = byteArrayOf(0x90.toByte(), 0)
        private val lerPasse = byteArrayOf(0x80.toByte(), 0x10, 0, 0, tamanhoPasse.toByte())
        private val selecionar = byteArrayOf(
            0, 0xA4.toByte(), 0x04, 0, 8,
            0xF0.toByte(), 0x50, 0x55, 0x43, 0x41, 0x43, 0x43, 0x02,
        )
        private var passeAtivo: ByteArray? = null
        private var expiraEm = 0L

        fun iniciar(passe: String) {
            encerrar()
            passeAtivo = ByteArray(tamanhoPasse) { passe.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
            expiraEm = SystemClock.elapsedRealtime() + 25_000L
        }

        fun encerrar() {
            expiraEm = 0L
            passeAtivo?.fill(0)
            passeAtivo = null
        }
    }
}

"""Valida os passes NFC e os cartões RFID recebidos pelo ESP32 por USB."""

import argparse
import os
import re
import ssl
import sys
from contextlib import contextmanager
from datetime import datetime, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
from time import sleep

from firebase_admin import firestore
from google.api_core.exceptions import GoogleAPIError
from google.cloud.firestore_v1.base_query import FieldFilter


@contextmanager
def certificados_do_sistema():
    # No Windows, requests e gRPC podem usar pacotes de CA diferentes do sistema.
    variaveis = ("REQUESTS_CA_BUNDLE", "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH")
    faltantes = [nome for nome in variaveis if nome not in os.environ]
    if sys.platform != "win32" or not faltantes:
        yield
        return

    certificados = ssl.create_default_context().get_ca_certs(binary_form=True)
    if not certificados:
        yield
        return

    with TemporaryDirectory(prefix="puc-nfc-ca-", ignore_cleanup_errors=True) as diretorio:
        bundle = Path(diretorio) / "certificados.pem"
        bundle.write_text("".join(map(ssl.DER_cert_to_PEM_cert, certificados)), encoding="ascii")
        for nome in faltantes:
            os.environ[nome] = str(bundle)
        try:
            yield
        finally:
            for nome in faltantes:
                os.environ.pop(nome, None)


@firestore.transactional
def consumir_passe(transacao, banco, codigo):
    consulta = (
        banco.collection("passesNfc")
        .where(filter=FieldFilter("passe", "==", codigo))
        .limit(2)
    )
    resultados = consulta.get(transaction=transacao, timeout=3)
    if len(resultados) != 1:
        return False

    passe = resultados[0]
    emitido_em = passe.to_dict().get("emitidoEm")
    if not isinstance(emitido_em, datetime) or emitido_em.tzinfo is None:
        return False
    idade = passe.read_time - emitido_em
    if not timedelta(0) <= idade < timedelta(seconds=30):
        return False

    cadastro = banco.collection("usuarios").document(passe.id)
    usuario = cadastro.get(transaction=transacao, timeout=3).to_dict() or {}
    if (
        usuario.get("nfcAutorizado") is not True
        or usuario.get("cadastroConcluido") is not True
        or usuario.get("facialStatus") != "pronto"
    ):
        return False

    transacao.delete(passe.reference)
    return True


def atender_serial(conexao, banco, buscar_cartao):
    buffer = b""
    while True:
        parte = conexao.read_until(size=128)
        if len(buffer) < 128:
            buffer += parte
        if not parte.endswith(b"\n"):
            continue
        linha = buffer.strip() if len(buffer) < 128 else b""
        buffer = b""
        if not linha:
            continue
        pedido_nfc = re.fullmatch(rb"NFC VALIDAR ([0-9a-f]{32})", linha)
        pedido_rfid = re.fullmatch(rb"RFID VALIDAR ([0-9a-f]+) ([0-9]{1,10})", linha)
        if pedido_nfc:
            tipo, codigo, identificador = b"NFC", pedido_nfc[1], pedido_nfc[1]
        elif pedido_rfid and len(pedido_rfid[1]) in (8, 14, 20):
            tipo, codigo = b"RFID", pedido_rfid[1]
            identificador = codigo + b" " + pedido_rfid[2]
        else:
            if not linha.startswith((b"NFC VALIDAR", b"RFID VALIDAR")):
                print(linha.decode("utf-8", errors="replace"), flush=True)
            continue

        rotulo = tipo.decode("ascii")
        try:
            valor = codigo.decode("ascii")
            if pedido_nfc:
                autorizado = consumir_passe(banco.transaction(max_attempts=2), banco, valor)
            else:
                autorizado = buscar_cartao(valor, timeout=3, retry=None) is not None
        except (GoogleAPIError, ValueError) as erro:
            print(f"{rotulo}: falha na validacao pelo Firebase ({type(erro).__name__})", flush=True)
            autorizado = False

        status = b"OK" if autorizado else b"NEGADO"
        conexao.write(tipo + b" " + status + b" " + identificador + b"\n")
        if pedido_nfc:
            print("NFC: passe autorizado." if autorizado else "NFC: passe recusado.", flush=True)
        else:
            print("RFID: cartao autorizado." if autorizado else "RFID: cartao recusado.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("porta", help="Porta serial do ESP32, como COM6 ou /dev/ttyUSB0")
    args = parser.parse_args()

    import serial
    try:
        with certificados_do_sistema():
            from firebase_config import db
            from rfid_service import buscar_usuario_por_rfid

            ultima_falha = None
            while True:
                try:
                    with serial.Serial(
                        args.porta, 115200, timeout=0.25, write_timeout=1
                    ) as conexao:
                        ultima_falha = None
                        print(f"Validador NFC ativo em {args.porta}.", flush=True)
                        atender_serial(conexao, db, buscar_usuario_por_rfid)
                except serial.SerialException as erro:
                    mensagem = str(erro)
                    if mensagem != ultima_falha:
                        print(
                            f"Aguardando {args.porta}. Feche o Monitor Serial e confira o USB. "
                            f"Detalhe: {mensagem}",
                            flush=True,
                        )
                    ultima_falha = mensagem
                    sleep(2)
    except KeyboardInterrupt:
        print("\nValidador NFC encerrado.")


if __name__ == "__main__":
    main()

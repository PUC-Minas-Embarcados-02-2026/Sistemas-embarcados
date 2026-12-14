"""Escuta fotos do app e prepara os cadastros (modo contínuo 24/7 na Raspberry Pi 5)."""
import argparse
from queue import Empty, Queue
import signal
import time

from banco_facial import conectar, processar_documento
from facial_real import MotorFacial

# Cadastros de pessoas e de visitantes (feitos por funcionários) usam os mesmos
# campos de foto e passam pelo mesmo processamento.
COLECOES = ('usuarios', 'visitantes')


def main():
    argumentos = argparse.ArgumentParser(description=__doc__)
    argumentos.add_argument('--uma-vez', action='store_true', help='Processar os cadastros atuais e sair.')
    args = argumentos.parse_args()

    executando = True

    def _tratar_sinal(signum, _frame):
        nonlocal executando
        print(f'[INTEGRACAO] Sinal {signum} recebido; encerrando com segurança...')
        executando = False

    signal.signal(signal.SIGINT, _tratar_sinal)
    if hasattr(signal, 'SIGTERM'):
        signal.signal(signal.SIGTERM, _tratar_sinal)

    motor = MotorFacial()
    db = None
    observadores = []
    try:
        while executando and db is None:
            try:
                db = conectar()
            except Exception as erro:
                print(f'[INTEGRACAO] Aguardando conexão com Firebase ({type(erro).__name__}: {erro})...')
                time.sleep(3)

        if not executando or db is None:
            return

        if args.uma_vez:
            for colecao in COLECOES:
                for documento in db.collection(colecao).stream():
                    processar_documento(db, documento, motor)
            return

        fila = Queue()

        def receber(documentos, alteracoes, horario):
            for alteracao in alteracoes:
                if alteracao.type.name != 'REMOVED':
                    fila.put(alteracao.document)

        observadores = [db.collection(colecao).on_snapshot(receber) for colecao in COLECOES]
        print('Integração ativa (24/7). Aguardando fotos cadastradas no app.')
        while executando:
            try:
                documento = fila.get(timeout=1)
            except Empty:
                continue
            try:
                processar_documento(db, documento, motor)
            except Exception as erro:
                print(f'[INTEGRACAO] Erro ao processar cadastro ({type(erro).__name__}: {erro}).')
    finally:
        for observador in observadores:
            observador.unsubscribe()
        if db:
            db.close()
        motor.fechar()
        print('Integração encerrada.')


if __name__ == '__main__':
    main()

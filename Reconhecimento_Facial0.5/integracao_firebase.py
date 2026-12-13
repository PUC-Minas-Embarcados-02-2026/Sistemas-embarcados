"""Escuta fotos do app e prepara os cadastros. Execute antes de cadastrar no app."""
import argparse
from queue import Queue, Empty

from banco_facial import conectar, processar_documento
from facial_real import MotorFacial

# Cadastros de pessoas e de visitantes (feitos por funcionários) usam os mesmos
# campos de foto e passam pelo mesmo processamento.
COLECOES = ('usuarios', 'visitantes')


def main():
    argumentos = argparse.ArgumentParser(description=__doc__)
    argumentos.add_argument('--uma-vez', action='store_true', help='Processar os cadastros atuais e sair.')
    args = argumentos.parse_args()
    motor = MotorFacial()
    db = None
    observadores = []
    try:
        db = conectar()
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
        print('Integração ativa. Cadastre uma foto no app. Ctrl+C para encerrar.')
        while True:
            try:
                documento = fila.get(timeout=1)
            except Empty:
                continue
            processar_documento(db, documento, motor)
    except KeyboardInterrupt:
        print('\nIntegração encerrada.')
    finally:
        for observador in observadores:
            observador.unsubscribe()
        if db:
            db.close()
        motor.fechar()


if __name__ == '__main__':
    main()

"""Catraca integrada na Raspberry Pi 5 (modo contínuo 24/7, sem interface gráfica).

Fluxo na Raspberry Pi 5:
  - Webcam -> filtros de qualidade v0.5 -> ONNX -> Firebase (usuarios/visitantes)
  - Leitura contínua do MFRC522 (SPI0): cartão RFID físico (UID) e celular NFC (HCE / passesNfc)
  - Acionamento direto do Servo motor (GPIO 18 / PWM 50 Hz via RPi.GPIO/rpi-lgpio) e do Display LCD 16x2 I2C (PCF8574T)

Projetado para rodar via systemd no boot da Pi 5 sem login (com reconexão
automática de câmera/rede e encerramento limpo via SIGTERM/SIGINT).
"""
import argparse
import os
import signal
import time
import unicodedata
from datetime import datetime, timezone
from threading import Lock

import cv2

import config
from banco_facial import (
    candidato,
    conectar,
    registrar_decisao,
    registrar_decisao_nfc,
    registrar_decisao_rfid,
)
from facial_real import FotoInvalida, MotorFacial, identificar
from hardware_pi import HardwareCatraca


def deve_rodar_sem_janela(flag_sem_janela: bool, flag_com_janela: bool = False) -> bool:
    """No Linux sem DISPLAY/WAYLAND (ex: systemd sem login), força modo headless."""
    if flag_sem_janela:
        return True
    if flag_com_janela:
        return False
    if os.name != 'nt' and not (os.environ.get('DISPLAY') or os.environ.get('WAYLAND_DISPLAY')):
        return True
    return False


def abrir_camera(indice: int):
    cap = cv2.VideoCapture(indice, cv2.CAP_DSHOW) if os.name == 'nt' else cv2.VideoCapture(indice)
    if not cap.isOpened():
        cap.release()
        return None
    cap.set(cv2.CAP_PROP_FRAME_WIDTH, config.FRAME_WIDTH)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, config.FRAME_HEIGHT)
    cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
    return cap


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--camera', type=int, default=config.CAMERA_INDEX)
    parser.add_argument('--limiar', type=float, default=0.60)
    parser.add_argument('--margem', type=float, default=0.08)
    parser.add_argument('--dispositivo', default='raspberry_pi_5')
    parser.add_argument('--simular-hardware', action='store_true', default=config.SIMULAR_HARDWARE,
                        help='Força modo simulado para Servo, LCD e RFID (automático no PC).')
    parser.add_argument('--sem-janela', action='store_true',
                        help='Executa sem janela OpenCV (automático no Linux sem monitor/login).')
    parser.add_argument('--com-janela', action='store_true',
                        help='Força abertura da janela OpenCV para depuração visual.')
    args = parser.parse_args()
    if not 0 < args.limiar <= 1 or not 0 <= args.margem <= 2:
        parser.error('Limiar deve estar entre 0 e 1; margem entre 0 e 2.')

    sem_janela = deve_rodar_sem_janela(args.sem_janela, args.com_janela)

    executando = True

    def _tratar_sinal(signum, _frame):
        nonlocal executando
        print(f'[CATRACA] Sinal {signum} recebido; encerrando com segurança...')
        executando = False

    signal.signal(signal.SIGINT, _tratar_sinal)
    if hasattr(signal, 'SIGTERM'):
        signal.signal(signal.SIGTERM, _tratar_sinal)

    hw = HardwareCatraca(simular=args.simular_hardware)
    hw.display.exibir('Iniciando...', 'Aguarde')
    motor = MotorFacial()
    db = cap = None
    observadores = []
    # Uma galeria por coleção: pessoas (usuarios) e visitantes com acesso facial.
    galerias = {'usuarios': {}, 'visitantes': {}}
    trava = Lock()
    try:
        # No boot da Pi 5, a rede pode levar alguns segundos para ficar disponível.
        while executando and db is None:
            try:
                db = conectar()
            except FileNotFoundError as erro:
                print(f'[FIREBASE] {erro}')
                hw.display.exibir('Erro Firebase', 'Falta credencial')
                time.sleep(5)
            except Exception as erro:
                print(f'[FIREBASE] Aguardando conexão ({type(erro).__name__}: {erro})...')
                hw.display.exibir('Conectando...', 'Sem internet')
                time.sleep(3)

        if not executando or db is None:
            return

        def observar(colecao):
            def receber(documentos, alteracoes, horario):
                novos = {}
                for doc in documentos:
                    pessoa = candidato(doc.id, doc.to_dict(), motor.modelo_id, colecao)
                    if pessoa:
                        novos[doc.id] = pessoa
                with trava:
                    galerias[colecao].clear()
                    galerias[colecao].update(novos)
            return receber

        observadores = [db.collection(colecao).on_snapshot(observar(colecao)) for colecao in galerias]

        while executando and cap is None:
            cap = abrir_camera(args.camera)
            if cap is None:
                print(f'[CAMERA] Não foi possível abrir a câmera {args.camera}. Tentando novamente em 3s...')
                hw.display.exibir('Erro camera', 'Reconectando...')
                time.sleep(3)

        if not executando or cap is None:
            return

        hw.display.mostrar_padrao()
        anterior, consecutivos, proximo_evento = None, 0, 0.0
        ultima_identidade, ultima_mensagem, ultima_cor = None, '', (0, 180, 255)
        modo_ui = 'headless' if sem_janela else 'janela'
        print(f'Catraca ativa ({hw.status_resumo()} | {modo_ui}).')

        while executando:
            ok, frame = cap.read()
            if not ok:
                print('[CAMERA] Falha ao ler frame; tentando reconectar câmera...')
                hw.display.exibir('Erro camera', 'Reconectando...')
                cap.release()
                cap = None
                time.sleep(2)
                while executando and cap is None:
                    cap = abrir_camera(args.camera)
                    if cap is None:
                        time.sleep(3)
                if cap is not None:
                    hw.display.mostrar_padrao()
                continue

            # Leitura contínua do MFRC522 (SPI0): cartão RFID físico ou celular Android (NFC HCE)
            credencial = hw.ler_credencial()
            if credencial is not None:
                tipo_cred, valor_cred = credencial
                try:
                    if tipo_cred == 'nfc':
                        liberado_cred, pessoa_cred = registrar_decisao_nfc(
                            db, valor_cred, args.dispositivo, acionamento_fisico=hw.acionamento_fisico
                        )
                    else:
                        liberado_cred, pessoa_cred = registrar_decisao_rfid(
                            db, valor_cred, args.dispositivo, acionamento_fisico=hw.acionamento_fisico
                        )
                except Exception as erro:
                    print(f'[{tipo_cred.upper()}] Falha Firebase ({type(erro).__name__}); acesso não liberado.')
                    hw.negar_acesso('Erro conexao')
                else:
                    if liberado_cred and pessoa_cred:
                        hw.liberar_acesso(pessoa_cred['nome'], via=tipo_cred)
                        msg_cred = f"Bem-vindo, {pessoa_cred['nome']} ({tipo_cred.upper()})!"
                        cor_cred = (0, 200, 0)
                    else:
                        motivo_lcd = 'Passe invalido' if tipo_cred == 'nfc' else 'Cartao invalido'
                        hw.negar_acesso(motivo_lcd)
                        msg_cred = (
                            'Passe NFC nao autorizado'
                            if tipo_cred == 'nfc'
                            else f'RFID nao autorizado ({valor_cred})'
                        )
                        cor_cred = (0, 0, 255)
                    if not sem_janela:
                        msg_ascii = unicodedata.normalize('NFKD', msg_cred).encode('ascii', 'ignore').decode()
                        for _ in range(30):
                            ok_f, f = cap.read()
                            if not ok_f:
                                break
                            cv2.putText(f, msg_ascii[:85], (10, 30),
                                        cv2.FONT_HERSHEY_SIMPLEX, 0.7, cor_cred, 2)
                            cv2.imshow('PUC Access - Catraca Pi 5', f)
                            cv2.waitKey(1)
                        for _ in range(5):
                            cap.read()
                continue

            cor = (0, 180, 255)
            debug_txt = ''
            with trava:
                pessoas = [p for galeria in galerias.values() for p in galeria.values()]
            # A validade de um visitante pode acabar sem o documento mudar.
            agora_utc = datetime.now(timezone.utc)
            pessoas = [p for p in pessoas if not p.get('expira') or p['expira'] > agora_utc]

            try:
                rosto_proc = motor.processar(frame, modo='destravamento', verificar_acessorios=False)
                if rosto_proc.rosto is not None:
                    r = rosto_proc.rosto
                    debug_txt = (f'Dist.olhos: {r.proporcao_olhos:.3f} | yaw: {r.yaw:+.2f} | '
                                 f'pitch: {r.pitch:+.2f} | nitidez: {r.nitidez:.0f}')
                usuario, nota = identificar(rosto_proc.vetor, pessoas, args.limiar, args.margem)
                identidade = f"{usuario['colecao']}/{usuario['id']}" if usuario else None
                consecutivos = min(3, consecutivos + 1) if identidade and identidade == anterior else (1 if identidade else 0)
                anterior = identidade
                mensagem = 'Rosto nao cadastrado' if pessoas else 'Aguardando cadastros prontos no Firebase'
                if usuario:
                    mensagem = f"Confirmando {usuario['nome']} ({consecutivos}/3)"
                agora = time.monotonic()
                if (consecutivos >= 3 or (pessoas and usuario is None)) and agora >= proximo_evento:
                    try:
                        liberado = registrar_decisao(
                            db, usuario, nota, motor.modelo_id, args.dispositivo,
                            acionamento_fisico=hw.acionamento_fisico,
                        )
                    except Exception as erro:
                        # Sem confirmar o registro atual no servidor, nunca liberar.
                        mensagem = 'Falha de conexao com Firebase: acesso nao liberado'
                        print(f'Falha Firebase ({type(erro).__name__}); acesso não liberado.')
                        hw.negar_acesso('Erro conexao')
                        consecutivos, anterior = 0, None
                    else:
                        if liberado:
                            hw.liberar_acesso(usuario['nome'], via='facial')
                            sufixo = 'CATRACA LIBERADA' if hw.acionamento_fisico else 'LIBERACAO SIMULADA'
                            mensagem = f"Bem-vindo, {usuario['nome']}! {sufixo}"
                            cor = (0, 200, 0)
                        else:
                            hw.negar_acesso('Nao reconhecido')
                            mensagem = 'ACESSO NEGADO'
                            cor = (0, 0, 255)
                        print(f"{mensagem} | similaridade={nota:.3f}")
                    proximo_evento = agora + 8
                    ultima_identidade, ultima_mensagem, ultima_cor = identidade, mensagem, cor
                elif usuario and consecutivos >= 3:
                    if identidade == ultima_identidade:
                        mensagem, cor = ultima_mensagem, ultima_cor
                    else:
                        mensagem = 'Aguarde para registrar o proximo acesso'
                x1, y1, x2, y2 = rosto_proc.bbox
                cv2.rectangle(frame, (x1, y1), (x2, y2), cor, 2)
            except FotoInvalida as erro:
                anterior, consecutivos = None, 0
                mensagem = str(erro)

            if not sem_janela:
                mensagem = unicodedata.normalize('NFKD', mensagem).encode('ascii', 'ignore').decode()
                cv2.putText(frame, mensagem[:85], (10, 28), cv2.FONT_HERSHEY_SIMPLEX, 0.52, cor, 2)
                if debug_txt:
                    cv2.putText(frame, debug_txt, (10, 52), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (255, 255, 0), 1)
                cv2.putText(frame, f'{len(pessoas)} cadastros | {hw.status_resumo()} | Q: sair',
                            (10, frame.shape[0] - 15), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (255, 255, 255), 1)
                cv2.imshow('PUC Access - Catraca Pi 5', frame)
                if cv2.waitKey(1) & 0xFF == ord('q'):
                    break
    finally:
        hw.fechar()
        if cap is not None:
            cap.release()
        if not sem_janela:
            cv2.destroyAllWindows()
        for observador in observadores:
            observador.unsubscribe()
        if db:
            db.close()
        motor.fechar()


if __name__ == '__main__':
    main()

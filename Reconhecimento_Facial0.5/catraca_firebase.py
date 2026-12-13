"""Catraca integrada: webcam -> qualidade v0.5 -> ONNX -> Firebase + Arduino (LCD/RFID)."""
import argparse
import os
import time
import unicodedata
from datetime import datetime, timezone
from threading import Lock

import cv2

import config
from banco_facial import candidato, conectar, registrar_decisao
from facial_real import FotoInvalida, MotorFacial, identificar


def conectar_arduino(porta: str | None, baudrate: int):
    """Abre a conexão serial com o Arduino (LCD + RFID) se uma porta estiver configurada."""
    if not porta:
        return None
    try:
        import serial  # type: ignore
    except ImportError:
        print('[AVISO SERIAL] pyserial não instalado; Arduino/RFID desativado.')
        return None
    try:
        print(f'[SERIAL] Conectando ao Arduino na porta {porta} ({baudrate} bps)...')
        conn = serial.Serial(porta, baudrate, timeout=1)
        time.sleep(2)  # Aguarda o Arduino reiniciar após abrir a serial
        return conn
    except Exception as erro:
        print(f'[ERRO SERIAL] Não foi possível conectar ao Arduino: {erro}')
        return None


def enviar_display_arduino(serial_conn, nome: str):
    """Envia <nome>\\n para o Arduino exibir boas-vindas no display LCD."""
    if not serial_conn:
        return
    try:
        nome_limpo = unicodedata.normalize('NFKD', nome).encode('ascii', 'ignore').decode()
        serial_conn.write(f'{nome_limpo}\n'.encode('utf-8'))
        serial_conn.flush()
        print(f'[SERIAL] Nome enviado para o display: {nome_limpo}')
    except Exception as erro:
        print(f'[ERRO SERIAL] Falha ao enviar nome ao Arduino: {erro}')


def ler_rfid_arduino(serial_conn):
    """Lê de forma não bloqueante a resposta do RFID enviada pelo Arduino via Serial."""
    if serial_conn and serial_conn.in_waiting > 0:
        try:
            linha = serial_conn.readline().decode('utf-8', errors='ignore').strip()
            if not linha:
                return None
            if linha == 'Abre porta':
                return 'Tag Valida'
            if linha == 'Invalido :(':
                print('[RFID] Tag lida pelo Arduino é inválida.')
            else:
                print(f'[ARDUINO MSG] {linha}')
        except Exception as erro:
            print(f'[ERRO SERIAL] {erro}')
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--camera', type=int, default=config.CAMERA_INDEX)
    parser.add_argument('--limiar', type=float, default=0.60)
    parser.add_argument('--margem', type=float, default=0.08)
    parser.add_argument('--dispositivo', default='notebook_demo')
    parser.add_argument('--porta-arduino', default=config.PORTA_ARDUINO,
                        help='Porta serial do Arduino (ex: COM3 ou /dev/ttyACM0).')
    parser.add_argument('--baudrate', type=int, default=config.BAUDRATE_ARDUINO)
    args = parser.parse_args()
    if not 0 < args.limiar <= 1 or not 0 <= args.margem <= 2:
        parser.error('Limiar deve estar entre 0 e 1; margem entre 0 e 2.')

    motor = MotorFacial()
    db = cap = serial_conn = None
    observadores = []
    # Uma galeria por coleção: pessoas (usuarios) e visitantes com acesso facial.
    galerias = {'usuarios': {}, 'visitantes': {}}
    trava = Lock()
    try:
        db = conectar()
        serial_conn = conectar_arduino(args.porta_arduino, args.baudrate)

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
        cap = cv2.VideoCapture(args.camera, cv2.CAP_DSHOW) if os.name == 'nt' else cv2.VideoCapture(args.camera)
        if not cap.isOpened():
            raise RuntimeError('Não foi possível abrir a webcam. Feche outros apps ou tente --camera 0 ou 1.')
        cap.set(cv2.CAP_PROP_FRAME_WIDTH, config.FRAME_WIDTH)
        cap.set(cv2.CAP_PROP_FRAME_HEIGHT, config.FRAME_HEIGHT)
        cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)

        anterior, consecutivos, proximo_evento = None, 0, 0.0
        ultima_identidade, ultima_mensagem, ultima_cor = None, '', (0, 180, 255)
        print('Webcam ativa (Facial + RFID). Q encerra. Liberação simulada no PC; LCD/RFID via Serial se conectado.')

        while True:
            ok, frame = cap.read()
            if not ok:
                raise RuntimeError('A câmera parou de fornecer imagens.')

            # Leitura contínua do RFID via Arduino desde o início (sem esperar falhas faciais)
            tag = ler_rfid_arduino(serial_conn)
            if tag is not None:
                print('[CATRACA] Acesso liberado via RFID (Arduino).')
                for _ in range(45):
                    ok_f, f = cap.read()
                    if not ok_f:
                        break
                    cv2.putText(f, 'Bem-vindo, RFID!', (10, 30),
                                cv2.FONT_HERSHEY_SIMPLEX, 0.8, (0, 200, 0), 2)
                    cv2.imshow('PUC Access - Reconhecimento integrado', f)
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
                        liberado = registrar_decisao(db, usuario, nota, motor.modelo_id, args.dispositivo)
                    except Exception as erro:
                        # Sem confirmar o registro atual no servidor, nunca liberar.
                        mensagem = 'Falha de conexao com Firebase: acesso nao liberado'
                        print(f'Falha Firebase ({type(erro).__name__}); acesso não liberado.')
                        consecutivos, anterior = 0, None
                    else:
                        if liberado:
                            enviar_display_arduino(serial_conn, usuario['nome'])
                            mensagem = f"Bem-vindo, {usuario['nome']}! LIBERACAO SIMULADA"
                            cor = (0, 200, 0)
                        else:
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

            # OpenCV usa fonte ASCII; mantém a mensagem legível na janela.
            mensagem = unicodedata.normalize('NFKD', mensagem).encode('ascii', 'ignore').decode()
            cv2.putText(frame, mensagem[:85], (10, 28), cv2.FONT_HERSHEY_SIMPLEX, 0.52, cor, 2)
            if debug_txt:
                cv2.putText(frame, debug_txt, (10, 52), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (255, 255, 0), 1)
            status_arduino = 'Arduino: ON' if serial_conn else 'Arduino: OFF'
            cv2.putText(frame, f'DEMO | {len(pessoas)} cadastros | {status_arduino} | Q: sair',
                        (10, frame.shape[0] - 15), cv2.FONT_HERSHEY_SIMPLEX, 0.5, (255, 255, 255), 1)
            cv2.imshow('PUC Access - Reconhecimento integrado', frame)
            if cv2.waitKey(1) & 0xFF == ord('q'):
                break
    except KeyboardInterrupt:
        pass
    finally:
        if serial_conn is not None:
            serial_conn.close()
        if cap is not None:
            cap.release()
        cv2.destroyAllWindows()
        for observador in observadores:
            observador.unsubscribe()
        if db:
            db.close()
        motor.fechar()


if __name__ == '__main__':
    main()

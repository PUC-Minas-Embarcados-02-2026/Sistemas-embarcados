"""
destravamento.py

Fluxo offline de DESTRAVAMENTO DA CATRACA na Raspberry Pi 5 (JSON local + TFLite):
  - detecta o rosto mais próximo da câmera ou lê o cartão/tag RFID diretamente no SPI0
  - gera o embedding e compara com os usuários cadastrados no JSON local
  - se bater (ou se o UID do RFID estiver em config.RFID_UIDS_OFFLINE), aciona
    o servo motor e exibe mensagem no display LCD I2C conectados à Raspberry Pi 5
"""

import os
import cv2

import config
from database import BancoUsuarios
from embedding import ExtratorTFLite
from face_utils import DetectorFacial, avaliar_distancia, avaliar_qualidade
from hardware_pi import HardwareCatraca


def rodar_catraca():
    detector = DetectorFacial()
    extrator = ExtratorTFLite("mobilefacenet.tflite")
    banco = BancoUsuarios()
    hw = HardwareCatraca(simular=config.SIMULAR_HARDWARE)

    if not banco.usuarios_cadastrados():
        print("[AVISO] Nenhum usuario cadastrado ainda. Rode registro.py primeiro.")

    if os.name == "nt":
        cap = cv2.VideoCapture(config.CAMERA_INDEX, cv2.CAP_DSHOW)
    else:
        cap = cv2.VideoCapture(config.CAMERA_INDEX)
    cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)  # Reduz o lag (evita acumular frames antigos na fila)
    cap.set(cv2.CAP_PROP_FRAME_WIDTH, config.FRAME_WIDTH)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, config.FRAME_HEIGHT)

    print(f"[CATRACA] Sistema offline ativo ({hw.status_resumo()}). Pressione 'q' para encerrar.")

    try:
        while True:
            ok, frame = cap.read()
            if not ok:
                print("Falha ao ler a camera.")
                break

            # Leitura contínua do RFID MFRC522 direto na Raspberry Pi 5
            uid = hw.ler_rfid()
            if uid is not None:
                if uid in config.RFID_UIDS_OFFLINE:
                    hw.liberar_acesso("Visitante RFID", via="rfid")
                    msg_rfid, cor_rfid = "Bem-vindo, RFID!", (0, 255, 0)
                else:
                    hw.negar_acesso("Cartao invalido")
                    msg_rfid, cor_rfid = f"RFID invalido ({uid})", (0, 0, 255)

                for _ in range(45):
                    ok_f, f = cap.read()
                    if not ok_f:
                        break
                    cv2.putText(f, msg_rfid, (10, 30), cv2.FONT_HERSHEY_SIMPLEX, 0.8, cor_rfid, 2)
                    cv2.imshow("Catraca - Prototipo", f)
                    cv2.waitKey(1)

                for _ in range(5):
                    cap.read()
                continue

            rosto = detector.detectar_rosto_mais_proximo(frame)
            mensagem = ""

            if rosto is None:
                mensagem = "Aproxime o rosto ou o RFID da catraca."
            else:
                distancia = avaliar_distancia(rosto, modo="destravamento")
                qualidade = avaliar_qualidade(rosto, modo="destravamento")
                if distancia == "longe":
                    mensagem = "Aproxime-se um pouco mais (ou use o RFID)."
                elif distancia == "perto_demais":
                    mensagem = "Afaste-se um pouco (ou use o RFID)."
                elif qualidade != "ok":
                    mensagem = {
                        "virado": "Olhe de frente para a camera (ou use o RFID).",
                        "inclinado": "Mantenha a cabeca reta (ou use o RFID).",
                        "borrado": "Imagem borrada. Fique parado (ou use o RFID).",
                    }[qualidade]
                else:
                    embedding = extrator.extrair(frame, rosto.bbox, rosto.landmarks)
                    nome, similaridade = banco.buscar_mais_proximo(embedding)

                    if nome is not None and similaridade >= config.LIMIAR_SIMILARIDADE:
                        hw.liberar_acesso(nome, via="facial")

                        for _ in range(45):
                            ok_f, f = cap.read()
                            if not ok_f:
                                break
                            cv2.putText(f, f"Bem-vindo, {nome}!", (10, 30),
                                        cv2.FONT_HERSHEY_SIMPLEX, 0.8, (0, 255, 0), 2)
                            cv2.imshow("Catraca - Prototipo", f)
                            cv2.waitKey(1)

                        for _ in range(5):
                            cap.read()
                        continue
                    else:
                        mensagem = f"Rosto nao reconhecido ({similaridade:.2f}). Tente novamente ou use RFID."

            if rosto is not None:
                x1, y1, x2, y2 = rosto.bbox
                cv2.rectangle(frame, (x1, y1), (x2, y2), (255, 0, 0), 2)
            cv2.putText(frame, mensagem, (10, 30), cv2.FONT_HERSHEY_SIMPLEX,
                        0.6, (0, 0, 255), 2)
            cv2.imshow("Catraca - Prototipo", frame)

            if cv2.waitKey(1) & 0xFF == ord("q"):
                break
    finally:
        hw.fechar()
        cap.release()
        cv2.destroyAllWindows()
        detector.fechar()


if __name__ == "__main__":
    rodar_catraca()

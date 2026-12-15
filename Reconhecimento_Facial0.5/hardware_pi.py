"""
hardware_pi.py

Controle direto dos periféricos na Raspberry Pi 5 (sem Arduino):
  - Servo motor (catraca): via RPi.GPIO (rpi-lgpio/lgpio no chip RP1 da Pi 5, PWM 50 Hz)
  - Display LCD 16x2 I2C (PCF8574T, endereço 0x27): via RPLCD + smbus2
  - Leitor RFID/NFC MFRC522 (SPI0): via mfrc522 (com rpi-lgpio e pin_mode=GPIO.BCM)
    com suporte a cartões RFID físicos (UID) e celulares Android via NFC HCE (ISO-DEP)

Quando executado em PC/Windows (ou com simular=True), entra automaticamente
em modo simulação, exibindo as ações no terminal sem quebrar a execução.
"""
from __future__ import annotations

import threading
import time
import unicodedata

import config


def _limpar_ascii(texto: str, max_col: int = 16) -> str:
    limpo = unicodedata.normalize("NFKD", texto).encode("ascii", "ignore").decode()
    return limpo[:max_col]


def _uid_bytes_para_hex(uid_bytes: list[int] | tuple[int, ...]) -> str:
    """Converte bytes do MFRC522 (ex: [0xB7, 0x9F, 0x14, 0x15]) em 'B79F1415'."""
    # O MFRC522 retorna 4 bytes de UID + 1 byte BCC; usamos os 4 primeiros quando há 5.
    dados = uid_bytes[:4] if len(uid_bytes) >= 4 else uid_bytes
    return "".join(f"{int(b) & 0xFF:02X}" for b in dados)


class ControladorDisplayLCD:
    """Controla o display LCD 16x2 via I2C (PCF8574T) na Raspberry Pi 5."""

    def __init__(self, simular: bool = False):
        self.simular = simular
        self.ativo = False
        self._lcd = None
        self._lock = threading.Lock()
        self._timer_padrao: threading.Timer | None = None

        if not simular:
            try:
                from RPLCD.i2c import CharLCD  # type: ignore

                self._lcd = CharLCD(
                    i2c_expander=config.LCD_EXPANDER,
                    address=config.LCD_I2C_ENDERECO,
                    port=config.LCD_I2C_PORTA,
                    cols=config.LCD_COLUNAS,
                    rows=config.LCD_LINHAS,
                    charmap="A00",
                    auto_linebreaks=False,
                )
                self.ativo = True
                print(f"[LCD] Conectado em I2C bus {config.LCD_I2C_PORTA} (0x{config.LCD_I2C_ENDERECO:02X}).")
            except Exception as erro:
                print(f"[LCD] Modo simulado ({type(erro).__name__}: {erro}).")

        self.mostrar_padrao()

    def _cancelar_timer(self):
        if self._timer_padrao is not None:
            self._timer_padrao.cancel()
            self._timer_padrao = None

    def exibir(self, linha1: str, linha2: str = "", voltar_padrao_em: float | None = None):
        l1 = _limpar_ascii(linha1, config.LCD_COLUNAS)
        l2 = _limpar_ascii(linha2, config.LCD_COLUNAS)
        with self._lock:
            self._cancelar_timer()
            if self.ativo and self._lcd is not None:
                try:
                    self._lcd.clear()
                    self._lcd.cursor_pos = (0, 0)
                    self._lcd.write_string(l1)
                    if l2:
                        self._lcd.cursor_pos = (1, 0)
                        self._lcd.write_string(l2)
                except Exception as erro:
                    print(f"[LCD ERRO] Falha ao escrever no display: {erro}")
            else:
                print(f"[LCD SIM] {l1} | {l2}" if l2 else f"[LCD SIM] {l1}")

            if voltar_padrao_em and voltar_padrao_em > 0:
                self._timer_padrao = threading.Timer(voltar_padrao_em, self.mostrar_padrao)
                self._timer_padrao.daemon = True
                self._timer_padrao.start()

    def mostrar_padrao(self):
        self.exibir("Aproxime o", "cartao/rosto")

    def mostrar_boas_vindas(self, nome: str):
        self.exibir("Seja bem-vindo!", nome, voltar_padrao_em=config.LCD_TEMPO_MENSAGEM)

    def mostrar_negado(self, detalhe: str = "Tente novamente"):
        self.exibir("Acesso negado", detalhe, voltar_padrao_em=config.LCD_TEMPO_MENSAGEM)

    def fechar(self):
        with self._lock:
            self._cancelar_timer()
            if self.ativo and self._lcd is not None:
                try:
                    self._lcd.clear()
                    self._lcd.close(clear=True)
                except Exception:
                    pass
                self._lcd = None
                self.ativo = False


def _angulo_para_duty_cycle(angulo: float) -> float:
    """Converte ângulo (0°..180°) em duty cycle (%) para PWM 50 Hz (0,5 ms a 2,5 ms)."""
    limitado = max(0.0, min(180.0, float(angulo)))
    return 2.5 + (limitado / 180.0) * 10.0


class ControladorServo:
    """Controla o servo motor da catraca via RPi.GPIO (rpi-lgpio) na Raspberry Pi 5."""

    def __init__(self, simular: bool = False):
        self.simular = simular
        self.ativo = False
        self._gpio = None
        self._pwm = None
        self._fechado = False
        self._ocupado = threading.Lock()

        if not simular:
            try:
                import RPi.GPIO as GPIO  # type: ignore

                GPIO.setwarnings(False)
                GPIO.setmode(GPIO.BCM)
                GPIO.setup(config.GPIO_SERVO, GPIO.OUT)
                pwm = GPIO.PWM(config.GPIO_SERVO, config.SERVO_FREQUENCIA_HZ)
                pwm.start(0)
                self._gpio = GPIO
                self._pwm = pwm
                self.ativo = True
                self._mover(config.SERVO_ANGULO_FECHADO)
                print(
                    f"[SERVO] Conectado no GPIO {config.GPIO_SERVO} (BCM / pino físico 12) "
                    f"via RPi.GPIO ({config.SERVO_FREQUENCIA_HZ} Hz)."
                )
            except Exception as erro:
                print(f"[SERVO] Modo simulado ({type(erro).__name__}: {erro}).")

    def _mover(self, angulo: float):
        """Posiciona o servo no ângulo desejado e zera o pulso para evitar trepidação."""
        if not self.ativo or self._pwm is None:
            return
        self._pwm.ChangeDutyCycle(_angulo_para_duty_cycle(angulo))
        time.sleep(config.SERVO_TEMPO_MOVIMENTO)
        self._pwm.ChangeDutyCycle(0)

    def abrir_async(self, tempo_aberta: float | None = None):
        """Abre a catraca em thread separada e fecha após alguns segundos sem travar a câmera."""
        duracao = config.SERVO_TEMPO_ABERTO if tempo_aberta is None else tempo_aberta

        def _ciclo():
            if self._fechado or not self._ocupado.acquire(blocking=False):
                return
            try:
                if self.ativo and self._pwm is not None:
                    self._mover(config.SERVO_ANGULO_ABERTO)
                    time.sleep(max(0.0, duracao))
                    if not self._fechado:
                        self._mover(config.SERVO_ANGULO_FECHADO)
                else:
                    print(f"[SERVO SIM] Catraca ABERTA ({config.SERVO_ANGULO_ABERTO}°) por {duracao:.1f}s...")
                    time.sleep(max(0.0, duracao))
                    if not self._fechado:
                        print(f"[SERVO SIM] Catraca FECHADA ({config.SERVO_ANGULO_FECHADO}°).")
            except Exception as erro:
                print(f"[SERVO ERRO] Falha ao acionar servo: {erro}")
            finally:
                self._ocupado.release()

        t = threading.Thread(target=_ciclo, daemon=True)
        t.start()

    def fechar(self):
        self._fechado = True
        if self.ativo and self._pwm is not None:
            try:
                self._mover(config.SERVO_ANGULO_FECHADO)
                self._pwm.stop()
            except Exception:
                pass
            if self._gpio is not None:
                try:
                    self._gpio.cleanup(config.GPIO_SERVO)
                except Exception:
                    pass
        self._pwm = None
        self._gpio = None
        self.ativo = False


# Protocolo ISO-DEP (ISO 14443-4) compatível com CartaoAcessoNfc.kt (Android HCE)
_TAMANHO_PASSE_NFC = 16
_APDU_SELECIONAR_NFC = bytes([
    0x00, 0xA4, 0x04, 0x00, 0x08,
    0xF0, 0x50, 0x55, 0x43, 0x41, 0x43, 0x43, 0x02, 0x00,
])
_APDU_LER_PASSE_NFC = bytes([0x80, 0x10, 0x00, 0x00, _TAMANHO_PASSE_NFC])

# Endereços de registradores do chip MFRC522 (datasheet NXP)
_REG_COMMAND = 0x01
_REG_COMM_IRQ = 0x04
_REG_ERROR = 0x06
_REG_FIFO_DATA = 0x09
_REG_FIFO_LEVEL = 0x0A
_REG_CONTROL = 0x0C
_REG_BIT_FRAMING = 0x0D
_REG_T_RELOAD_H = 0x2C
_REG_T_RELOAD_L = 0x2D
_PCD_IDLE = 0x00
_PCD_TRANSCEIVE = 0x0C
_TAMANHO_FILA_MFRC522 = 64


def _calcular_crc_a(dados: bytes | list[int]) -> tuple[int, int]:
    """Calcula CRC_A (ISO/IEC 14443-3 Type A): retorna (crc_low, crc_high)."""
    crc = 0x6363
    for byte in dados:
        b = (int(byte) ^ (crc & 0xFF)) & 0xFF
        b = (b ^ ((b << 4) & 0xFF)) & 0xFF
        crc = ((crc >> 8) ^ (b << 8) ^ (b << 3) ^ (b >> 4)) & 0xFFFF
    return crc & 0xFF, (crc >> 8) & 0xFF


def _extrair_sak(resposta_select) -> int:
    """Normaliza o retorno de MFRC522_SelectTag (int ou lista/bytes) para o byte SAK."""
    if isinstance(resposta_select, (list, tuple, bytes, bytearray)):
        return int(resposta_select[0]) & 0xFF if resposta_select else 0
    return int(resposta_select or 0) & 0xFF


def _trocar_quadro_isodep(leitor, quadro: bytes, timeout_s: float = 0.25) -> bytes | None:
    """Envia um quadro ISO-DEP (com CRC_A) pelo MFRC522 e valida o CRC_A da resposta."""
    if not quadro or len(quadro) + 2 > _TAMANHO_FILA_MFRC522:
        return None
    crc_lo, crc_hi = _calcular_crc_a(quadro)
    envio = list(quadro) + [crc_lo, crc_hi]

    reload_h_orig = leitor.Read_MFRC522(_REG_T_RELOAD_H)
    reload_l_orig = leitor.Read_MFRC522(_REG_T_RELOAD_L)
    try:
        # Com prescaler padrão do mfrc522 (~0,5 ms/tick), 500 (0x01F4) ~= 250 ms para o Android HCE.
        leitor.Write_MFRC522(_REG_T_RELOAD_H, 0x01)
        leitor.Write_MFRC522(_REG_T_RELOAD_L, 0xF4)
        leitor.Write_MFRC522(_REG_COMMAND, _PCD_IDLE)
        leitor.Write_MFRC522(_REG_COMM_IRQ, 0x7F)
        leitor.Write_MFRC522(_REG_FIFO_LEVEL, 0x80)
        for byte in envio:
            leitor.Write_MFRC522(_REG_FIFO_DATA, byte)
        leitor.Write_MFRC522(_REG_BIT_FRAMING, 0x00)
        leitor.Write_MFRC522(_REG_COMMAND, _PCD_TRANSCEIVE)
        leitor.SetBitMask(_REG_BIT_FRAMING, 0x80)

        fim = time.monotonic() + timeout_s
        irq = 0
        while True:
            irq = leitor.Read_MFRC522(_REG_COMM_IRQ)
            if irq & 0x33:  # RxIRq, IdleIRq, ErrIRq ou TimerIRq
                break
            if time.monotonic() >= fim:
                break
            time.sleep(0.001)

        leitor.Write_MFRC522(_REG_COMMAND, _PCD_IDLE)
        recebidos = leitor.Read_MFRC522(_REG_FIFO_LEVEL)
        if (
            (irq & 0x20) == 0
            or (leitor.Read_MFRC522(_REG_ERROR) & 0x1F) != 0
            or (leitor.Read_MFRC522(_REG_CONTROL) & 0x07) != 0
            or recebidos < 3
            or recebidos > _TAMANHO_FILA_MFRC522
        ):
            return None

        dados = bytes(leitor.Read_MFRC522(_REG_FIFO_DATA) for _ in range(recebidos))
        payload = dados[:-2]
        if _calcular_crc_a(payload) != (dados[-2], dados[-1]):
            return None
        return payload
    finally:
        leitor.Write_MFRC522(_REG_COMMAND, _PCD_IDLE)
        leitor.Write_MFRC522(_REG_T_RELOAD_H, reload_h_orig)
        leitor.Write_MFRC522(_REG_T_RELOAD_L, reload_l_orig)


def _trocar_apdu_isodep(
    leitor,
    bloco: int,
    apdu: bytes,
    trocar_quadro=_trocar_quadro_isodep,
) -> bytes | None:
    """Envia um I-block ISO-DEP com APDU, tratando pedidos de espera WTX (0xF2)."""
    entrada = trocar_quadro(leitor, bytes([bloco]) + apdu)
    if entrada is None:
        return None

    for _ in range(4):
        if len(entrada) == 2 and entrada[0] == 0xF2:
            multiplicador = entrada[1] & 0x3F
            if multiplicador == 0 or multiplicador > 59:
                return None
            entrada = trocar_quadro(leitor, bytes([0xF2, multiplicador]))
            if entrada is None:
                return None
        else:
            break

    if not entrada or entrada[0] != bloco:
        return None
    return entrada[1:]


def _ler_passe_isodep(
    leitor,
    trocar_quadro=_trocar_quadro_isodep,
    dormir=time.sleep,
) -> str | None:
    """Executa RATS + SELECT AID + leitura do passe NFC (16 bytes -> 32 hex minúsculos)."""
    # RATS com FSDI=5 (64 bytes) e CID=0
    ats = trocar_quadro(leitor, b"\xE0\x50")
    if not ats or ats[0] != len(ats):
        return None
    if len(ats) >= 2:
        formato = ats[1]
        fsci = formato & 0x0F
        if fsci < 1 or fsci > 8:
            return None
        if formato & 0x20:
            posicao_tb = 2 + (1 if (formato & 0x10) else 0)
            if posicao_tb >= len(ats):
                return None
            sfgi = ats[posicao_tb] & 0x0F
            if sfgi > 8:
                return None
            # SFGT = (4096 / 13,56 MHz) * 2^SFGI
            atraso_ms = ((303 << sfgi) + 999) // 1000
            dormir(atraso_ms / 1000.0)

    resp_sel = _trocar_apdu_isodep(leitor, 0x02, _APDU_SELECIONAR_NFC, trocar_quadro=trocar_quadro)
    if resp_sel != b"\x90\x00":
        return None

    resp_passe = _trocar_apdu_isodep(leitor, 0x03, _APDU_LER_PASSE_NFC, trocar_quadro=trocar_quadro)
    if (
        resp_passe is None
        or len(resp_passe) != _TAMANHO_PASSE_NFC + 2
        or resp_passe[_TAMANHO_PASSE_NFC:] != b"\x90\x00"
    ):
        return None

    return resp_passe[:_TAMANHO_PASSE_NFC].hex()


class LeitorRFIDPi:
    """Leitura não bloqueante do MFRC522 (SPI0) na Pi 5: cartão RFID (UID) e celular NFC (HCE)."""

    def __init__(self, simular: bool = False):
        self.simular = simular
        self.ativo = False
        self._leitor = None
        self._ultima_credencial: tuple[str, str] | None = None
        self._ultimo_tempo: float = 0.0

        if not simular:
            try:
                import RPi.GPIO as GPIO  # type: ignore
                from mfrc522 import MFRC522  # type: ignore

                self._leitor = MFRC522(
                    bus=config.RFID_SPI_BUS,
                    device=config.RFID_SPI_DEVICE,
                    pin_mode=GPIO.BCM,
                    pin_rst=config.GPIO_RFID_RST,
                )
                self.ativo = True
                print(
                    f"[RFID/NFC] MFRC522 inicializado em SPI{config.RFID_SPI_BUS}.{config.RFID_SPI_DEVICE} "
                    f"(RST GPIO {config.GPIO_RFID_RST} BCM)."
                )
            except Exception as erro:
                print(f"[RFID/NFC] Modo simulado ({type(erro).__name__}: {erro}).")

    def _reiniciar_antena(self):
        """Encerra a sessão ISO-DEP mesmo se o celular for afastado antes da resposta."""
        if self._leitor is None:
            return
        try:
            self._leitor.AntennaOff()
            time.sleep(0.01)
            self._leitor.AntennaOn()
        except Exception:
            pass

    def _aplicar_cooldown(self, credencial: tuple[str, str]) -> tuple[str, str] | None:
        agora = time.monotonic()
        if (
            credencial == self._ultima_credencial
            and (agora - self._ultimo_tempo) < config.RFID_COOLDOWN_SEGUNDOS
        ):
            return None
        self._ultima_credencial = credencial
        self._ultimo_tempo = agora
        return credencial

    def ler_credencial(self) -> tuple[str, str] | None:
        """
        Verifica sem bloquear se há cartão RFID físico ou celular Android (NFC HCE).
        Retorna:
          - ('nfc', '<32 hex minúsculos>') para passe temporário emitido pelo app
          - ('rfid', '<UID hex maiúsculo>') para cartão RFID físico
          - None se nada válido foi lido no ciclo
        """
        if not self.ativo or self._leitor is None:
            return None
        try:
            status, _ = self._leitor.MFRC522_Request(self._leitor.PICC_REQIDL)
            if status != self._leitor.MI_OK:
                return None
            status, uid_bytes = self._leitor.MFRC522_Anticoll()
            if status != self._leitor.MI_OK or not uid_bytes:
                return None

            sak = 0
            if hasattr(self._leitor, "MFRC522_SelectTag"):
                sak = _extrair_sak(self._leitor.MFRC522_SelectTag(uid_bytes))

            # Bit 5 (0x20) do SAK indica suporte a ISO-DEP (ISO 14443-4 / Android HCE)
            if (sak & 0x20) != 0:
                passe = _ler_passe_isodep(self._leitor)
                self._reiniciar_antena()
                if not passe:
                    return None
                return self._aplicar_cooldown(("nfc", passe))

            uid = _uid_bytes_para_hex(uid_bytes)
            if hasattr(self._leitor, "MFRC522_StopCrypto1"):
                self._leitor.MFRC522_StopCrypto1()
            return self._aplicar_cooldown(("rfid", uid))
        except Exception as erro:
            print(f"[RFID/NFC ERRO] Falha na leitura SPI: {erro}")
            return None

    def ler_uid(self) -> str | None:
        """Compatibilidade: retorna o UID de um cartão RFID físico ou None."""
        credencial = self.ler_credencial()
        if credencial and credencial[0] == "rfid":
            return credencial[1]
        return None

    def fechar(self):
        if self._leitor is not None:
            spi = getattr(self._leitor, "spi", None)
            if spi is not None:
                try:
                    spi.close()
                except Exception:
                    pass
        self._leitor = None
        self.ativo = False


class HardwareCatraca:
    """Fachada unificada de Servo + Display LCD + RFID/NFC direto na Raspberry Pi 5."""

    def __init__(self, simular: bool = False):
        self.display = ControladorDisplayLCD(simular=simular)
        self.servo = ControladorServo(simular=simular)
        self.rfid = LeitorRFIDPi(simular=simular)

    @property
    def acionamento_fisico(self) -> bool:
        return self.servo.ativo

    def liberar_acesso(self, nome: str, via: str = "facial"):
        print(f"[CATRACA] Acesso liberado para '{nome}' via {via}.")
        self.display.mostrar_boas_vindas(nome)
        self.servo.abrir_async()

    def negar_acesso(self, detalhe: str = "Tente novamente"):
        print(f"[CATRACA] Acesso negado ({detalhe}).")
        self.display.mostrar_negado(detalhe)

    def ler_credencial(self) -> tuple[str, str] | None:
        return self.rfid.ler_credencial()

    def ler_rfid(self) -> str | None:
        return self.rfid.ler_uid()

    def status_resumo(self) -> str:
        partes = [
            f"Servo:{'ON' if self.servo.ativo else 'SIM'}",
            f"LCD:{'ON' if self.display.ativo else 'SIM'}",
            f"RFID:{'ON' if self.rfid.ativo else 'SIM'}",
        ]
        return " ".join(partes)

    def fechar(self):
        self.rfid.fechar()
        self.servo.fechar()
        self.display.fechar()

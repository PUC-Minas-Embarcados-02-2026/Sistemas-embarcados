"""
hardware_pi.py

Controle direto dos periféricos na Raspberry Pi 5 (sem Arduino):
  - Servo motor (catraca): via gpiozero + lgpio (compatível com chip RP1 da Pi 5)
  - Display LCD 16x2 I2C (PCF8574T, endereço 0x27): via RPLCD + smbus2
  - Leitor RFID MFRC522 (SPI0): via mfrc522 (usando rpi-lgpio na Pi 5)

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


class ControladorServo:
    """Controla o servo motor da catraca via gpiozero/lgpio na Raspberry Pi 5."""

    def __init__(self, simular: bool = False):
        self.simular = simular
        self.ativo = False
        self._servo = None
        self._ocupado = threading.Lock()

        if not simular:
            try:
                from gpiozero import AngularServo  # type: ignore

                pin_factory = None
                try:
                    from gpiozero.pins.lgpio import LGPIOFactory  # type: ignore

                    pin_factory = LGPIOFactory()
                except Exception:
                    pin_factory = None

                self._servo = AngularServo(
                    config.GPIO_SERVO,
                    min_angle=0,
                    max_angle=180,
                    min_pulse_width=0.0005,
                    max_pulse_width=0.0025,
                    pin_factory=pin_factory,
                )
                self._servo.angle = config.SERVO_ANGULO_FECHADO
                self.ativo = True
                print(f"[SERVO] Conectado no GPIO {config.GPIO_SERVO} (BCM).")
            except Exception as erro:
                print(f"[SERVO] Modo simulado ({type(erro).__name__}: {erro}).")

    def abrir_async(self, tempo_aberta: float | None = None):
        """Abre a catraca em thread separada para não travar a câmera."""
        duracao = config.SERVO_TEMPO_ABERTO if tempo_aberta is None else tempo_aberta

        def _ciclo():
            if not self._ocupado.acquire(blocking=False):
                return
            try:
                if self.ativo and self._servo is not None:
                    self._servo.angle = config.SERVO_ANGULO_ABERTO
                    time.sleep(duracao)
                    self._servo.angle = config.SERVO_ANGULO_FECHADO
                else:
                    print(f"[SERVO SIM] Catraca ABERTA ({config.SERVO_ANGULO_ABERTO}°) por {duracao:.1f}s...")
                    time.sleep(duracao)
                    print(f"[SERVO SIM] Catraca FECHADA ({config.SERVO_ANGULO_FECHADO}°).")
            except Exception as erro:
                print(f"[SERVO ERRO] Falha ao acionar servo: {erro}")
            finally:
                self._ocupado.release()

        t = threading.Thread(target=_ciclo, daemon=True)
        t.start()

    def fechar(self):
        if self.ativo and self._servo is not None:
            try:
                self._servo.angle = config.SERVO_ANGULO_FECHADO
                self._servo.close()
            except Exception:
                pass
            self._servo = None
            self.ativo = False


class LeitorRFIDPi:
    """Leitura não bloqueante do leitor MFRC522 ligado ao SPI0 da Raspberry Pi 5."""

    def __init__(self, simular: bool = False):
        self.simular = simular
        self.ativo = False
        self._leitor = None
        self._ultimo_uid: str | None = None
        self._ultimo_tempo: float = 0.0

        if not simular:
            try:
                from mfrc522 import MFRC522  # type: ignore

                self._leitor = MFRC522(
                    bus=config.RFID_SPI_BUS,
                    device=config.RFID_SPI_DEVICE,
                    pin_rst=config.GPIO_RFID_RST,
                )
                self.ativo = True
                print(
                    f"[RFID] MFRC522 inicializado em SPI{config.RFID_SPI_BUS}.{config.RFID_SPI_DEVICE} "
                    f"(RST GPIO {config.GPIO_RFID_RST})."
                )
            except Exception as erro:
                print(f"[RFID] Modo simulado ({type(erro).__name__}: {erro}).")

    def ler_uid(self) -> str | None:
        """
        Verifica se há um cartão aproximado sem bloquear o loop de vídeo.
        Retorna o UID em hex maiúsculo (ex: 'B79F1415') ou None.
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
            uid = _uid_bytes_para_hex(uid_bytes)
            agora = time.monotonic()
            if uid == self._ultimo_uid and (agora - self._ultimo_tempo) < config.RFID_COOLDOWN_SEGUNDOS:
                return None
            self._ultimo_uid = uid
            self._ultimo_tempo = agora
            return uid
        except Exception as erro:
            print(f"[RFID ERRO] Falha na leitura SPI: {erro}")
            return None

    def fechar(self):
        self._leitor = None
        self.ativo = False


class HardwareCatraca:
    """Fachada unificada de Servo + Display LCD + RFID direto na Raspberry Pi 5."""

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

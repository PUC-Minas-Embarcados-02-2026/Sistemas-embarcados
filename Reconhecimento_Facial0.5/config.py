"""
Configurações centrais do módulo de reconhecimento facial e hardware na Raspberry Pi 5.
Ajuste os limiares aqui conforme os testes com a câmera real da catraca.
"""
from pathlib import Path

# --- Distância da câmera (heurística pela distância entre os olhos) ---
# Distância entre os cantos externos dos olhos (landmarks 33 e 263) como fração
# da largura do frame. Mais estável que a bounding box, pois varia pouco com a pose.
# REGISTRO (fotos enviadas pelo app): faixa mais rigorosa.
REGISTRO_DIST_OLHOS_MIN = 0.10  # abaixo -> longe demais
REGISTRO_DIST_OLHOS_MAX = 0.36  # acima  -> perto demais
# DESTRAVAMENTO (webcam da catraca): faixa mais tolerante.
DESTRAVAMENTO_DIST_OLHOS_MIN = 0.09
DESTRAVAMENTO_DIST_OLHOS_MAX = 0.22

# --- Pose do rosto (desvio tolerado em relação ao rosto frontal) ---
# yaw: desvio da ponta do nariz em relação ao centro entre as bochechas (0 = frontal)
# pitch: desvio da posição vertical do nariz entre testa e queixo (0 = frontal)
PITCH_CENTRO = 0.54
REGISTRO_YAW_MAX = 0.08
REGISTRO_PITCH_MAX = 0.12
DESTRAVAMENTO_YAW_MAX = 0.14
DESTRAVAMENTO_PITCH_MAX = 0.20

# --- Nitidez (variância do Laplaciano no recorte do rosto, em 112x112) ---
REGISTRO_NITIDEZ_MIN = 60.0
DESTRAVAMENTO_NITIDEZ_MIN = 30.0

# --- Detecção de acessórios (checada apenas no registro) ---
# Óculos (inclusive de grau): intensidade de bordas (armação) sob os olhos e na ponte do nariz.
BORDAS_MAX_OLHOS = 0.35   # calibrado: sem óculos ~0.20, com óculos de grau ~0.50
# Máscara: variância de profundidade (z) dos landmarks da boca.
CONFIANCA_MIN_BOCA = 0.035  # calibrado: sem máscara ~0.045, com máscara ~0.025

# --- Câmera ---
CAMERA_INDEX = 0
FRAME_WIDTH = 640
FRAME_HEIGHT = 480

# --- Caminho do modelo MediaPipe Face Landmarker ---
# Baixar de: https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/latest/face_landmarker.task
MODELO_FACE_LANDMARKER = str(Path(__file__).parent / "face_landmarker.task")

# --- Hardware direto na Raspberry Pi 5 (Servo, LCD I2C e RFID/NFC SPI) ---
# Deixe False na Raspberry Pi 5 (em PC/Windows entra em modo simulado automaticamente).
SIMULAR_HARDWARE = False

# Servo motor da catraca via RPi.GPIO / rpi-lgpio (numeração BCM; GPIO 18 = pino físico 12, livre)
GPIO_SERVO = 18
SERVO_FREQUENCIA_HZ = 50
SERVO_ANGULO_FECHADO = 0
SERVO_ANGULO_ABERTO = 90
SERVO_TEMPO_ABERTO = 3.0
SERVO_TEMPO_MOVIMENTO = 0.5

# Display LCD 16x2 via I2C3 (PCF8574T; bus 3: GPIO 22 = SDA / pino 15, GPIO 23 = SCL / pino 16)
# Requer em /boot/firmware/config.txt na Pi 5: dtoverlay=i2c3-pi5,pins_22_23
LCD_I2C_PORTA = 3
LCD_I2C_ENDERECO = 0x27
LCD_EXPANDER = "PCF8574"
LCD_COLUNAS = 16
LCD_LINHAS = 2
LCD_TEMPO_MENSAGEM = 4.0

# Leitor RFID MFRC522 via SPI0 (CE0=GPIO8/pino24, SCK=GPIO11/pino23, MOSI=GPIO10/pino19, MISO=GPIO9/pino21)
RFID_SPI_BUS = 0
RFID_SPI_DEVICE = 0
GPIO_RFID_RST = 25          # pino físico 22
RFID_COOLDOWN_SEGUNDOS = 3.0

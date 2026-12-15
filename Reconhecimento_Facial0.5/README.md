# Módulo de Reconhecimento Facial (v0.5 + Firebase/ONNX + Raspberry Pi 5)

**Integração real com app/Firebase + qualidade v0.5 + hardware direto na Raspberry Pi 5 (sem Arduino):**
- Execute `baixar_modelo.py` (uma vez) para baixar o reconhecedor InsightFace ONNX (`w600k_mbf.onnx`).
- Execute `integracao_firebase.py` para validar fotos do app com os filtros da v0.5 (distância entre olhos, pose, nitidez e acessórios) e gerar embeddings no Firestore.
- Execute `catraca_firebase.py` para reconhecer pela webcam (com filtros de qualidade da v0.5) e controlar **diretamente na Raspberry Pi 5** o **display LCD 16x2 I2C** (PCF8574T) e o **leitor RFID/NFC MFRC522** (SPI0 — cartões RFID físicos por UID e celulares Android via NFC HCE / `passesNfc`).
- Veja também [ENTREGA_FACIAL.md](../ENTREGA_FACIAL.md) para o roteiro completo da integração com Firebase.

Protótipo do trabalho da disciplina de Sistemas Embarcados (catraca/totem com
Raspberry Pi 5). Este módulo cobre a parte de **reconhecimento facial** e
**controle direto dos periféricos**: registro (com checagem de qualidade e
acessórios) e destravamento da catraca (facial + RFID simultâneo).

## Estrutura

- `config.py` — limiares, caminhos e pinagem da Raspberry Pi 5 (LCD I2C e RFID/NFC SPI)
- `hardware_pi.py` — controle direto na Raspberry Pi 5: LCD 16x2 I2C (`RPLCD`/`smbus2`) e leitor MFRC522 (`mfrc522`/`spidev` em modo `GPIO.BCM`) para cartões RFID físicos e NFC HCE (ISO-DEP) do celular, com modo simulado automático no PC
- `face_utils.py` — detecção de rostos, distância (entre olhos), pose (`yaw`/`pitch`), nitidez (Laplaciano) e heurísticas de acessórios (óculos por bordas Sobel, máscara por variância de `z`) via MediaPipe Face Landmarker
- `facial_real.py` — motor unificado (MediaPipe + filtros da v0.5 + alinhamento ArcFace + InsightFace ONNX `w600k_mbf.onnx` 512d) usado na integração Firebase
- `banco_facial.py` — contrato Firestore para `usuarios`, `visitantes` (facial e cartão RFID), passes temporários `passesNfc` (NFC HCE) e registro transacional em `acessos`
- `integracao_firebase.py` — escuta fotos do app no Firestore, aplica os filtros de qualidade/acessórios e grava o embedding ONNX
- `catraca_firebase.py` — catraca integrada na Pi 5 (modo contínuo 24/7 headless): webcam + filtros v0.5 + ONNX + Firebase + LCD + RFID/NFC simultâneo, com reconexão automática de rede/câmera
- `instalar_dependencias_pi5.sh` — instala apenas as dependências necessárias na Raspberry Pi 5 (pacotes `apt`, `.venv`, drivers LCD/RFID, modelo ONNX e configuração SPI/I2C3)
- `instalar_servico_pi5.sh` — instala os dois serviços `systemd` (`catraca.service` e `integracao-facial.service`) para iniciar automaticamente no boot da Raspberry Pi 5, sem necessidade de login
- `baixar_modelo.py` — baixa e valida por SHA-256 o modelo `modelos/w600k_mbf.onnx`
- `requirements.txt` — dependências Python (versões pinadas) e instruções para os drivers da Pi 5
- `tests/test_integracao.py` — testes automatizados (Firebase, alinhamento, visitantes, RFID no Firestore, filtros v0.5, modo headless e hardware simulado)

## Pinagem padrão na Raspberry Pi 5 (`config.py`)

| Periférico | Interface | Pinos BCM (Físico) |
|---|---|---|
| **Servo motor (catraca)** | PWM 50 Hz (`RPi.GPIO`/`rpi-lgpio`) | `Sinal = GPIO 18` (pino 12), `VCC = 5V` (fonte externa recomendada), `GND` (pino 14 — comum com a fonte) |
| **Display LCD 16x2 (PCF8574T)** | I2C3 (`0x27`) | `VCC = 5V` (pino 4), `SDA = GPIO 22` (pino 15), `SCL = GPIO 23` (pino 16), `GND` (pino 9) |
| **Leitor RFID MFRC522** | SPI0 | `SDA/CE0 = GPIO 8` (pino 24), `SCK = GPIO 11` (pino 23), `MOSI = GPIO 10` (pino 19), `MISO = GPIO 9` (pino 21), `RST = GPIO 25` (pino 22), `3.3V` (pino 17) e `GND` (pino 20) |

*(Habilite I2C e SPI na Pi 5 com `sudo raspi-config` → Interface Options e adicione `dtoverlay=i2c3-pi5,pins_22_23` em `/boot/firmware/config.txt` para usar o I2C3 nos pinos 15/16, deixando os pinos 1–6 livres para a ventoinha.)*

## Como rodar (Raspberry Pi 5 + Firebase + ONNX)

Na **Raspberry Pi 5**, rode o script de instalação que configura SPI, I2C3 (pinos 15 e 16), pacotes mínimos de sistema, `.venv` e o modelo ONNX:

```bash
cd Reconhecimento_Facial0.5
chmod +x instalar_dependencias_pi5.sh
sudo ./instalar_dependencias_pi5.sh
```

Para testes em **PC/Windows** (modo simulado de hardware):

```bash
python -m venv .venv
source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install -r requirements.txt
python baixar_modelo.py
```

O arquivo `face_landmarker.task` (MediaPipe) já está nesta pasta e o `baixar_modelo.py`
baixa `modelos/w600k_mbf.onnx` (InsightFace `buffalo_sc`) com validação SHA-256.

Antes de rodar:
- Coloque a credencial Firebase Admin em `../database/firebase_credentials.json` (ou defina `GOOGLE_APPLICATION_CREDENTIALS`).
- Confira `CAMERA_INDEX` e a pinagem em `config.py`.

Terminal 1 — processar fotos enviadas pelo app (com filtros de qualidade e acessórios da v0.5):
```bash
python integracao_firebase.py
```

Terminal 2 — rodar a catraca integrada manualmente (para testes):
```bash
python catraca_firebase.py --camera 0 --sem-janela
```
*(No Linux sem monitor/login o modo headless é ativado automaticamente; use `--com-janela` no PC se quiser ver a janela OpenCV.)*

### Inicialização automática na Raspberry Pi 5 (sem login)

Na Raspberry Pi 5, dois serviços `systemd` rodam continuamente desde o boot, sem precisar fazer login:
- **`catraca.service`**: `catraca_firebase.py --sem-janela` (desbloqueio facial/RFID + LCD + Servo).
- **`integracao-facial.service`**: `integracao_firebase.py` (valida fotos enviadas pelo app no Firestore e gera os embeddings ONNX).

Para instalar e ativar ambos:

```bash
cd Reconhecimento_Facial0.5
chmod +x instalar_servico_pi5.sh
sudo ./instalar_servico_pi5.sh
```

Comandos úteis após instalar:
```bash
sudo systemctl status catraca integracao-facial   # verificar se ambos estão rodando
journalctl -u catraca -f                          # logs da catraca em tempo real
journalctl -u integracao-facial -f                # logs do processador de cadastros
sudo systemctl restart catraca integracao-facial  # reiniciar ambos
sudo systemctl stop catraca integracao-facial     # parar ambos
sudo systemctl disable catraca integracao-facial  # remover da inicialização automática
```

Rodar testes automatizados:
```bash
pip install pytest
python -m pytest tests -q
```

## Consistência do embedding (critérios de qualidade)

Distância, pose e nitidez alteram o embedding, então são exigidas antes de gerar
ou comparar embeddings:

| Critério | Como é medido | Registro | Destravamento |
|---|---|---|---|
| Distância | distância entre os olhos / largura do frame | 0.10 – 0.36 | 0.09 – 0.22 |
| Pose | yaw e pitch (0 = frontal) | yaw 0.08 / pitch 0.12 | yaw 0.14 / pitch 0.20 |
| Nitidez | variância do Laplaciano (recorte 112x112) | ≥ 60 | ≥ 30 |
| Acessórios | óculos e máscara | checado | não checado |

Os valores ficam em `config.py` (`REGISTRO_*` e `DESTRAVAMENTO_*`).

### Acessórios

- **Óculos (inclusive de grau):** bordas da armação sob os olhos e na ponte do
  nariz (`BORDAS_MAX_OLHOS`, calibrado: sem óculos ≈ 0.20, com óculos ≈ 0.50).
- **Máscara:** variância de `z` dos landmarks da boca (`CONFIANCA_MIN_BOCA`,
  calibrado: sem máscara ≈ 0.045, com máscara ≈ 0.025). Heurística frágil; pode
  variar com distância, pose e barba.

### Calibração

A tela do registro mostra `Bordas olhos`, `Boca`, `Dist.olhos`, `yaw`, `pitch` e
`nitidez` em tempo real. Meça com e sem o acessório, na posição correta, e
ajuste os limiares em `config.py`.

## O que falta para a versão final (próximos passos do trabalho)

1. **Calibrar `--limiar`, `--margem`**, as faixas de distância, pose, nitidez e os
   limiares de acessórios em `config.py` com testes reais na distância e câmera
   definitivas da catraca.
2. **Validar em bancada na Raspberry Pi 5** os ângulos do servo (`SERVO_ANGULO_FECHADO`/`ABERTO`),
   o endereço I2C do LCD (`i2cdetect -y 3`, padrão `0x27`) e a leitura do MFRC522 via SPI0.
3. Opcional, se sobrar tempo: treinar um classificador leve (MobileNetV2) para
   detecção de óculos/máscara em vez das heurísticas atuais.

Este módulo já unifica o **fluxo completo de software e hardware na Raspberry Pi 5**:
app mobile → Firestore → validação de qualidade/acessórios (v0.5) → embedding ONNX
(`w600k_mbf.onnx`) → matching em tempo real (`usuarios`, `visitantes` e `passesNfc`, facial/RFID/NFC) →
registro em `acessos` + acionamento direto de Servo, Display LCD I2C e RFID/NFC SPI.

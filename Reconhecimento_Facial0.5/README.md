# Módulo de Reconhecimento Facial (v0.5 + Firebase/ONNX + Raspberry Pi 5)

**Integração real com app/Firebase + qualidade v0.5 + hardware direto na Raspberry Pi 5 (sem Arduino):**
- Execute `baixar_modelo.py` (uma vez) para baixar o reconhecedor InsightFace ONNX (`w600k_mbf.onnx`).
- Execute `integracao_firebase.py` para validar fotos do app com os filtros da v0.5 (distância entre olhos, pose, nitidez e acessórios) e gerar embeddings no Firestore.
- Execute `catraca_firebase.py` para reconhecer pela webcam (com filtros de qualidade da v0.5) e controlar **diretamente na Raspberry Pi 5** o **servo motor** (GPIO/lgpio), o **display LCD 16x2 I2C** (PCF8574T) e o **leitor RFID MFRC522** (SPI0).
- Veja também [ENTREGA_FACIAL.md](../ENTREGA_FACIAL.md) para o roteiro completo da integração com Firebase.

Protótipo do trabalho da disciplina de Sistemas Embarcados (catraca/totem com
Raspberry Pi 5). Este módulo cobre a parte de **reconhecimento facial** e
**controle direto dos periféricos**: registro (com checagem de qualidade e
acessórios) e destravamento da catraca (facial + RFID simultâneo).

## Estrutura

- `config.py` — limiares, caminhos e pinagem da Raspberry Pi 5 (Servo, LCD I2C e RFID SPI)
- `hardware_pi.py` — controle direto na Raspberry Pi 5: Servo (`gpiozero`/`lgpio`), LCD 16x2 I2C (`RPLCD`/`smbus2`) e RFID MFRC522 (`mfrc522`/`spidev`), com modo simulado automático no PC
- `face_utils.py` — detecção de rostos, distância (entre olhos), pose (`yaw`/`pitch`), nitidez (Laplaciano) e heurísticas de acessórios (óculos por bordas Sobel, máscara por variância de `z`) via MediaPipe Face Landmarker
- `facial_real.py` — motor unificado (MediaPipe + filtros da v0.5 + alinhamento ArcFace + InsightFace ONNX `w600k_mbf.onnx` 512d) usado na integração Firebase
- `banco_facial.py` — contrato Firestore para `usuarios`, `visitantes` (facial e cartão RFID) e registro transacional em `acessos`
- `integracao_firebase.py` — escuta fotos do app no Firestore, aplica os filtros de qualidade/acessórios e grava o embedding ONNX
- `catraca_firebase.py` — catraca integrada na Pi 5: webcam + filtros v0.5 + ONNX + Firebase + Servo + LCD + RFID simultâneo
- `baixar_modelo.py` — baixa e valida por SHA-256 o modelo `modelos/w600k_mbf.onnx`
- `embedding.py` — `ExtratorTFLite` (`mobilefacenet.tflite`), usado nos scripts offline (`registro.py` / `destravamento.py`)
- `database.py` — banco local em JSON com embeddings cadastrados + matching por similaridade de cosseno (modo offline)
- `registro.py` / `destravamento.py` — fluxo offline via webcam + JSON local + hardware direto da Pi 5
- `requirements-integracao.txt` — dependências da integração Firebase/ONNX (e comando dos pacotes da Pi 5)
- `requirements.txt` — dependências gerais e guia completo de comandos
- `tests/test_integracao.py` — testes automatizados (Firebase, alinhamento, visitantes, RFID no Firestore, filtros v0.5 e hardware simulado)

## Pinagem padrão na Raspberry Pi 5 (`config.py`)

| Periférico | Interface | Pinos BCM (Físico) |
|---|---|---|
| **Servo motor** | PWM (`gpiozero`/`lgpio`) | `GPIO 18` (pino 12) + 5V externo + GND comum |
| **Display LCD 16x2 (PCF8574T)** | I2C1 (`0x27`) | `SDA = GPIO 2` (pino 3), `SCL = GPIO 3` (pino 5) |
| **Leitor RFID MFRC522** | SPI0 | `SDA/CE0 = GPIO 8` (pino 24), `SCK = GPIO 11` (pino 23), `MOSI = GPIO 10` (pino 19), `MISO = GPIO 9` (pino 21), `RST = GPIO 25` (pino 22), `3.3V` e `GND` |

*(Habilite I2C e SPI na Pi 5 com `sudo raspi-config` → Interface Options.)*

## Como rodar (Raspberry Pi 5 + Firebase + ONNX)

```bash
python -m venv .venv
source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install -r requirements-integracao.txt
python baixar_modelo.py
```

Na **Raspberry Pi 5**, instale também os drivers de hardware:
```bash
sudo apt install -y python3-lgpio python3-smbus i2c-tools
pip install gpiozero rpi-lgpio RPLCD smbus2 mfrc522 spidev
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

Terminal 2 — rodar a catraca integrada (facial + Servo + LCD + RFID):
```bash
python catraca_firebase.py --camera 0
# Em modo headless (sem monitor ligado na Pi 5):
python catraca_firebase.py --camera 0 --sem-janela
```
Pressione `q` (ou `Ctrl+C` no modo headless) para encerrar.

Rodar testes automatizados:
```bash
pip install pytest
python -m pytest tests -q
```

### Modo offline (webcam + JSON local + TFLite — opcional)

Para testar localmente sem Firebase usando `mobilefacenet.tflite` (requer `tflite-runtime` ou `tensorflow`):

```bash
python registro.py "joao"     # pressione 'c' para capturar 5 frames válidos e salvar a média
python destravamento.py       # reconhecimento offline + hardware direto da Pi 5
python database.py listar     # gerenciar cadastros locais (listar / remover "joao" / limpar)
```

## Consistência do embedding (critérios de qualidade)

Distância, pose e nitidez alteram o embedding, então são exigidas antes de gerar
ou comparar embeddings:

| Critério | Como é medido | Registro | Destravamento |
|---|---|---|---|
| Distância | distância entre os olhos / largura do frame | 0.10 – 0.20 | 0.09 – 0.22 |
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
   o endereço I2C do LCD (`i2cdetect -y 1`, padrão `0x27`) e a leitura do MFRC522 via SPI0.
3. Opcional, se sobrar tempo: treinar um classificador leve (MobileNetV2) para
   detecção de óculos/máscara em vez das heurísticas atuais.

Este módulo já unifica o **fluxo completo de software e hardware na Raspberry Pi 5**:
app mobile → Firestore → validação de qualidade/acessórios (v0.5) → embedding ONNX
(`w600k_mbf.onnx`) → matching em tempo real (`usuarios` e `visitantes`, facial e RFID) →
registro em `acessos` + acionamento direto de Servo, Display LCD I2C e RFID SPI.

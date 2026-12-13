# Módulo de Reconhecimento Facial (v0.5 + Integração Firebase/ONNX)

**Integração real com app/Firebase + qualidade v0.5 + Arduino (LCD/RFID):**
- Execute `baixar_modelo.py` (uma vez) para baixar o reconhecedor InsightFace ONNX (`w600k_mbf.onnx`).
- Execute `integracao_firebase.py` para validar fotos do app com os filtros da v0.5 (distância entre olhos, pose, nitidez e acessórios) e gerar embeddings no Firestore.
- Execute `catraca_firebase.py` para reconhecer pela webcam (com filtros de qualidade da v0.5) e integrar com o Arduino via Serial (Display LCD + leitura contínua de RFID).
- Veja também [ENTREGA_FACIAL.md](../ENTREGA_FACIAL.md) para o roteiro completo da integração com Firebase.

Protótipo do trabalho da disciplina de Sistemas Embarcados (catraca/totem com
Raspberry Pi). Este módulo cobre a parte de **reconhecimento facial** descrita
nos documentos do projeto: registro (com checagem de qualidade e acessórios) e
destravamento da catraca (com RFID simultâneo via Arduino).

## Estrutura

- `config.py` — limiares e caminhos (já calibrados com a webcam do desenvolvedor; recalibrar no hardware final)
- `face_utils.py` — detecção de rostos, distância (entre olhos), pose (`yaw`/`pitch`), nitidez (Laplaciano) e heurísticas de acessórios (óculos por bordas Sobel, máscara por variância de `z`) via MediaPipe Face Landmarker
- `facial_real.py` — motor unificado (MediaPipe + filtros da v0.5 + alinhamento ArcFace + InsightFace ONNX `w600k_mbf.onnx` 512d) usado na integração Firebase
- `banco_facial.py` — contrato Firestore para `usuarios`, `visitantes` e registro transacional em `acessos`
- `integracao_firebase.py` — escuta fotos do app no Firestore, aplica os filtros de qualidade/acessórios e grava o embedding ONNX
- `catraca_firebase.py` — catraca integrada: webcam + filtros v0.5 + ONNX + Firebase + Arduino Serial (LCD + RFID simultâneo)
- `baixar_modelo.py` — baixa e valida por SHA-256 o modelo `modelos/w600k_mbf.onnx`
- `embedding.py` — `ExtratorTFLite` (`mobilefacenet.tflite`), usado nos scripts offline (`registro.py` / `destravamento.py`)
- `database.py` — banco local em JSON com embeddings cadastrados + matching por similaridade de cosseno (modo offline)
- `registro.py` / `destravamento.py` — fluxo offline via webcam + JSON local + Arduino
- `requirements-integracao.txt` — dependências da integração Firebase/ONNX + `pyserial`
- `requirements.txt` — dependências do modo offline (TFLite) e guia de comandos
- `tests/test_integracao.py` — testes automatizados (Firebase, alinhamento, visitantes, filtros de qualidade v0.5 e serial do Arduino)

## Como rodar (Integração Firebase + ONNX + Arduino)

```bash
python -m venv .venv
source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install -r requirements-integracao.txt
python baixar_modelo.py
```

O arquivo `face_landmarker.task` (MediaPipe) já está nesta pasta e o `baixar_modelo.py`
baixa `modelos/w600k_mbf.onnx` (InsightFace `buffalo_sc`) com validação SHA-256.

Antes de rodar:
- Coloque a credencial Firebase Admin em `../database/firebase_credentials.json` (ou defina `GOOGLE_APPLICATION_CREDENTIALS`).
- Ajuste em `config.py` (ou via CLI): `CAMERA_INDEX` e `PORTA_ARDUINO` (ex: `COM3`, `/dev/ttyACM0`; `None` desativa o Arduino).

Terminal 1 — processar fotos enviadas pelo app (com filtros de qualidade e acessórios da v0.5):
```bash
python integracao_firebase.py
```

Terminal 2 — rodar a catraca integrada (facial + LCD + RFID simultâneo):
```bash
python catraca_firebase.py --camera 0
# Com Arduino conectado:
python catraca_firebase.py --camera 0 --porta-arduino COM3
```
Pressione `q` para encerrar.

Rodar testes automatizados:
```bash
pip install pytest
python -m pytest tests -q
```

### Modo offline (webcam + JSON local + TFLite — opcional)

Para testar localmente sem Firebase usando `mobilefacenet.tflite` (requer `tflite-runtime` ou `tensorflow`):

```bash
python registro.py "joao"     # pressione 'c' para capturar 5 frames válidos e salvar a média
python destravamento.py       # reconhecimento offline + Arduino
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
2. **Trocar o acionamento simulado do servo** pelo controle real de GPIO no
   Raspberry Pi (`gpiozero`/`RPi.GPIO`) ou comando serial dedicado ao Arduino.
3. **Validar a integração completa em hardware físico** (Raspberry Pi + webcam +
   Arduino com LCD/RFID + app mobile no Firebase).
4. Opcional, se sobrar tempo: treinar um classificador leve (MobileNetV2) para
   detecção de óculos/máscara em vez das heurísticas atuais.

Este módulo já unifica o **fluxo completo de software**: app mobile → Firestore →
validação de qualidade/acessórios (v0.5) → embedding ONNX (`w600k_mbf.onnx`) →
matching em tempo real (`usuarios` e `visitantes`) → registro transacional em
`acessos` + display LCD e RFID simultâneo via Arduino.

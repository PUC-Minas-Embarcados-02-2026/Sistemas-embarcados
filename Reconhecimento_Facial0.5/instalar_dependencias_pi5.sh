#!/usr/bin/env bash
# Instala APENAS as dependências necessárias na Raspberry Pi 5 para rodar:
#   - catraca_firebase.py    (Webcam + MediaPipe + ONNX + Firebase + LCD I2C3 + RFID/NFC SPI0)
#   - integracao_firebase.py (Validação de fotos do app + embedding ONNX + Firebase)
#
# Compatível com Raspberry Pi OS Bookworm (Python 3.11) e Trixie (Python 3.13):
# quando o Python do sistema não for 3.11/3.12, baixa automaticamente um Python 3.12
# pré-compilado via uv para a .venv (exigido por numpy==1.26.4 e mediapipe==0.10.18).
#
# Sem dependências de servo motor (gpiozero), testes (pytest) ou API auxiliar (flask/pyserial).
#
# Uso na Raspberry Pi 5:
#   cd Reconhecimento_Facial0.5
#   chmod +x instalar_dependencias_pi5.sh
#   sudo ./instalar_dependencias_pi5.sh

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Execute com sudo: sudo ./instalar_dependencias_pi5.sh"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
USUARIO="${SUDO_USER:-pi}"
USER_HOME="$(getent passwd "${USUARIO}" | cut -d: -f6)"
VENV_DIR="${SCRIPT_DIR}/.venv"
PRECISA_REBOOT=0

if ! id "${USUARIO}" >/dev/null 2>&1 || [[ -z "${USER_HOME}" ]]; then
  echo "Erro: usuário '${USUARIO}' não encontrado."
  exit 1
fi

executar_como_usuario() {
  sudo -u "${USUARIO}" -H "$@"
}

echo "================================================================="
echo " Instalação mínima de dependências — Raspberry Pi 5 (PUC Access)"
echo "================================================================="
echo " Usuário : ${USUARIO}"
echo " Pasta   : ${SCRIPT_DIR}"
echo ""

# 1) Verificação de arquitetura (64-bit obrigatório) e versão do Python
ARQ="$(uname -m)"
BITS="$(python3 -c 'import struct; print(struct.calcsize("P") * 8)')"
PY_VER="$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
echo "[1/6] Sistema: ${ARQ} (${BITS}-bit) | Python do sistema: ${PY_VER}"

if [[ "${ARQ}" != "aarch64" || "${BITS}" != "64" ]]; then
  echo "[ERRO] Este projeto exige Raspberry Pi OS 64-bit (aarch64)."
  echo "       Detectado: ${ARQ} (${BITS}-bit). Reinstale o sistema em versão 64-bit."
  exit 1
fi

USAR_PYTHON_SISTEMA=0
if [[ "${PY_VER}" == "3.11" || "${PY_VER}" == "3.12" ]]; then
  USAR_PYTHON_SISTEMA=1
else
  echo "  Python ${PY_VER} detectado (ex.: Raspberry Pi OS Trixie)."
  echo "  numpy==1.26.4 e mediapipe==0.10.18 exigem Python 3.11 ou 3.12."
  echo "  O script criará a .venv automaticamente com Python 3.12 via uv."
fi

# 2) Pacotes mínimos de sistema via apt
echo "[2/6] Instalando pacotes mínimos de sistema via apt..."
apt-get update
if [[ "${USAR_PYTHON_SISTEMA}" -eq 1 ]]; then
  apt-get install -y --no-install-recommends \
    python3-venv \
    python3-lgpio \
    python3-rpi-lgpio \
    python3-spidev \
    i2c-tools \
    libgl1 \
    libglib2.0-0
else
  # Em Python 3.13+, os pacotes python3-lgpio/spidev do apt são compilados para 3.13,
  # então instalamos apenas o mínimo para compilar lgpio e spidev dentro da .venv 3.12.
  apt-get install -y --no-install-recommends \
    curl \
    ca-certificates \
    build-essential \
    swig \
    liblgpio-dev \
    i2c-tools \
    libgl1 \
    libglib2.0-0
fi

# 3) Habilitar SPI0 (MFRC522) e I2C3 nos pinos 15/16 (LCD 16x2, deixando pinos 1-6 livres para a fan)
echo "[3/6] Configurando interfaces SPI0 e I2C3 (pinos 15 e 16)..."
CONFIG_TXT=""
if [[ -f /boot/firmware/config.txt ]]; then
  CONFIG_TXT="/boot/firmware/config.txt"
elif [[ -f /boot/config.txt ]]; then
  CONFIG_TXT="/boot/config.txt"
fi

garantir_linha_config() {
  local linha="$1"
  local chave="${linha%%=*}"
  if grep -Eq "^[[:space:]]*${linha}([[:space:]]*#.*)?$" "${CONFIG_TXT}"; then
    return 0
  fi
  if [[ "${chave}" == "dtparam" ]] && grep -Eq "^[[:space:]]*#?[[:space:]]*${linha%=*}=.*$" "${CONFIG_TXT}"; then
    sed -i -E "s|^[[:space:]]*#?[[:space:]]*${linha%=*}=.*$|${linha}|" "${CONFIG_TXT}"
  else
    echo "${linha}" >> "${CONFIG_TXT}"
  fi
  PRECISA_REBOOT=1
}

if [[ -n "${CONFIG_TXT}" ]]; then
  garantir_linha_config "dtparam=spi=on"
  garantir_linha_config "dtparam=i2c_arm=on"
  garantir_linha_config "dtoverlay=i2c3-pi5,pins_22_23"
  echo "  Configuração verificada em ${CONFIG_TXT}."
else
  echo "[AVISO] Arquivo config.txt não encontrado; habilite SPI, I2C e dtoverlay=i2c3-pi5,pins_22_23 manualmente."
fi

if [[ ! -f /etc/modules-load.d/i2c-dev.conf ]] || ! grep -qx "i2c-dev" /etc/modules-load.d/i2c-dev.conf; then
  echo "i2c-dev" > /etc/modules-load.d/i2c-dev.conf
fi
modprobe i2c-dev 2>/dev/null || true

# Permissões de hardware para o usuário (câmera, GPIO, I2C, SPI)
for grupo in video gpio i2c spi dialout; do
  if getent group "${grupo}" >/dev/null 2>&1; then
    usermod -aG "${grupo}" "${USUARIO}"
  fi
done

# 4) Criar (ou recriar se incompatível) o ambiente virtual .venv com Python 3.11/3.12
echo "[4/6] Preparando ambiente virtual (.venv)..."
if [[ -x "${VENV_DIR}/bin/python" ]]; then
  VENV_PY_VER="$("${VENV_DIR}/bin/python" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")' 2>/dev/null || echo "")"
  if [[ "${VENV_PY_VER}" != "3.11" && "${VENV_PY_VER}" != "3.12" ]]; then
    echo "  Removendo .venv anterior incompatível (Python ${VENV_PY_VER:-desconhecido})..."
    rm -rf "${VENV_DIR}"
  fi
fi

if [[ "${USAR_PYTHON_SISTEMA}" -eq 1 ]]; then
  if [[ ! -d "${VENV_DIR}" ]]; then
    executar_como_usuario python3 -m venv --system-site-packages "${VENV_DIR}"
  elif [[ -f "${VENV_DIR}/pyvenv.cfg" ]]; then
    sed -i -E 's/^include-system-site-packages[[:space:]]*=[[:space:]]*false$/include-system-site-packages = true/' "${VENV_DIR}/pyvenv.cfg"
  fi
else
  UV_BIN=""
  for candidato in "${USER_HOME}/.local/bin/uv" "${USER_HOME}/.cargo/bin/uv" "$(command -v uv 2>/dev/null || true)"; do
    if [[ -n "${candidato}" && -x "${candidato}" ]]; then
      UV_BIN="${candidato}"
      break
    fi
  done

  if [[ -z "${UV_BIN}" ]]; then
    echo "  Instalando uv para obter Python 3.12 pré-compilado..."
    executar_como_usuario bash -c 'curl -LsSf https://astral.sh/uv/install.sh | sh'
    UV_BIN="${USER_HOME}/.local/bin/uv"
  fi

  if [[ ! -x "${UV_BIN}" ]]; then
    echo "[ERRO] Não foi possível localizar o binário uv após instalação."
    exit 1
  fi

  executar_como_usuario "${UV_BIN}" python install 3.12
  if [[ ! -d "${VENV_DIR}" ]]; then
    executar_como_usuario "${UV_BIN}" venv --python 3.12 --seed "${VENV_DIR}"
  fi
fi

VENV_PY="${VENV_DIR}/bin/python"
VENV_PIP="${VENV_DIR}/bin/pip"

echo "[5/6] Instalando dependências Python (facial + Firebase + LCD + RFID)..."
executar_como_usuario "${VENV_PIP}" install --no-cache-dir --upgrade pip
executar_como_usuario "${VENV_PIP}" install --no-cache-dir -r "${SCRIPT_DIR}/requirements.txt"
executar_como_usuario "${VENV_PIP}" install --no-cache-dir RPLCD smbus2

if [[ "${USAR_PYTHON_SISTEMA}" -eq 0 ]]; then
  executar_como_usuario "${VENV_PIP}" install --no-cache-dir setuptools wheel
  executar_como_usuario "${VENV_PIP}" install --no-cache-dir lgpio rpi-lgpio spidev
fi

# Instala mfrc522 sem puxar o RPi.GPIO legado (incompatível com o chip RP1 da Pi 5),
# garantindo uso do rpi-lgpio.
executar_como_usuario "${VENV_PIP}" uninstall -y RPi.GPIO >/dev/null 2>&1 || true
executar_como_usuario "${VENV_PIP}" install --no-cache-dir --no-deps mfrc522

# 6) Baixar modelo ONNX (se ainda não estiver presente) e validar imports
echo "[6/6] Verificando modelo ONNX e validando importações..."
if [[ ! -f "${SCRIPT_DIR}/modelos/w600k_mbf.onnx" ]]; then
  executar_como_usuario "${VENV_PY}" "${SCRIPT_DIR}/baixar_modelo.py"
else
  echo "  Modelo ONNX já presente em ${SCRIPT_DIR}/modelos/w600k_mbf.onnx."
fi

executar_como_usuario "${VENV_PY}" -c "
import sys
import cv2, numpy, mediapipe, onnxruntime, firebase_admin
from google.cloud import firestore
from RPLCD.i2c import CharLCD
import smbus2, spidev, RPi.GPIO, mfrc522
assert 'lgpio' in sys.modules, 'RPi.GPIO legado detectado em vez de rpi-lgpio!'
print(f'  OK! Python {sys.version.split()[0]} + todas as dependências validadas (rpi-lgpio ativo).')
"

echo ""
echo "================================================================="
echo " Instalação concluída!"
echo "================================================================="
if [[ ! -f "${REPO_DIR}/database/firebase_credentials.json" ]]; then
  echo "[AVISO] Coloque a credencial Firebase em:"
  echo "        ${REPO_DIR}/database/firebase_credentials.json"
fi
if [[ "${PRECISA_REBOOT}" -eq 1 ]]; then
  echo "[IMPORTANTE] Reinicie a Raspberry Pi 5 para ativar SPI0 e I2C3 (pinos 15/16):"
  echo "             sudo reboot"
  echo ""
fi
echo "Próximos passos após reiniciar:"
echo "  1) Confirmar LCD no I2C3 : i2cdetect -y 3   (esperado: 0x27)"
echo "  2) Testar manualmente    : ${VENV_PY} ${SCRIPT_DIR}/catraca_firebase.py --camera 0 --sem-janela"
echo "  3) Ativar no boot (24/7) : sudo ${SCRIPT_DIR}/instalar_servico_pi5.sh"
echo "================================================================="

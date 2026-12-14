#!/usr/bin/env bash
# Instala APENAS as dependências necessárias na Raspberry Pi 5 para rodar:
#   - catraca_firebase.py    (Webcam + MediaPipe + ONNX + Firebase + LCD I2C3 + RFID/NFC SPI0)
#   - integracao_firebase.py (Validação de fotos do app + embedding ONNX + Firebase)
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
VENV_DIR="${SCRIPT_DIR}/.venv"
PRECISA_REBOOT=0

if ! id "${USUARIO}" >/dev/null 2>&1; then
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

# 1) Verificação básica de arquitetura e Python
ARQ="$(uname -m)"
if [[ "${ARQ}" != "aarch64" ]]; then
  echo "[AVISO] Arquitetura detectada: ${ARQ}. MediaPipe e ONNX Runtime exigem Raspberry Pi OS 64-bit (aarch64)."
fi

PY_VER="$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
echo "[1/6] Python do sistema: ${PY_VER} (${ARQ})"
if [[ "${PY_VER}" != "3.11" && "${PY_VER}" != "3.12" ]]; then
  echo "[AVISO] As versões pinadas em requirements.txt foram validadas em Python 3.11/3.12."
fi

# 2) Pacotes mínimos de sistema via apt (apenas o necessário para Pi 5 + LCD + RFID + OpenCV/MediaPipe)
echo "[2/6] Instalando pacotes mínimos de sistema via apt..."
apt-get update
apt-get install -y --no-install-recommends \
  python3-venv \
  python3-lgpio \
  python3-rpi-lgpio \
  python3-spidev \
  i2c-tools \
  libgl1 \
  libglib2.0-0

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
for grupo in video gpio i2c spi; do
  if getent group "${grupo}" >/dev/null 2>&1; then
    usermod -aG "${grupo}" "${USUARIO}"
  fi
done

# 4) Criar ambiente virtual com acesso aos drivers nativos da Pi 5 (python3-rpi-lgpio / python3-spidev)
echo "[4/6] Preparando ambiente virtual (.venv)..."
if [[ ! -d "${VENV_DIR}" ]]; then
  executar_como_usuario python3 -m venv --system-site-packages "${VENV_DIR}"
elif [[ -f "${VENV_DIR}/pyvenv.cfg" ]]; then
  sed -i -E 's/^include-system-site-packages[[:space:]]*=[[:space:]]*false$/include-system-site-packages = true/' "${VENV_DIR}/pyvenv.cfg"
fi

VENV_PY="${VENV_DIR}/bin/python"
VENV_PIP="${VENV_DIR}/bin/pip"

echo "[5/6] Instalando dependências Python (facial + Firebase + LCD + RFID)..."
executar_como_usuario "${VENV_PIP}" install --no-cache-dir --upgrade pip
executar_como_usuario "${VENV_PIP}" install --no-cache-dir -r "${SCRIPT_DIR}/requirements.txt"
executar_como_usuario "${VENV_PIP}" install --no-cache-dir RPLCD smbus2

# Instala mfrc522 sem puxar o RPi.GPIO legado (incompatível com o chip RP1 da Pi 5),
# garantindo uso do python3-rpi-lgpio e python3-spidev do sistema.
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
import cv2, numpy, mediapipe, onnxruntime, firebase_admin
from google.cloud import firestore
from RPLCD.i2c import CharLCD
import smbus2, spidev, RPi.GPIO, mfrc522
print('  Todas as dependências Python foram importadas com sucesso!')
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

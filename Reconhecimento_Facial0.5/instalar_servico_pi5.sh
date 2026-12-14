#!/usr/bin/env bash
# Instala e ativa os dois serviços systemd na Raspberry Pi 5:
#   1) catraca.service           -> catraca_firebase.py --sem-janela (desbloqueio facial/RFID + LCD + Servo)
#   2) integracao-facial.service -> integracao_firebase.py (valida fotos enviadas pelo app no Firestore)
#
# Ambos iniciam automaticamente no boot da Raspberry Pi 5, sem necessidade de fazer login.
#
# Uso na Raspberry Pi 5:
#   chmod +x instalar_servico_pi5.sh
#   sudo ./instalar_servico_pi5.sh
#
# Opções:
#   sudo ./instalar_servico_pi5.sh --camera 0 --limiar 0.60 --margem 0.08 --python /caminho/venv/bin/python

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Execute com sudo: sudo ./instalar_servico_pi5.sh"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
USUARIO="${SUDO_USER:-pi}"
CAMERA_IDX="0"
LIMIAR="0.60"
MARGEM="0.08"
PYTHON_BIN=""
SERVICO_CATRACA="catraca"
SERVICO_INTEGRACAO="integracao-facial"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --camera)  CAMERA_IDX="$2"; shift 2 ;;
    --limiar)  LIMIAR="$2"; shift 2 ;;
    --margem)  MARGEM="$2"; shift 2 ;;
    --python)  PYTHON_BIN="$2"; shift 2 ;;
    --usuario) USUARIO="$2"; shift 2 ;;
    *)
      echo "Argumento desconhecido: $1"
      exit 1
      ;;
  esac
done

if ! id "${USUARIO}" >/dev/null 2>&1; then
  echo "Usuário '${USUARIO}' não encontrado. Informe com --usuario <nome>."
  exit 1
fi

# Detecta automaticamente o Python do ambiente virtual (.venv) ou do sistema
if [[ -z "${PYTHON_BIN}" ]]; then
  if [[ -x "${SCRIPT_DIR}/.venv/bin/python" ]]; then
    PYTHON_BIN="${SCRIPT_DIR}/.venv/bin/python"
  elif [[ -x "${REPO_DIR}/.venv/bin/python" ]]; then
    PYTHON_BIN="${REPO_DIR}/.venv/bin/python"
  else
    PYTHON_BIN="$(command -v python3)"
  fi
fi

if [[ ! -x "${PYTHON_BIN}" ]]; then
  echo "Python executável não encontrado em: ${PYTHON_BIN}"
  exit 1
fi

if [[ ! -f "${SCRIPT_DIR}/modelos/w600k_mbf.onnx" ]]; then
  echo "[AVISO] Modelo ONNX ainda não baixado (${SCRIPT_DIR}/modelos/w600k_mbf.onnx)."
  echo "        Execute antes de iniciar: ${PYTHON_BIN} ${SCRIPT_DIR}/baixar_modelo.py"
fi

if [[ ! -f "${REPO_DIR}/database/firebase_credentials.json" ]]; then
  echo "[AVISO] Credencial Firebase ausente em ${REPO_DIR}/database/firebase_credentials.json."
fi

# Garante permissões de hardware (câmera, GPIO, I2C, SPI) para o usuário do serviço
GRUPOS_ATIVOS=()
for grupo in video gpio i2c spi; do
  if getent group "${grupo}" >/dev/null 2>&1; then
    usermod -aG "${grupo}" "${USUARIO}"
    GRUPOS_ATIVOS+=("${grupo}")
  fi
done
GRUPOS_STR="${GRUPOS_ATIVOS[*]:-}"

cat > "/etc/systemd/system/${SERVICO_CATRACA}.service" <<EOF
[Unit]
Description=Catraca Facial/RFID - Raspberry Pi 5 (PUC Access)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${USUARIO}
${GRUPOS_STR:+SupplementaryGroups=${GRUPOS_STR}}
WorkingDirectory=${SCRIPT_DIR}
Environment=PYTHONUNBUFFERED=1
ExecStart=${PYTHON_BIN} ${SCRIPT_DIR}/catraca_firebase.py --sem-janela --camera ${CAMERA_IDX} --limiar ${LIMIAR} --margem ${MARGEM}
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

cat > "/etc/systemd/system/${SERVICO_INTEGRACAO}.service" <<EOF
[Unit]
Description=Processador de Cadastros Faciais Firebase - Raspberry Pi 5 (PUC Access)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${USUARIO}
WorkingDirectory=${SCRIPT_DIR}
Environment=PYTHONUNBUFFERED=1
ExecStart=${PYTHON_BIN} ${SCRIPT_DIR}/integracao_firebase.py
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable "${SERVICO_CATRACA}.service" "${SERVICO_INTEGRACAO}.service"
systemctl restart "${SERVICO_CATRACA}.service" "${SERVICO_INTEGRACAO}.service"

echo ""
echo "================================================================="
echo " Serviços ativados no boot da Raspberry Pi 5 (sem login):"
echo "   - ${SERVICO_CATRACA}.service"
echo "   - ${SERVICO_INTEGRACAO}.service"
echo "================================================================="
echo " Usuário : ${USUARIO}"
echo " Python  : ${PYTHON_BIN}"
echo " Pasta   : ${SCRIPT_DIR}"
echo " Câmera  : ${CAMERA_IDX}"
echo ""
echo "Comandos úteis:"
echo "  Ver status        : sudo systemctl status ${SERVICO_CATRACA} ${SERVICO_INTEGRACAO}"
echo "  Logs da catraca   : journalctl -u ${SERVICO_CATRACA} -f"
echo "  Logs do cadastro  : journalctl -u ${SERVICO_INTEGRACAO} -f"
echo "  Reiniciar ambos   : sudo systemctl restart ${SERVICO_CATRACA} ${SERVICO_INTEGRACAO}"
echo "  Parar ambos       : sudo systemctl stop ${SERVICO_CATRACA} ${SERVICO_INTEGRACAO}"
echo "  Desativar do boot : sudo systemctl disable ${SERVICO_CATRACA} ${SERVICO_INTEGRACAO}"
echo "================================================================="

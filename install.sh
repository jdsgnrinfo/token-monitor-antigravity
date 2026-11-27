#!/usr/bin/env sh
set -eu

REPO_TAR_URL="https://github.com/jdsgnrinfo/token-monitor-antigravity/archive/refs/heads/main.tar.gz"
TARGET_DIR="${HOME}/.gemini/config/plugins/token-monitor"

printf "\nToken Monitor para Google Antigravity — Instalador (macOS / Linux)\n"

if ! command -v python3 >/dev/null 2>&1; then
  printf "Error: se requiere python3 para ejecutar el servidor MCP en macOS/Linux.\n" >&2
  exit 1
fi

TMP_DIR=""
cleanup() {
  if [ -n "${TMP_DIR}" ] && [ -d "${TMP_DIR}" ]; then
    rm -rf "${TMP_DIR}"
  fi
}
trap cleanup EXIT

SCRIPT_DIR=""
if [ -n "${0:-}" ] && [ -f "${0}" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${0}")" && pwd)"
fi

if [ -n "${SCRIPT_DIR}" ] && [ -f "${SCRIPT_DIR}/plugin/plugin.json" ]; then
  SOURCE_PLUGIN_DIR="${SCRIPT_DIR}/plugin"
  printf "1/2 Copiando plugin desde carpeta local...\n"
else
  printf "1/2 Descargando última versión desde GitHub...\n"
  TMP_DIR="$(mktemp -d)"
  curl -fsSL "${REPO_TAR_URL}" | tar -xz -C "${TMP_DIR}"
  EXTRACTED_DIR="$(find "${TMP_DIR}" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
  if [ -z "${EXTRACTED_DIR}" ] || [ ! -f "${EXTRACTED_DIR}/plugin/plugin.json" ]; then
    printf "Error: no se pudo extraer plugin/plugin.json del archivo descargado.\n" >&2
    exit 1
  fi
  SOURCE_PLUGIN_DIR="${EXTRACTED_DIR}/plugin"
fi

printf "2/2 Instalando en %s...\n" "${TARGET_DIR}"
mkdir -p "$(dirname "${TARGET_DIR}")"
rm -rf "${TARGET_DIR}"
cp -R "${SOURCE_PLUGIN_DIR}" "${TARGET_DIR}"
chmod +x "${TARGET_DIR}/bin/server.py"

# Configure mcp_config.json to use Python 3 server on macOS/Linux
cat > "${TARGET_DIR}/mcp_config.json" <<'EOF'
{
  "mcpServers": {
    "token_monitor": {
      "command": "python3",
      "args": [
        "${PLUGIN_ROOT}/bin/server.py"
      ]
    }
  }
}
EOF

printf "\n¡Instalación completada!\n\n"
printf "Cómo activarlo en Google Antigravity:\n"
printf "  1. En el panel lateral derecho, haz clic en '+' y selecciona 'Token Monitor'.\n"
printf "  2. Si no aparece de inmediato, ve a Settings -> MCP Servers y reinicia 'token-monitor_token_monitor' (o reinicia Antigravity).\n\n"

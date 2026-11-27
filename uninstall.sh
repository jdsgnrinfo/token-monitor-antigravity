#!/usr/bin/env sh
set -eu

TARGET_DIR="${HOME}/.gemini/config/plugins/token-monitor"

if [ -d "${TARGET_DIR}" ]; then
  rm -rf "${TARGET_DIR}"
  printf "Token Monitor desinstalado correctamente de %s.\n" "${TARGET_DIR}"
  printf "Reinicia Google Antigravity (o cierra la pestaña del panel lateral) para completar la limpieza.\n"
else
  printf "Token Monitor no estaba instalado en %s.\n" "${TARGET_DIR}"
fi

#!/usr/bin/env bash
#===============================================================================
# Multi-Z Uninstaller (Linux / macOS / Wine)
# Restores mkxp.json from mkxp.json.multiz.bak and removes <GameDir>/MultiZ.
#===============================================================================
set -euo pipefail

DEFAULT_GAME_DIR="$HOME/.wine-lostie/drive_c/users/${USER:-$(whoami)}/LostieLauncher/Pokémon Z"

usage() {
  cat <<EOF
Uso:
  $(basename "$0") [RUTA_AL_JUEGO]

Opciones:
  -h, --help    Muestra esta ayuda.

Si no se indica RUTA_AL_JUEGO, el desinstalador intenta detectar automáticamente:
  $DEFAULT_GAME_DIR

Ejemplo:
  $(basename "$0") "/ruta/a/Pokémon Z"
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

if [ $# -ge 1 ] && [ -n "$1" ]; then
  GAME_DIR="$1"
elif [ -d "$DEFAULT_GAME_DIR" ]; then
  GAME_DIR="$DEFAULT_GAME_DIR"
  echo "Pokémon Z detectado automáticamente en:"
  echo "  $GAME_DIR"
else
  echo "ERROR: No se detectó Pokémon Z en la ruta por defecto:" >&2
  echo "  $DEFAULT_GAME_DIR" >&2
  echo "" >&2
  usage >&2
  exit 1
fi

GAME_DIR="${GAME_DIR%/}"

if [ ! -d "$GAME_DIR" ]; then
  echo "ERROR: La carpeta no existe: $GAME_DIR" >&2
  exit 1
fi

if [ ! -f "$GAME_DIR/Game.exe" ]; then
  echo "ERROR: No se encontró Game.exe en: $GAME_DIR" >&2
  exit 1
fi

MKXP_JSON="$GAME_DIR/mkxp.json"
BACKUP_JSON="$GAME_DIR/mkxp.json.multiz.bak"
TARGET_MOD="$GAME_DIR/MultiZ"

# 1. Restore mkxp.json
if [ -f "$BACKUP_JSON" ]; then
  mv -f "$BACKUP_JSON" "$MKXP_JSON"
  echo "[1/2] mkxp.json restaurado desde mkxp.json.multiz.bak."
elif [ -f "$MKXP_JSON" ]; then
  echo "AVISO: No se encontró mkxp.json.multiz.bak; intentando limpiar la entrada de MultiZ en mkxp.json..."
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$MKXP_JSON" <<'PYEOF'
import re
import sys

path = sys.argv[1]
with open(path, "rb") as f:
    raw = f.read()
text = raw.decode("utf-8")
eol = "\r\n" if "\r\n" in text else "\n"
ends_with_nl = text.endswith(("\n", "\r"))
lines = [
    l for l in text.splitlines()
    if not re.match(r'^\s*"customScript"\s*:\s*"MultiZ/boot\.rb"\s*,?\s*$', l)
    and not re.match(r'^\s*"preloadScript"\s*:\s*\[\s*"MultiZ/preload\.rb"\s*\]\s*,?\s*$', l)
]
out = eol.join(lines) + (eol if ends_with_nl else "")
with open(path, "wb") as f:
    f.write(out.encode("utf-8"))
PYEOF
    echo "[1/2] Entrada de Multi-Z eliminada de mkxp.json."
  elif command -v ruby >/dev/null 2>&1; then
    ruby - "$MKXP_JSON" <<'RBEOF'
path = ARGV[0]
raw = File.open(path, "rb") { |f| f.read }
eol = raw.include?("\r\n") ? "\r\n" : "\n"
ends_with_nl = raw.end_with?("\n") || raw.end_with?("\r")
lines = raw.split(/\r?\n/, -1)
lines.pop if ends_with_nl && lines.last == ""
lines.reject! { |l| l =~ /\A\s*"customScript"\s*:\s*"MultiZ\/boot\.rb"\s*,?\s*\z/ || l =~ /\A\s*"preloadScript"\s*:\s*\[\s*"MultiZ\/preload\.rb"\s*\]\s*,?\s*\z/ }
out = lines.join(eol) + (ends_with_nl ? eol : "")
File.open(path, "wb") { |f| f.write(out) }
RBEOF
    echo "[1/2] Entrada de Multi-Z eliminada de mkxp.json."
  else
    echo "AVISO: Revisa manualmente mkxp.json y elimina la línea \"customScript\": \"MultiZ/boot.rb\"." >&2
  fi
else
  echo "[1/2] No se encontró mkxp.json ni backup en $GAME_DIR."
fi

# 2. Remove <GameDir>/MultiZ
if [ -d "$TARGET_MOD" ]; then
  rm -rf "$TARGET_MOD"
  echo "[2/2] Carpeta eliminada: $TARGET_MOD"
else
  echo "[2/2] La carpeta MultiZ no estaba presente en $GAME_DIR."
fi

echo ""
echo "Multi-Z desinstalado correctamente. Tu partida y Data/Scripts.rxdata están intactos."

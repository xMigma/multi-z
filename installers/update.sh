#!/usr/bin/env bash
#===============================================================================
# Multi-Z Auto-Updater (Linux / macOS / Wine)
# Checks GitHub for new commits on xMigma/multi-z (main) and updates
# <GameDir>/MultiZ while preserving config.json and logs/.
#===============================================================================
set -euo pipefail

REPO_OWNER="xMigma"
REPO_NAME="multi-z"
BRANCH="main"
COMMIT_URL="https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/commits/${BRANCH}"
ZIP_URL="https://github.com/${REPO_OWNER}/${REPO_NAME}/archive/refs/heads/${BRANCH}.zip"
DEFAULT_GAME_DIR="$HOME/.wine-lostie/drive_c/users/${USER:-$(whoami)}/LostieLauncher/Pokémon Z"

FORCE=0
GAME_DIR=""
for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    -h|--help)
      echo "Uso: $(basename "$0") [--force] [RUTA_AL_JUEGO]"
      exit 0
      ;;
    *)
      [ -z "$GAME_DIR" ] && GAME_DIR="$arg"
      ;;
  esac
done

if [ -z "$GAME_DIR" ]; then
  if [ -d "$DEFAULT_GAME_DIR" ]; then
    GAME_DIR="$DEFAULT_GAME_DIR"
  else
    echo "ERROR: Indica la ruta de la carpeta de Pokémon Z." >&2
    exit 1
  fi
fi

GAME_DIR="${GAME_DIR%/}"
TARGET_MOD="$GAME_DIR/MultiZ"
SHA_FILE="$TARGET_MOD/.commit_sha"

LOCAL_SHA=""
[ -f "$SHA_FILE" ] && LOCAL_SHA="$(tr -d '[:space:]' < "$SHA_FILE")"

echo "Comprobando actualizaciones de Multi-Z..."
REMOTE_SHA="$(curl -fsSL --max-time 5 -H 'User-Agent: MultiZ-Updater' "$COMMIT_URL" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("sha",""))' 2>/dev/null || true)"

if [ "$FORCE" -eq 0 ] && [ -n "$REMOTE_SHA" ] && [ "$REMOTE_SHA" = "$LOCAL_SHA" ] && [ -f "$TARGET_MOD/loader.rb" ]; then
  echo "Multi-Z ya está actualizado (${REMOTE_SHA:0:7})."
  exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Descargando última versión de Multi-Z (${REMOTE_SHA:0:7})..."
curl -fsSL --max-time 20 "$ZIP_URL" -o "$TMP_DIR/main.zip"
python3 - "$TMP_DIR/main.zip" "$TMP_DIR/extracted" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'r') as zf:
    zf.extractall(sys.argv[2])
PY

REPO_DIR="$(find "$TMP_DIR/extracted" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
if [ -z "$REPO_DIR" ] || [ ! -f "$REPO_DIR/installers/install.sh" ]; then
  echo "ERROR: Descarga incompleta." >&2
  exit 1
fi

bash "$REPO_DIR/installers/install.sh" "$GAME_DIR"
[ -n "$REMOTE_SHA" ] && printf "%s" "$REMOTE_SHA" > "$SHA_FILE"
echo "Actualización completada (${REMOTE_SHA:0:7})."

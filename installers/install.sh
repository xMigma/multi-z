#!/usr/bin/env bash
#===============================================================================
# Multi-Z Installer (Linux / macOS / Wine)
# Safely installs or updates Multi-Z in a Pokémon Z / Pokémon Essentials folder
# without modifying Data/Scripts.rxdata.
#===============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
MOD_SRC="$REPO_ROOT/mod/MultiZ"
DEFAULT_GAME_DIR="$HOME/.wine-lostie/drive_c/users/${USER:-$(whoami)}/LostieLauncher/Pokémon Z"

usage() {
  cat <<EOF
Uso:
  $(basename "$0") [RUTA_AL_JUEGO]

Opciones:
  -h, --help    Muestra esta ayuda.

Si no se indica RUTA_AL_JUEGO, el instalador intenta detectar automáticamente:
  $DEFAULT_GAME_DIR

Ejemplo:
  $(basename "$0") "/ruta/a/Pokémon Z"
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

if [ ! -d "$MOD_SRC" ] || [ ! -f "$MOD_SRC/preload.rb" ]; then
  echo "ERROR: No se encontró la carpeta del mod en: $MOD_SRC" >&2
  exit 1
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

# Strip trailing slash unless root
GAME_DIR="${GAME_DIR%/}"

if [ ! -d "$GAME_DIR" ]; then
  echo "ERROR: La carpeta no existe: $GAME_DIR" >&2
  exit 1
fi

if [ ! -f "$GAME_DIR/Game.exe" ]; then
  echo "ERROR: No se encontró Game.exe en: $GAME_DIR" >&2
  echo "Asegúrate de apuntar a la carpeta raíz del juego." >&2
  exit 1
fi

MKXP_JSON="$GAME_DIR/mkxp.json"
if [ ! -f "$MKXP_JSON" ]; then
  echo "ERROR: No se encontró mkxp.json en: $GAME_DIR" >&2
  exit 1
fi

# 1. Backup mkxp.json (only if pristine backup does not already exist)
BACKUP_JSON="$GAME_DIR/mkxp.json.multiz.bak"
if [ ! -f "$BACKUP_JSON" ]; then
  cp -p "$MKXP_JSON" "$BACKUP_JSON"
  echo "[1/3] Backup original creado: $BACKUP_JSON"
else
  echo "[1/3] Backup original ya existe (conservado): $BACKUP_JSON"
fi

# 2. Copy mod/MultiZ -> <GameDir>/MultiZ preserving config.json and logs/
TARGET_MOD="$GAME_DIR/MultiZ"
STASH_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$STASH_DIR"
}
trap cleanup EXIT

PRESERVED_CONFIG=0
PRESERVED_LOGS=0
if [ -d "$TARGET_MOD" ]; then
  if [ -f "$TARGET_MOD/config.json" ]; then
    cp -p "$TARGET_MOD/config.json" "$STASH_DIR/config.json"
    PRESERVED_CONFIG=1
  fi
  if [ -d "$TARGET_MOD/logs" ]; then
    cp -Rp "$TARGET_MOD/logs" "$STASH_DIR/logs"
    PRESERVED_LOGS=1
  fi
  rm -rf "$TARGET_MOD"
fi

cp -R "$MOD_SRC" "$TARGET_MOD"

if [ "$PRESERVED_CONFIG" -eq 1 ]; then
  cp -p "$STASH_DIR/config.json" "$TARGET_MOD/config.json"
fi
if [ "$PRESERVED_LOGS" -eq 1 ]; then
  mkdir -p "$TARGET_MOD/logs"
  cp -Rp "$STASH_DIR/logs/." "$TARGET_MOD/logs/"
fi
echo "[2/3] Archivos de Multi-Z copiados en: $TARGET_MOD"
if [ "$PRESERVED_CONFIG" -eq 1 ] || [ "$PRESERVED_LOGS" -eq 1 ]; then
  echo "      (Se conservaron config.json y/o logs/ existentes)"
fi

# 3. Safely patch mkxp.json preserving all JSONC '//' comments
patch_with_python() {
  python3 - "$MKXP_JSON" <<'PYEOF'
import re
import sys

path = sys.argv[1]
with open(path, "rb") as f:
    raw = f.read()

# Strip UTF-8 BOM if present
if raw.startswith(b"\xef\xbb\xbf"):
    raw = raw[3:]

text = raw.decode("utf-8")
eol = "\r\n" if "\r\n" in text else "\n"
lines = text.splitlines()

def strip_inline_comment(line):
    in_str = False
    esc = False
    i = 0
    n = len(line)
    while i < n:
        ch = line[i]
        if in_str:
            if esc:
                esc = False
            elif ch == "\\":
                esc = True
            elif ch == '"':
                in_str = False
        else:
            if ch == '"':
                in_str = True
            elif ch == "/" and i + 1 < n and line[i + 1] == "/":
                return line[:i], line[i:]
        i += 1
    return line, ""

def is_active_line(line):
    code, _ = strip_inline_comment(line)
    return code.strip() != ""

# Remove any legacy MultiZ customScript line from earlier installs
lines = [l for l in lines if not re.match(r'^\s*"customScript"\s*:\s*"MultiZ/boot\.rb"\s*,?\s*$', l)]

# Case A: active (uncommented) "preloadScript" already exists
active_re = re.compile(r'^(\s*"preloadScript"\s*:\s*\[)([^\]]*)(\].*)$')
patched = False
for idx, line in enumerate(lines):
    if re.match(r'^\s*//', line):
        continue
    code, comment = strip_inline_comment(line)
    m = active_re.match(code)
    if m:
        inner = m.group(2).strip()
        if '"MultiZ/preload.rb"' not in inner:
            new_inner = (inner + ', "MultiZ/preload.rb"') if inner else '"MultiZ/preload.rb"'
            lines[idx] = f'{m.group(1)}{new_inner}{m.group(3)}{comment}'
        patched = True
        break

# Case B: insert before closing '}'
if not patched:
    close_idx = None
    for idx in range(len(lines) - 1, -1, -1):
        code, _ = strip_inline_comment(lines[idx])
        if code.strip() == "}":
            close_idx = idx
            break
    if close_idx is None:
        sys.stderr.write("ERROR: No se encontró la llave de cierre '}' en mkxp.json.\n")
        sys.exit(1)

    # Ensure previous active property ends with a comma if needed
    for idx in range(close_idx - 1, -1, -1):
        if is_active_line(lines[idx]):
            code, comment = strip_inline_comment(lines[idx])
            rstripped = code.rstrip()
            if rstripped and rstripped[-1] not in ("{", ","):
                trailing_ws = code[len(rstripped):]
                lines[idx] = f"{rstripped},{trailing_ws}{comment}"
            break

    lines.insert(close_idx, '    "preloadScript": ["MultiZ/preload.rb"]')

new_text = eol.join(lines) + (eol if text.endswith(("\n", "\r")) else "")
with open(path, "wb") as f:
    f.write(new_text.encode("utf-8"))
PYEOF
}

patch_with_ruby() {
  ruby - "$MKXP_JSON" <<'RBEOF'
path = ARGV[0]
raw = File.open(path, "rb") { |f| f.read }
raw = raw.sub(/\A\xEF\xBB\xBF/n, "")
eol = raw.include?("\r\n") ? "\r\n" : "\n"
ends_with_nl = raw.end_with?("\n") || raw.end_with?("\r")
lines = raw.split(/\r?\n/, -1)
lines.pop if ends_with_nl && lines.last == ""

def strip_inline_comment(line)
  in_str = false
  esc = false
  i = 0
  n = line.length
  while i < n
    ch = line[i, 1]
    if in_str
      if esc
        esc = false
      elsif ch == "\\"
        esc = true
      elsif ch == '"'
        in_str = false
      end
    else
      if ch == '"'
        in_str = true
      elsif ch == "/" && i + 1 < n && line[i + 1, 1] == "/"
        return [line[0, i], line[i, n - i]]
      end
    end
    i += 1
  end
  [line, ""]
end

# Remove any legacy MultiZ customScript line from earlier installs
lines.reject! { |l| l =~ /\A\s*"customScript"\s*:\s*"MultiZ\/boot\.rb"\s*,?\s*\z/ }

patched = false
active_re = /\A(\s*"preloadScript"\s*:\s*\[)([^\]]*)(\].*)\z/

lines.each_with_index do |line, idx|
  next if line =~ /\A\s*\/\//
  code, comment = strip_inline_comment(line)
  if code =~ active_re
    inner = $2.strip
    unless inner.include?('"MultiZ/preload.rb"')
      new_inner = inner.empty? ? '"MultiZ/preload.rb"' : "#{inner}, \"MultiZ/preload.rb\""
      lines[idx] = "#{$1}#{new_inner}#{$3}#{comment}"
    end
    patched = true
    break
  end
end

unless patched
  close_idx = nil
  (lines.length - 1).downto(0) do |idx|
    code, _ = strip_inline_comment(lines[idx])
    if code.strip == "}"
      close_idx = idx
      break
    end
  end
  if close_idx.nil?
    $stderr.puts "ERROR: No se encontró la llave de cierre '}' en mkxp.json."
    exit 1
  end

  (close_idx - 1).downto(0) do |idx|
    code, comment = strip_inline_comment(lines[idx])
    next if code.strip.empty?
    rstripped = code.rstrip
    if !rstripped.empty? && !["{", ","].include?(rstripped[-1, 1])
      trailing_ws = code[rstripped.length..-1]
      lines[idx] = "#{rstripped},#{trailing_ws}#{comment}"
    end
    break
  end

  lines.insert(close_idx, '    "preloadScript": ["MultiZ/preload.rb"]')
end

out = lines.join(eol) + (ends_with_nl ? eol : "")
File.open(path, "wb") { |f| f.write(out) }
RBEOF
}

if command -v python3 >/dev/null 2>&1; then
  patch_with_python
elif command -v ruby >/dev/null 2>&1; then
  patch_with_ruby
else
  echo "ERROR: Se necesita python3 o ruby para parchear mkxp.json de forma segura." >&2
  exit 1
fi

echo "[3/3] mkxp.json parcheado con \"preloadScript\": [\"MultiZ/preload.rb\"] (comentarios conservados)."
echo ""
echo "¡Multi-Z instalado correctamente!"
echo "Abre el juego normalmente y entra a 'PvP' desde el menú de pausa (o pulsa F7)."

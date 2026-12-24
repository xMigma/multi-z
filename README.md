<img src="assets/icon.svg" width="64" height="64" alt="Multi-Z">

# Multi-Z

Mod de **combates PvP online** para **Pokémon Z** (y otros fangames de **Pokémon Essentials v16–v17** ejecutados con `mkxp` / `mkxp-z`).

---

## Características

- **PvP directo 1v1 (Individual) y 2v2 (Dobles)** por TCP (`IP:puerto`), sin servidores externos.
- **100% no invasivo**: no modifica `Data/Scripts.rxdata` ni tu archivo de guardado; se carga limpiamente desde `mkxp.json`.
- **Modo Sandbox garantizado**: al terminar (o si hay desconexión o desincronización), se restauran intactos tu equipo, HP/PP, mochila, dinero, estado de Nuzlocke y el *Sistema de Puntos* de Pokémon Z (`$game_variables[234]`).
- **Sincronización determinista**: PRNG compartido por semilla, resolución simétrica de empates de velocidad y checksum al final de cada turno con logs de diagnóstico.
- **Reglas configurables por el Host**:
  - Formato: Individual (`1v1`) / Dobles (`2v2`).
  - Nivel: Reales / Igualado Nv. 50 / Igualado Nv. 100.
  - Objetos de mochila: Permitidos / Desactivados.
  - *Team Preview* opcional (3v3, 4v4 o 6v6 en el orden que elijas).
  - Temporizador por turno: Desactivado / 30 s / 60 s / 90 s.
  - Opciones propias de Pokémon Z: **Combate Inverso** y **Anticríticos** (simétrico para ambos jugadores).
- **Calidad de vida**: guarda última IP/puerto en `MultiZ/config.json`, revancha rápida sin desconectar, rendición limpia (`Huir`), e interfaz en **Español / Inglés**.

---

## Requisitos

- **PC** con **Windows** o **Linux + Wine** (ej. *LostieLauncher* con `mkxp-z`).
- Instalación de **Pokémon Z** (carpeta con `Game.exe` y `mkxp.json`).
- **Red compartida entre ambos jugadores**:
  - Misma red local (**LAN**), o
  - Red virtual tipo **Tailscale**, **Radmin VPN** o **ZeroTier** (recomendado para jugar por Internet sin abrir puertos en el router).
- Ambos jugadores deben tener **la misma versión del juego** y **Multi-Z instalado**.

---

## Instalación y Desinstalación

Los instaladores crean automáticamente una copia de seguridad del archivo original (`mkxp.json.multiz.bak`) la primera vez y conservan `MultiZ/config.json` y `MultiZ/logs/` al actualizar.

### Windows

1. **Instalar / Actualizar**:
   - Arrastra la carpeta de **Pokémon Z** sobre `installers\install.bat`, **o** haz doble clic en `installers\install.bat` y escribe la ruta de la carpeta del juego.
2. **Desinstalar**:
   - Arrastra la carpeta de **Pokémon Z** sobre `installers\uninstall.bat` (o ejecútalo e introduce la ruta). Restaura `mkxp.json.multiz.bak` y elimina `MultiZ/`.

### Linux / macOS (Wine)

```bash
# Instalar (detecta automáticamente ~/.wine-lostie/.../LostieLauncher/Pokémon Z)
./installers/install.sh

# O especificando una ruta personalizada:
./installers/install.sh "/ruta/a/Pokémon Z"

# Desinstalar:
./installers/uninstall.sh
# O con ruta personalizada:
./installers/uninstall.sh "/ruta/a/Pokémon Z"
```

---

## Cómo jugar

1. Abre **Pokémon Z** normalmente y carga tu partida.
2. Abre el **menú de pausa** y elige **PvP** (o pulsa **F7** dentro del menú de pausa en Pokémon Z).

### Crear sala (Host)

1. Selecciona **Crear sala (Host)**.
2. Confirma el puerto TCP (por defecto `18765`).
3. Comparte tu IP (LAN / Tailscale / Radmin) y el puerto con tu rival.
4. Cuando se conecte, configura las reglas del combate y pulsa **>>> Empezar Combate <<<**.
5. Si activaste *Team Preview*, ambos elegiréis vuestros Pokémon en orden antes de iniciar.
6. Al acabar el combate podrás pedir una **revancha rápida** sin volver a conectar.

### Unirse a sala (Invitado)

1. Selecciona **Unirse a sala (Invitado)**.
2. Introduce la IP del Host y el puerto TCP.
3. Revisa y acepta las reglas propuestas por el Host.
4. Si el combate termina o necesitas salir antes, usa **Huir** para rendirte limpiamente.

---

## Solución de problemas

Todos los registros se guardan dentro de `<CarpetaDelJuego>/MultiZ/logs/`:

- **`MultiZ/logs/multiz.log`**: registro general de arranque, adaptador detectado y sesiones.
- **`MultiZ/logs/boot_error.log`**: errores durante la carga inicial del mod antes de `Main`.
- **`MultiZ/logs/desync_<fecha>_t<turno>.log`**: volcado completo del estado de ambos equipos si se detecta una desincronización de turno.

**Problemas frecuentes:**

- **El invitado no consigue conectar**:
  - Verifica que ambos estáis en la misma red (LAN / Tailscale / Radmin) y que usáis la IP correcta del Host.
  - Permite `Game.exe` (o el puerto TCP `18765`) en el firewall de Windows/Linux del Host.
- **Aviso de versión o juego distinto en el handshake**:
  - Multi-Z calcula una huella de `Data/Scripts.rxdata` y los archivos de datos de combate. Si ambos jugadores tienen versiones distintas del fangame, actualizad a la misma versión para evitar desincronizaciones.
- **El juego no arranca tras instalar**:
  - Consulta `MultiZ/logs/boot_error.log` o ejecuta el desinstalador (`uninstall.sh` / `uninstall.bat`) para volver al `mkxp.json` original al instante.

---

## Adaptar Multi-Z a otros fangames de Pokémon Essentials

El núcleo de Multi-Z (`mod/MultiZ/core/`) es independiente del juego. Para soportar otro fangame basado en Pokémon Essentials:

1. Crea un nuevo adaptador en `mod/MultiZ/adapters/mi_juego.rb` heredando de `MultiZ::Adapters::EssentialsV16` (o `MultiZ::Adapters::Base`):
   - `detect?`: devuelve `true` si detecta una constante, clase o script propio del fangame.
   - `game_id` y `game_name`: identificador y nombre visible.
   - `install_pause_menu_hook!`: añade la entrada PvP al menú de pausa personalizado (si no usa el `PokemonMenu` estándar).
   - `snapshot_adventure_state` / `restore_adventure_state(snap)`: guarda y restaura variables o interruptores propios del fangame que puedan alterarse durante un combate.
   - `extra_rule_definitions` y `with_battle_rules(rules, battle)`: opcional, para exponer reglas específicas del juego en el menú del Host.
2. Registra y carga el archivo en `mod/MultiZ/loader.rb` **antes** del adaptador genérico `EssentialsV16`.
3. Recuerda mantener **compatibilidad estricta con Ruby 1.8.7** (sin sintaxis `{ k: v }`, `->`, `&.`, ni `require_relative`).

---

## Tests automáticos

Desde la raíz del repositorio:

```bash
ruby tests/check_ruby18_syntax.rb
ruby tests/test_core.rb
ruby tests/test_battle_sync.rb
```

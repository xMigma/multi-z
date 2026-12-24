<img src="assets/icon.svg" width="64" height="64" alt="Multi-Z">

# Multi-Z

Mod de **combates PvP online para 2 jugadores** en **Pokémon Z** (PC: Windows y Linux).

- No modifica tu partida ni los archivos del juego (`Data/Scripts.rxdata` queda intacto).
- Los combates son **limpios (sandbox)**: al terminar recuperas exactamente tus PS, PP, objetos consumibles, dinero y estado Nuzlocke.

---

## Instalación rápida (3 pasos)

### En Windows
1. Descarga este repositorio: pulsa el botón verde **Code → Download ZIP** y **descomprime** el archivo.
2. Abre la carpeta `installers` y haz **doble clic en `install.bat`**.
   - Detecta automáticamente tu carpeta de **Pokémon Z** (LostieLauncher).
   - Si lo tienes en otro sitio, se abrirá una ventana para que elijas la carpeta donde está `Game.exe`.
3. A partir de ahora, abre el juego con **`Jugar-MultiZ.bat`** (creado dentro de tu carpeta de Pokémon Z junto a `Game.exe`).
   - Cada vez que lo abras, comprueba automáticamente si hay mejoras en GitHub (<0.5 s), actualiza Multi-Z solo si hace falta y lanza el juego. ¡No hace falta volver a bajar ZIPs!

*(Para desinstalarlo en cualquier momento: doble clic en `installers\uninstall.bat`.)*

### En Linux (Wine / LostieLauncher)
```bash
git clone https://github.com/xMigma/multi-z.git
cd multi-z
./installers/install.sh
```
*(Para actualizar sin volver a clonar: `./installers/update.sh`. Si tu juego está en otra carpeta: `./installers/install.sh "/ruta/a/Pokémon Z"`. Para desinstalar: `./installers/uninstall.sh`.)*

---

## Cómo jugar con un amigo

> **Misma casa / Wi-Fi (LAN):** ¡No hace falta escribir ninguna IP! Las salas aparecen solas.
> **Casas distintas:** instalad **Tailscale** (o **Radmin VPN** / **ZeroTier**) y usad la IP que le asigna al Host (solo la primera vez; después queda guardada).

1. Los dos abrís **Pokémon Z** y cargáis vuestra partida.
2. Abrís el **Menú de Pausa** y entráis en **PvP** *(o pulsáis **F7** con el menú abierto)*.
3. **Jugador 1 (Host):** pulsa **Crear sala (Host)** y acepta el puerto `18765`.
   - *Si estás en Windows y salta el Firewall, pulsa **Permitir acceso**.*
4. **Jugador 2 (Invitado):** pulsa **Unirse a sala (Invitado)**:
   - Si estáis en la **misma Wi-Fi**, la sala del Host aparece automáticamente arriba con etiqueta **`LAN`** — solo pulsa **Z / Enter**.
   - Si jugáis a distancia (Tailscale/Radmin), elige **Conectar a última IP** o **Escribir IP manualmente...**.
5. El Host elige las reglas y pulsa **Empezar Combate**.

---

## Qué incluye

- **Formatos:** Individual (`1v1`) y Dobles (`2v2`), en **1 combate (Bo1)** o **Al mejor de 3 (Bo3)** con marcador en vivo.
- **Niveles:** Niveles reales de tu aventura, o igualado a **Nv. 50** / **Nv. 100**.
- **Reglas configurables:** Objetos de mochila (sí/no), **Team Preview** con sprites y tipos (3v3, 4v4 o 6v6), temporizador por turno (sin límite / 30 s / 60 s / 90 s).
- **Modos de Pokémon Z:** **Combate Inverso** y **Anticríticos**.
- **Comodidades:** Recuerda la última IP/puerto, **revancha rápida** sin reconectar, rendición limpia (`Huir`) y textos en **Español / Inglés**.
- **Anti-desync:** Verificación de versión al conectar y checksum por turno con logs en `MultiZ/logs/`.

---

## Si algo falla

- **No conecta el Invitado:** comprueba que ambos estáis en la misma red (LAN / Tailscale / Radmin), que la IP es correcta y que el firewall del Host permite `Game.exe` (puerto TCP `18765`).
- **Aviso de versión distinta:** aseguraos de tener la misma versión de Pokémon Z y de Multi-Z.
- **Logs de error / desync:** revisa la carpeta `<CarpetaDelJuego>/MultiZ/logs/`.
- **Volver al juego original:** ejecuta `uninstall.bat` (Windows) o `./installers/uninstall.sh` (Linux).

---

## Para desarrolladores (adaptar a otros fangames de Essentials)

El núcleo (`mod/MultiZ/core/`) es reutilizable para otros fangames de **Pokémon Essentials v16–v17** que usen `mkxp` / `mkxp-z`:

1. Crea un adaptador en `mod/MultiZ/adapters/mi_juego.rb` heredando de `MultiZ::Adapters::EssentialsV16`.
2. Regístralo en `mod/MultiZ/loader.rb` antes de `EssentialsV16`.
3. Mantén sintaxis compatible con **Ruby 1.8.7** (ver [SPEC.md](SPEC.md)).

### Tests automáticos
```bash
ruby tests/check_ruby18_syntax.rb
ruby tests/test_core.rb
ruby tests/test_battle_sync.rb
```

# Multi-Z — Reusable PvP Multiplayer Mod for Pokémon Essentials (Pokémon Z)

## 1. Goal & Scope
- **2-player online PvP battles** on PC (**Windows** and **Linux via Wine**).
- **Direct Host / Guest TCP connection (`IP:port`)** — designed for LAN, Tailscale, Radmin, or ZeroTier, with zero external servers.
- **In-game Pause Menu integration** accessible from any map.
- **Sandbox / clean battle guarantee**: party, HP, PP, consumable items, money, EXP, Nuzlocke state, and Pokémon Z's progress score (`$game_variables[234]`) are snapshotted/restored untouched after every battle or disconnect.
- **Reusable architecture**: Essentials v16–v17 generic core + thin per-game adapter layer (`adapters/essentials_v16.rb` and `adapters/pokemon_z.rb`), structured so v18–v21 adapters can be added later.

## 2. Lobby & Battle Rules
Configurable by Host before battle start:
- **Format**: Singles (1v1) or Doubles (2v2).
- **Level mode**: Actual levels, Flat Lv. 50, or Flat Lv. 100.
- **Bag items**: Allowed / Disallowed.
- **Team Preview**: Optional (pick lead/order and team size: 3v3, 4v4, or 6v6 from active party).
- **Turn timer**: Configurable (Off / 30s / 60s / 90s).
- **Game-specific toggles (adapter)**:
  - Pokémon Z: **Combate Inverso** (`inverse` flag on `PokeBattle_Battle.new`), **Anticríticos** (symmetric no-crits for both players).
- **Quality-of-life**:
  - Persists last used IP & port (`MultiZ/config.dat`).
  - Quick rematch without reconnecting.
  - Clean forfeit (`Run` = forfeit and notify peer).
  - Safe disconnect / timeout handling.
  - Decoupled ES / EN localization (`core/i18n`).

## 3. Technical Architecture

### Non-invasive Loading (`mkxp.json`)
- Mod files live in `<GameDir>/MultiZ/`.
- Loaded via `mkxp.json` (`"preloadScript": ["MultiZ/preload.rb"]` so `mkxp-z` runs its 100% native `Scripts.rxdata` boot, `$MKXP`, and screen resolution untouched, injecting `MultiZ/loader.rb` right before the title screen).
- Zero modifications to `Data/Scripts.rxdata` — safe across game updates and existing save files.
- Cross-platform installer & uninstaller (`install.sh`, `install.bat`, `uninstall.sh`, `uninstall.bat`) with automatic `mkxp.json` backup.

### Directory Layout
```
mod/MultiZ/
  preload.rb               # preloadScript entrypoint: hooks Graphics.freeze/transition to load MultiZ natively
  boot.rb                  # optional customScript fallback
  loader.rb                # loads core modules + detects and activates game adapter
  core/
    version.rb             # protocol & mod version constants, game fingerprint hash
    i18n.rb                # ES / EN string table
    config.rb              # remembers last IP, port, language, default rules
    net/
      winsock.rb           # clean non-blocking Winsock (ws2_32.dll) TCP client/server wrapper
      transport.rb         # length-prefixed JSON/Marshal framing, heartbeat, timeout, non-blocking poll
    protocol/
      messages.rb          # handshake, rules, team_preview, ready, turn_cmd, switch_cmd, checksum, forfeit, rematch
      session.rb           # Host/Guest state machine
    battle/
      rng.rb               # deterministic Xorshift32 PRNG synchronized by Host seed
      serializer.rb        # safe PokeBattle_Pokemon & trainer serialization/deserialization + rule level adjustment
      sandbox.rb           # party/bag/adventure state snapshot & guaranteed restore
      pvp_battle.rb        # deterministic lockstep PokeBattle_Battle subclass + per-turn state checksum & desync logger
    ui/
      lobby_scene.rb       # Pause menu entry, Host/Guest dialog, rules menu, Team Preview, timer HUD, rematch prompt
  adapters/
    base.rb                # adapter interface
    essentials_v16.rb      # standard Essentials v16–v17 hooks (PokemonMenu, PokeBattle_Battle)
    pokemon_z.rb           # Pokémon Z detection, DP_PauseMenu hook, Inverse Battle, Anti-Crits, isolation of Sistema de Puntos / Nuzlocke / RepExp / Dropeo
installers/
  install.sh / uninstall.sh
  install.bat / uninstall.bat
tests/
  ...                      # Ruby unit tests + loopback protocol/battle simulation tests
```

### Deterministic Lockstep + Anti-Desync
1. Host picks a 32-bit `rng_seed` and rules; both sides verify `protocol_version`, `game_id`, and a lightweight fingerprint hash of `Data/Scripts.rxdata` + battle data files during handshake.
2. Both sides exchange sanitized clones of their trainer info and active party (adjusted to level cap if Flat Lv. 50/100, healed for sandbox).
3. Inside `MultiZ::PvPBattle < PokeBattle_Battle`:
   - `pbRandom(x)` and `pbAIRandom(x)` draw from a shared deterministic PRNG (`Xorshift32`) seeded identically on Host and Guest, with `Kernel#rand` also intercepted during active PvP turns to catch any stray direct `rand` calls.
   - **Perspective symmetry**: On Host, `party1` = Host (indices 0, 2) and `party2` = Guest (indices 1, 3). On Guest, `party1` = Guest (indices 0, 2) and `party2` = Host (indices 1, 3). Because `pbPriority` tie-breaking depends on random tie-breaks or battler order, Host's side is always canonical side `0` in RNG tie-break order (canonicalized tie-break / index mapping!) so Host and Guest never diverge on speed ties or simultaneous end-of-turn triggers!
   - **Per-turn checksum**: At the end of every turn, both sides hash canonical battler states `(side, slot, species, hp, maxhp, status, fainted, party HPs)` and exchange the hash. Any mismatch logs full diagnostic state to `MultiZ/logs/desync_<timestamp>.log` and aborts cleanly while restoring both saves.

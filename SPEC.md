# Multi-Z Technical Specification (`SPEC.md`)

This specification defines exact contracts, file ownership, Ruby runtime rules, wire schemas, and test criteria for implementing Multi-Z in parallel.

---

## 0. Hard Runtime Constraints (MUST FOLLOW IN ALL `mod/MultiZ/**/*.rb` FILES)

Pokémon Z runs on **32-bit `mkxp-z` with embedded Ruby 1.8.7 (`i386-mingw32`)**, while unit tests run on **Ruby 3.3 (`x86_64-linux-gnu`)**.
**Every file under `mod/MultiZ/` MUST be 100% valid in BOTH Ruby 1.8.7 AND Ruby 3.3:**

1. **NO Ruby 1.9+ syntax**:
   - Use hash rockets `{ :a => 1, "b" => 2 }` — NEVER `{ a: 1 }`.
   - Use `proc { |x| ... }` or `lambda { |x| ... }` — NEVER `->(x) { ... }`.
   - NO `require_relative`, NO keyword arguments (`def f(a: 1)`), NO safe navigation (`&.`), NO `%i[]`, NO `Array#to_h`, NO `Hash#dig`, NO `String#start_with?` without check? (Note: `start_with?` exists in 1.8.7, `bytesize` exists in 1.8.7, `Encoding` does NOT exist in 1.8.7.)
   - Use `MultiZ.bytesize(str)`, `MultiZ.byteslice(str, start, len)`, `MultiZ.binary_string(str)`, `MultiZ.utf8_string(str)` from `core/compat.rb`.
   - Load sibling files via `load File.join(File.dirname(__FILE__), "...")` or `MultiZ.load_file("core/...")`.
2. **NO external Ruby gems or stdlib `socket`/`json`**:
   - Use `MultiZ::JSON.dump` / `MultiZ::JSON.parse` from `core/compat.rb`.
   - Use `MultiZ::Net::TCPServerSocket`, `TCPClientSocket`, `Transport` from `core/net/`.
3. **Never touch `Data/Scripts.rxdata`**:
   - Mod loads via `mkxp.json` -> `"preloadScript": ["MultiZ/preload.rb"]` (keeps `mkxp-z`'s native `Scripts.rxdata` boot, `$MKXP=true`, and exact `512x384` resolution untouched; `boot.rb` kept only as fallback).
4. **Never freeze `Graphics.update`**:
   - Every network wait loop MUST call `Graphics.update` and `Input.update` (when defined) + `session.poll`, allowing cancel (`Input::B`) or timeout recovery.

---

## 1. Existing Core APIs (Already Implemented)

Files already present under `mod/MultiZ/`:
- `boot.rb`: Loads `Data/Scripts.rxdata`, populates `$RGSS_SCRIPTS`, evaluates `0...-1`, loads `MultiZ/loader.rb`, evaluates `Main`.
- `core/compat.rb`: `MultiZ.root_dir`, `bytesize`, `byteslice`, `binary_string`, `utf8_string`, `now`, `mkdir_p`, `log_dir`, `log`, `MultiZ::JSON.dump` / `.parse`.
- `core/version.rb`: `MultiZ::Version::MOD_VERSION`, `PROTOCOL_VERSION`, `DEFAULT_PORT`, `compute_fingerprint(base_dir = ".")`.
- `core/i18n.rb`: `MultiZ::I18n.t(key, *args)`, `.lang`, `.lang=`, `.toggle_lang!`.
- `core/config.rb`: `MultiZ::Config.load`, `#last_ip`, `#last_port`, `#language`, `#default_rules`, `#save`.
- `core/net/winsock.rb`: `MultiZ::Net::TCPServerSocket.open(port, bind_host="0.0.0.0")`, `#accept_nonblock`, `#close`; `TCPClientSocket.connect_nonblock(host, port)`, `#check_connected`, `#send_nonblock`, `#recv_nonblock`, `#close`.
- `core/net/transport.rb`: `MultiZ::Net::Transport.new(socket, timeout=15.0)`, `#send_message(type, payload)`, `#pop_message`, `#poll`, `#connected?`, `#disconnect_reason`, `#close(send_bye=false)`.
- `core/protocol/messages.rb`: `MultiZ::Protocol::Msg::*`, `MultiZ::Protocol.normalize_rules(raw)`.
- `core/protocol/session.rb`: `MultiZ::Protocol::Session.new(role, transport, local_meta)`, `#host?`, `#guest?`, `#connected?`, `#start_handshake`, `#handshake_done?`, `#handshake_error`, `#warnings`, `#peer_info`, `#peer_name`, `#send_msg(type, data)`, `#poll`, `#pop(type)`, `#peek(type)`, `#clear_battle_queues!`, `#close(send_bye=true)`.

---

## 2. Parallel Workstreams & Exact Contracts

### Workstream A — Deterministic PvP Battle Engine (`mod/MultiZ/core/battle/*`)

Files owned exclusively by Workstream A:
1. **`mod/MultiZ/core/battle/rng.rb`**
   - `class MultiZ::Battle::RNG`
     - Deterministic 32-bit Xorshift (`x ^= (x << 13) & 0xFFFFFFFF; x ^= (x >> 17); x ^= (x << 5) & 0xFFFFFFFF`, never 0).
     - `initialize(seed)`: masks seed to non-zero uint32, tracks `@calls = 0`.
     - `next_uint32`: advances state and returns uint32.
     - `rand(max = nil)`:
       - If `max.nil?` or `max == 0`: returns Float in `[0.0, 1.0)` (`next_uint32 / 4294967296.0`).
       - If `max.is_a?(Integer)` and `max > 0`: returns `next_uint32 % max`.
       - Otherwise converts `max.to_i`; if `<= 0` returns `0`.
     - `attr_reader :seed, :state, :calls`.
   - `MultiZ::Battle::RNG.with_deterministic_kernel_rand(rng) { ... }`:
     - Temporarily routes `Kernel#rand` (and `Object#rand`) during battle execution to `rng.rand(max)` so stray `rand(...)` calls in Essentials/custom scripts cannot desync! Always restores original `rand` in `ensure`.

2. **`mod/MultiZ/core/battle/serializer.rb`**
   - `module MultiZ::Battle::Serializer`
   - `serialize_trainer(trainer)`: returns JSON-safe Hash:
     ```ruby
     {
       "name"        => trainer.name.to_s,
       "id"          => trainer.id.to_i,
       "trainertype" => trainer.trainertype.to_i,
       "outfit"      => (trainer.respond_to?(:outfit) ? trainer.outfit.to_i : 0),
       "metaID"      => (trainer.respond_to?(:metaID) ? trainer.metaID.to_i : 0),
       "badges"      => (trainer.badges.is_a?(Array) ? trainer.badges.map { |b| !!b } : [])
     }
     ```
   - `deserialize_trainer(hash)`: constructs a `PokeBattle_Trainer` (using `adapter` or `PokeBattle_Trainer.new(name, trainertype)`) and restores `id`, `outfit`, `metaID`, `badges`.
   - `serialize_pokemon(pkmn)`: returns JSON-safe Hash capturing all Essentials v16–v17 battle-relevant attributes:
     - `species`, `level`, `exp`, `name`, `personalID`, `trainerID`, `form` (read via `pkmn.form rescue 0`), `hp`, `status`, `statusCount`, `item`, `happiness`, `pokerus`, `ballused`, `ot`, `otgender`, `language`, `abilityflag`, `genderflag`, `natureflag`, `shinyflag`, `eggsteps`, `iv` (Array of 6 ints), `ev` (Array of 6 ints), `moves` (Array of `{ "id" => m.id.to_i, "pp" => m.pp.to_i, "ppup" => m.ppup.to_i }`).
     - Also preserves optional custom ivars if simple JSON scalars (e.g. `forcedForm` if defined).
   - `deserialize_pokemon(hash)`: constructs a fresh `PokeBattle_Pokemon` (or compatible stub in unit tests), restores every field, rebuilds `PBMove` objects (with exact `ppup` & `pp`), calls `calcStats`, and clamps `hp`.
   - `serialize_party(party)` / `deserialize_party(arr)`.
   - `prepare_party_for_rules(party, rules)`:
     - Deep-clones via serialize->deserialize (or `Marshal.load(Marshal.dump(party))` when available) so original party is NEVER mutated.
     - Filters out eggs (`egg?` / `isEgg?`).
     - Heals every Pokémon (`heal`, restoring full HP/PP/status and clearing Mega/Primal form if needed).
     - Applies `rules["level_mode"]`:
       - `"flat50"`: sets level to 50 (recalculating exp via `PBExperience.pbGetStartExperience(50, growthrate)` if `PBExperience` exists, calling `calcStats` and `heal`).
       - `"flat100"`: sets level to 100 (same).
       - `"actual"`: keeps current level.
   - `party_summary(party_hashes)`: returns lightweight preview array `[ { "species" => ..., "level" => ..., "form" => ..., "item" => ..., "genderflag" => ..., "shinyflag" => ..., "name" => ... }, ... ]` for Team Preview.

3. **`mod/MultiZ/core/battle/sandbox.rb`**
   - `class MultiZ::Battle::Sandbox`
   - `initialize(adapter)`
   - `with_sandbox(rules) { ... }`:
     - Snapshots:
       - `$Trainer.party` (deep clone via `Marshal.dump`)
       - `$Trainer.money` (if `$Trainer`)
       - `$PokemonBag` (deep clone via `Marshal.dump` if `$PokemonBag`)
       - `$PokemonGlobal.nuzlocke` (if defined, temporarily set `false` during PvP so `heal` works and no permadeath triggers)
       - Adapter-specific snapshot via `adapter.snapshot_adventure_state` (e.g., Pokémon Z's `$game_variables[234]`, switches 824/825, `$PokemonGlobal.nextBattle*`).
     - Yields inside `begin ... ensure`.
     - In `ensure`: unconditionally restores `$Trainer.party`, `$Trainer.money`, `$PokemonBag`, `$PokemonGlobal.nuzlocke`, and calls `adapter.restore_adventure_state(snap)` — even on exception, disconnect, or desync!

4. **`mod/MultiZ/core/battle/pvp_battle.rb`**
   - Defines `MultiZ::Battle::PvPDisconnectError < StandardError` and `MultiZ::Battle::PvPDesyncError < StandardError`.
   - Defines `MultiZ::Battle::StateHasher`:
     - `canonical_snapshot(battle, is_host)`: extracts canonical ordered state where side `0` is ALWAYS Host and side `1` is ALWAYS Guest:
       - `turn`: `battle.turncount`
       - `sides`: `[host_side, guest_side]`, each with:
         - `active`: active battlers in slot order `[slot0, slot1]` -> `{ "species", "hp", "totalhp", "status", "statusCount", "fainted", "form", "item", "stages" }`
         - `party`: `[ { "species", "hp", "totalhp", "status", "fainted" }, ... ]`
     - `hash_snapshot(snapshot)`: returns hex `Zlib.crc32(MultiZ::JSON.dump(snapshot))` (`"%08x"`).
     - `write_desync_log(turn, local_hash, remote_hash, local_snap, remote_summary)`: writes `MultiZ/logs/desync_<YYYYMMDD_HHMMSS>_t<turn>.log`.
   - Defines `MultiZ::Battle::PvPBattle` (inherits from `PokeBattle_Battle` when `defined?(PokeBattle_Battle)`, plus clean mixin `PvPBattleMethods` so core lockstep logic can also be unit-tested cleanly without RGSS graphics!):
     - Constructor / initializer accepts: `(scene, p1, p2, player, opponent, session, rules, rng_seed, adapter)`.
     - Sets `@internalbattle = false` (disables EXP gain, money gain, capture, and triggers trainer forfeit behavior — while explicitly allowing Bag items when `rules["bag_items"] == true`!).
     - Sets `@doublebattle = (rules["format"] == "doubles")`, `@shiftStyle = false`, `@cantescape = false`.
     - **Deterministic RNG**:
       - `@pvp_rng = MultiZ::Battle::RNG.new(rng_seed)`
       - `pbRandom(x)` -> `@pvp_rng.rand(x)`
       - `pbAIRandom(x)` -> `@pvp_rng.rand(x)`
       - Wraps `pbStartBattleCore` / `pbAttackPhase` / `pbEndOfRoundPhase` with `RNG.with_deterministic_kernel_rand(@pvp_rng)` AND `adapter.with_battle_rules(rules, self)`.
     - **Perspective-symmetric canonical ordering**:
       - Helper `canonical_battler_indices`: returns `@session.host? ? [0, 1, 2, 3] : [1, 0, 3, 2]`.
       - Overrides `pbPriority(ignorequickclaw = false, log = false)` so Quick Claw checks and speed-tie bubble-sort iterate in `canonical_battler_indices` order, guaranteeing identical speed-tie resolution on Host and Guest!
     - **Turn Command Exchange (`pbCommandPhase`)**:
       - Local player picks commands for local indices (`[0]` in Singles, `[0, 2]` in Doubles).
       - **Turn timer**: if `rules["turn_timer"] > 0`, tracks deadline during command input; updates scene timer overlay if available; on expiration, automatically chooses a legal move (`pbAutoChooseMove` or first usable move) so the turn never hangs.
       - **Bag items**: if `rules["bag_items"]` is true, allows `cmd == 1` even though `@internalbattle == false`; if false, displays disallowed message.
       - **Forfeit (`pbRun`)**: asks confirmation (`MultiZ::I18n.t(:forfeit_confirm)`); if confirmed, sends `Msg::FORFEIT`, sets `@decision = 2` (local loss), returns `1`.
       - Encodes local choices into wire payload:
         ```ruby
         {
           "turn" => @turncount,
           "cmds" => [
             # For each local slot (0, and 2 in doubles):
             # { "slot" => 0, "kind" => 1|2|3|0, "idx" => move_or_party_or_item_id, "target" => target_idx, "mega" => true|false }
           ]
         }
         ```
       - Sends `Msg::TURN_CMD` and enters non-blocking wait loop (`Graphics.update`, `Input.update`, `session.poll`, showing waiting message) until peer's `Msg::TURN_CMD` for `@turncount` arrives, OR `Msg::FORFEIT` arrives (sets `@decision = 1`, displays `peer_forfeited`), OR disconnect (`raise PvPDisconnectError`).
       - Applies peer's commands to opponent indices (`1`, and `3` in Doubles):
         - Target mapping: if `target >= 0`, map via `target ^ 1` (flips `0<->1`, `2<->3`)!
         - `kind == 1` (Fight): registers move (`idx == -1` -> `pbAutoChooseMove(opp_slot, false)`, else `pbRegisterMove(opp_slot, idx, false)` + `pbRegisterTarget(opp_slot, mapped_target)` if `target >= 0`). If `mega == true`, calls `pbRegisterMegaEvolution(opp_slot)`.
         - `kind == 2` (Switch): calls `pbRegisterSwitch(opp_slot, idx)`.
         - `kind == 3` (Bag Item): registers opponent item choice `@choices[opp_slot] = [3, idx, target_party_idx, -1]` (handled cleanly without touching local `$PokemonBag`).
     - **Faint / Mid-turn Switch Exchange (`pbSwitch` / `pbSwitchInBetween`)**:
       - When a local battler must switch in: local player chooses party index (with turn timer fallback to first healthy non-active Pokémon), sends `Msg::SWITCH_CMD { "slot" => local_slot, "party_index" => chosen }`.
       - When an opponent battler must switch in: waits non-blockingly for `Msg::SWITCH_CMD` (or `Msg::FORFEIT` / disconnect), returns peer's `party_index`.
       - When BOTH sides need to replace fainted Pokémon in the same `pbSwitch` pass: local picks first, sends `Msg::SWITCH_CMD`, waits for peer's `Msg::SWITCH_CMD`, and sends out in canonical side order (`host? ? local_then_opp : opp_then_local`) so switch-in abilities (Intimidate, Weather, etc.) trigger in identical order on both clients!
     - **Per-Turn State Checksum (`pbEndOfRoundPhase`)**:
       - After `super` completes end-of-round effects (and if `@decision == 0`):
       - Computes `snap = StateHasher.canonical_snapshot(self, @session.host?)` and `h = StateHasher.hash_snapshot(snap)`.
       - Sends `Msg::CHECKSUM { "turn" => @turncount, "hash" => h, "summary" => snap }`.
       - Waits non-blockingly for peer's `Msg::CHECKSUM` for `@turncount`.
       - If `peer_hash != h`: writes desync log via `StateHasher.write_desync_log`, raises `PvPDesyncError.new("Turn #{@turncount} checksum mismatch")`.
   - `MultiZ::Battle::Runner.run(session, rules, local_party_dto, remote_party_dto, remote_trainer_dto, rng_seed, adapter)`:
     - Runs inside `Sandbox.new(adapter).with_sandbox(rules)`.
     - Builds opponent `PokeBattle_Trainer`, deserializes both parties, creates scene + `PvPBattle` via `adapter.create_battle(...)`, runs battle animation & `pbStartBattle(true)`.
     - Returns result hash `{ :status => :win | :lose | :draw | :forfeit_local | :forfeit_peer | :disconnected | :desync, :turn => ..., :error => ... }`.

---

### Workstream B — Game Adapters & Loader (`mod/MultiZ/adapters/*` + `mod/MultiZ/loader.rb`)

Files owned exclusively by Workstream B:
1. **`mod/MultiZ/adapters/base.rb`**
   - `class MultiZ::Adapters::Base`
   - Contract methods:
     - `game_id` -> String (e.g. `"essentials_v16"`, `"pokemon_z"`)
     - `game_name` -> String (e.g. `"Pokémon Essentials"`, `"Pokémon Z"`)
     - `detect?` -> Boolean
     - `default_language` -> `:es` or `:en`
     - `extra_rule_definitions` -> Array of `{ :key => String, :label_key => Symbol, :default => Boolean }` (shown in Host rules menu!)
     - `install_pause_menu_hook!` -> hooks the game's pause menu to add "Combate PvP" / "PvP Battle" entry calling `MultiZ::UI::LobbyScene.start`
     - `snapshot_adventure_state` -> Hash
     - `restore_adventure_state(snap)` -> void
     - `with_battle_rules(rules, battle) { ... }` -> applies adapter-specific battle rules (e.g. symmetric no-crits, inverse battle) and cleans up in `ensure`
     - `create_battle(scene, p1, p2, player, opponent, session, rules, rng_seed)` -> instantiates `MultiZ::Battle::PvPBattle` with adapter-specific args (like `inverse` flag in Pokémon Z)
     - `new_battle_scene` -> returns `pbNewBattleScene` (or `PokeBattle_Scene.new`)
     - `battle_bgm` -> returns BGM filename/object for PvP battles (safe fallback)

2. **`mod/MultiZ/adapters/essentials_v16.rb`**
   - `class MultiZ::Adapters::EssentialsV16 < MultiZ::Adapters::Base`
   - `game_id` = `"essentials_v16"`, `detect?` = `true` (fallback adapter).
   - Hooks standard `PokemonMenu#pbStartPokemonMenu` (from `PScreen_PauseMenu`) cleanly using alias/redefinition to inject a `"Combate PvP"` / `"PvP Battle"` command right before Save/Options without breaking existing menu entries or `$PokemonTemp.menuLastChoice`.
   - Snapshots/restores `$PokemonGlobal.nextBattleBGM`, `nextBattleME`, `nextBattleBack`, `partner` (temporarily clears `$PokemonGlobal.partner` during PvP so partner NPC doesn't interfere!).

3. **`mod/MultiZ/adapters/pokemon_z.rb`**
   - `class MultiZ::Adapters::PokemonZ < MultiZ::Adapters::EssentialsV16`
   - `detect?`: returns `true` if `defined?(DP_PauseMenu)` or `defined?(POKEBATTLE_POINTS_VARIABLE)` or (`defined?(CRIT_OVERRIDE_SWITCH)` && `File.exist?("mkxp.json")`).
   - `game_id` = `"pokemon_z"`, `game_name` = `"Pokémon Z"`, `default_language` = `:es`.
   - `extra_rule_definitions`:
     - `{ :key => "inverse", :label_key => :rules_inverse, :default => false }`
     - `{ :key => "no_crits", :label_key => :rules_no_crits, :default => false }`
   - `install_pause_menu_hook!`:
     - Hooks `DP_PauseMenu` (from `Menu Mejorado`) cleanly:
       - Adds `["PvP", "pokemonA", "pokemonB", proc { ... }]` to `@options` (adjusting row spacing from `48` to `44` px when `@options.size >= 8` so all 8 entries fit within 384px height without clipping, and adjusting selector/mouse click math consistently!).
       - Also binds `Input::F7` (or `Input::L` if pressed) inside `DP_PauseMenu#main` as a quick shortcut to open `MultiZ::UI::LobbyScene.start`!
     - Also hooks `PokemonMenu` via `super` as fallback if a save uses standard menu.
   - `snapshot_adventure_state` / `restore_adventure_state(snap)`:
     - Calls `super`, PLUS snapshots & restores:
       - `$game_variables[POKEBATTLE_POINTS_VARIABLE]` (variable 234 — `Sistema de Puntos`)
       - `$game_switches[CRIT_OVERRIDE_SWITCH]` (824) and `$game_switches[FIXED_DMG_OVERRIDE_SWITCH]` (825)
     - Temporarily forces switches 824 & 825 to `false` during PvP so story switches can NEVER desync PvP!
   - `with_battle_rules(rules, battle)`:
     - Sets a thread/module flag `MultiZ::Adapters::PokemonZ.active_pvp_no_crits = !!rules["adapter_options"]["no_crits"]`.
     - Patches `PokeBattle_Move#pbIsCritical?` (once, guarded by `unless defined?(@multiz_crit_patched)`) so when `active_pvp_no_crits` is true, returns `false` **symmetrically for BOTH sides** (fixing `Anticriticos`'s one-sided player check!).
     - Patches `PokeBattle_Scene#pbTrainerBattleSuccess` & `PokeBattle_Battler#pbFaint` guard (or relies on snapshot/restore of `$game_variables[234]` + `active_pvp_battle` flag) so `Sistema de Puntos` never mutates progress during PvP.
   - `create_battle(...)`:
     - Passes `inverse = !!rules["adapter_options"]["inverse"]` cleanly to `PvPBattle` (supporting Pokémon Z's `Combate Inverso` 6-arg `PokeBattle_Battle#initialize(scene, p1, p2, player, opponent, inverse=false)`!).

4. **`mod/MultiZ/loader.rb`**
   - Defines `MultiZ.load_file(rel_path)`, `MultiZ.adapter`, `MultiZ.config`, `MultiZ.boot!`.
   - Loads in exact dependency order:
     1. `core/compat.rb`
     2. `core/version.rb`
     3. `core/i18n.rb`
     4. `core/config.rb`
     5. `core/net/winsock.rb`
     6. `core/net/transport.rb`
     7. `core/protocol/messages.rb`
     8. `core/protocol/session.rb`
     9. `core/battle/rng.rb`
     10. `core/battle/serializer.rb`
     11. `core/battle/sandbox.rb`
     12. `core/battle/pvp_battle.rb`
     13. `adapters/base.rb`
     14. `adapters/essentials_v16.rb`
     15. `adapters/pokemon_z.rb`
     16. `core/ui/helpers.rb`
     17. `core/ui/team_preview.rb`
     18. `core/ui/lobby_scene.rb`
   - Loads config, selects first matching adapter (`PokemonZ` before `EssentialsV16`), installs pause menu hook, logs successful boot to `MultiZ/logs/multiz.log`.

---

### Workstream C — Lobby UI, Rules Menu, Team Preview & Session Flow (`mod/MultiZ/core/ui/*`)

Files owned exclusively by Workstream C:
1. **`mod/MultiZ/core/ui/helpers.rb`**
   - `module MultiZ::UI::Helpers`
   - `enter_text(prompt, initial = "", max_len = 64)`: uses Essentials `pbEnterText(prompt, 0, max_len, initial)` (with safe fallback if unavailable).
   - `show_message(text)`: uses `Kernel.pbMessage(text)`.
   - `confirm?(text)`: uses `Kernel.pbConfirmMessage(text)`.
   - `show_commands(title, commands, default_idx = 0)`: displays a clean Essentials command window (`Kernel.pbMessage` + `pbShowCommands` or dedicated `Window_CommandPokemon`) returning chosen index or `-1` on B/Cancel.
   - `wait_loop(message, timeout_sec = nil) { |elapsed| ... }`:
     - Opens a non-blocking Essentials message window (`Kernel.pbCreateMessageWindow`, `letterbyletter = false`) with `text = message`.
     - Pumps `Graphics.update` + `Input.update` every frame.
     - If `Input.trigger?(Input::B)`: returns `:cancelled`.
     - If `timeout_sec && elapsed >= timeout_sec`: returns `:timeout`.
     - Yields `elapsed` to block; when block returns non-nil value (e.g. `:done`, socket, message, `:disconnected`), disposes window and returns that value!
   - `class TimerHUD`:
     - Optional lightweight corner overlay (`Window_UnformattedTextPokemon` or `Sprite` bitmap at top-right, z = 999999) showing `"Tiempo: 45s"` / `"Time: 45s"`, updated only when integer seconds change, with safe `dispose`.

2. **`mod/MultiZ/core/ui/team_preview.rb`**
   - `class MultiZ::UI::TeamPreview`
   - `self.select_order(local_party_hashes, remote_party_summary, team_size, peer_name)`:
     - Shows opponent's team summary (species names + levels, using `PBSpecies.getName(species)` if available).
     - Lets player pick `count = [team_size, local_party_hashes.length].min` Pokémon in exact lead/battle order from their active party (without duplicates), or cancel (returns `nil`).
     - Returns Array of selected indices (e.g. `[2, 0, 4]`).

3. **`mod/MultiZ/core/ui/lobby_scene.rb`**
   - `class MultiZ::UI::LobbyScene`
   - `self.start`:
     - Validates `$Trainer && $Trainer.party && $Trainer.party.any? { |p| !p.egg? }` (else shows `:err_no_pokemon`).
     - Main menu loop:
       1. Host Room (`cmd_host`)
       2. Join Room (`cmd_join`)
       3. Toggle Language (`ES` / `EN`, saved to config!)
       4. Back (`cmd_cancel`)
   - **Host flow**:
     - Prompts TCP port (default `config.last_port`), validates `1024..65535`, saves to config.
     - Opens `TCPServerSocket.open(port)`.
     - Non-blocking `wait_loop` calling `server.accept_nonblock` until Guest connects or user presses B/Esc. Closes listening server once accepted (or cancelled).
     - Creates `Transport` + `Session.new(:host, transport, local_meta)`.
     - Runs `run_handshake(session)` (checks `protocol_version`, warns and asks confirmation on `game_mismatch`).
     - Enters **Session Match Loop** (supports quick rematch without reconnecting!):
       - Host configures rules in interactive menu (Format Singles/Doubles, Level Actual/50/100, Bag Items, Team Preview, Team Size 3/4/6, Turn Timer Off/30/60/90, plus every toggle from `adapter.extra_rule_definitions`, Start Battle, Disconnect). Saves chosen rules as defaults in `config`.
       - Validates Host has enough non-egg Pokémon (`>= 2` if doubles).
       - Sends `Msg::RULES_PROPOSE` -> waits for Guest `Msg::RULES_RESPONSE` (`accepted: true/false`).
       - Runs **Team Sync & Optional Team Preview**:
         - Prepares sanitized party DTO via `Serializer.prepare_party_for_rules`.
         - Exchanges `Msg::PARTY_OFFER` (full party DTOs + trainer DTO).
         - If `rules["team_preview"]`: both run `TeamPreview.select_order`, send `Msg::TEAM_SELECTED { "indices" => [...] }`, wait for peer's selection, reorder both parties accordingly.
       - Host generates 32-bit `rng_seed`, sends `Msg::BATTLE_START { "rng_seed" => seed, "rules" => rules, "host_indices" => ..., "guest_indices" => ... }`.
       - Launches `MultiZ::Battle::Runner.run(...)`.
       - Displays outcome (`:battle_win`, `:battle_lose`, `:battle_draw`, `:peer_forfeited`, `:you_forfeited`, `:peer_disconnected`, `:desync_detected`).
       - If still connected, prompts **Quick Rematch** (`Msg::REMATCH_REQ` / `Msg::REMATCH_ACK`) -> loops back to Host rules menu or disconnects cleanly!
   - **Guest flow**:
     - Prompts Host IP (default `config.last_ip`) and Port (default `config.last_port`), saves to config.
     - Connects via `TCPClientSocket.connect_nonblock(ip, port)` + `wait_loop` calling `sock.check_connected` (cancellable!).
     - Creates `Transport` + `Session.new(:guest, transport, local_meta)`.
     - Runs `run_handshake(session)`.
     - Enters **Session Match Loop**:
       - Waits non-blockingly for `Msg::RULES_PROPOSE`.
       - Shows formatted rules summary and asks confirmation (`guest_confirm_rules`); validates own party size (`>= 2` if doubles); sends `Msg::RULES_RESPONSE`.
       - Exchanges `Msg::PARTY_OFFER`, optional `TeamPreview` + `Msg::TEAM_SELECTED`, waits for `Msg::BATTLE_START`.
       - Launches `MultiZ::Battle::Runner.run(...)`.
       - Shows outcome + Quick Rematch prompt -> loops or disconnects cleanly!

---

### Workstream D — Installers, Automated Test Suite & Documentation (`installers/*`, `tests/*`, `README.md`)

Files owned exclusively by Workstream D:
1. **`installers/install.sh` & `installers/uninstall.sh`** (Linux / macOS / Wine):
   - Accepts target game directory as `$1` (auto-detects Pokémon Z at `$HOME/.wine-lostie/drive_c/users/$USER/LostieLauncher/Pokémon Z` if omitted and present, else prompts/prints usage).
   - Verifies target contains `Game.exe` and `mkxp.json`.
   - Copies `mod/MultiZ/` -> `<GameDir>/MultiZ/`.
   - Backs up `<GameDir>/mkxp.json` to `<GameDir>/mkxp.json.multiz.bak` (only if backup doesn't already exist, so re-installing preserves the pristine original!).
   - Safely injects `"preloadScript": ["MultiZ/preload.rb"]` into `<GameDir>/mkxp.json` preserving all JSONC `//` comments (and migrating any legacy `"customScript": "MultiZ/boot.rb"` line idempotently).
   - `uninstall.sh`: restores `mkxp.json.multiz.bak` -> `mkxp.json` and removes `<GameDir>/MultiZ/` (optionally keeping logs or cleaning completely).
2. **`installers/install.bat` & `installers/uninstall.bat`** (Windows):
   - Accepts target game directory as `%~1` or prompts interactively (drag-and-drop folder onto `.bat` works!).
   - Uses built-in PowerShell (no Python/Ruby required on Windows!) to backup `mkxp.json` -> `mkxp.json.multiz.bak`, copy `mod\MultiZ` -> `<GameDir>\MultiZ`, and cleanly patch `"preloadScript": ["MultiZ/preload.rb"]` preserving JSONC comments.
   - `uninstall.bat`: restores `mkxp.json.multiz.bak` and deletes `<GameDir>\MultiZ`.
3. **`tests/test_core.rb`**:
   - Standalone Ruby test suite (no external gems, works on Ruby 3.3 AND Ruby 1.8.7!).
   - Tests:
     - `MultiZ::JSON` roundtrip (nested hashes, arrays, escapes, UTF-8 Spanish accents `Pokémon`, numbers, booleans, null, parse errors).
     - `MultiZ::Version.compute_fingerprint` determinism & change detection.
     - `MultiZ::I18n` ES/EN substitution & toggle.
     - `MultiZ::Config` save/load roundtrip in tmpdir.
     - `MultiZ::Net::TCPServerSocket` + `TCPClientSocket` + `Transport` real loopback framing (multiple messages, large payloads, partial reads, heartbeat, clean BYE disconnect).
     - `MultiZ::Protocol::Session` full Host↔Guest handshake (matching versions + protocol mismatch error + game fingerprint mismatch warning).
4. **`tests/test_battle_sync.rb`**:
   - Tests:
     - `MultiZ::Battle::RNG` determinism across identical seeds, distribution bounds, `with_deterministic_kernel_rand` interception & restoration.
     - `MultiZ::Battle::Serializer` roundtrip of Trainer + Party + Flat Lv. 50 / Flat Lv. 100 normalization + egg filtering + immutability of original party.
     - `MultiZ::Battle::Sandbox` state restoration on normal exit AND on exception (including Pokémon Z `$game_variables[234]` and switches 824/825!).
     - `MultiZ::Battle::StateHasher` perspective symmetry (Host side 0/1 vs Guest side 1/0 produce the **exact same canonical hash**!) + desync log creation.
     - **Simulated 2-client PvP turn loop** over real loopback TCP sockets verifying command exchange, target index flipping (`target ^ 1`), simultaneous faint switch canonical ordering, forfeit handling, and matching turn checksums!
   - Also a `tests/check_ruby18_syntax.rb` linter script that scans all `mod/MultiZ/**/*.rb` files for forbidden Ruby 1.9+ syntax (`key: val`, `->`, `&.`).
5. **`README.md`**:
   - Clear Spanish documentation: qué es Multi-Z, requisitos (PC Windows/Linux, LAN/Tailscale/Radmin), instalación/desinstalación rápida, cómo jugar Host/Invitado, reglas soportadas, solución de problemas (`MultiZ/logs/`), y guía breve para añadir un adaptador a otros fangames de Pokémon Essentials.

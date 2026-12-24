#===============================================================================
# MultiZ/core/battle/pvp_battle.rb
# Deterministic lockstep PvP battle engine for Pokémon Essentials v16-v17
# (including Pokémon Z inverse battle / anti-crit adapter hooks), per-turn
# canonical state checksum verification, desync diagnostics, and Battle Runner.
#===============================================================================

begin
  require "zlib" unless defined?(Zlib)
rescue LoadError
end

module MultiZ
  module Battle
    # Inherit from Exception (NOT StandardError) so Essentials' PBDebug.logonerr
    # bare `rescue` blocks cannot swallow disconnects/desyncs and trap the battle loop!
    class PvPDisconnectError < Exception; end
    class PvPDesyncError < Exception; end
    class TurnTimerExpired < Exception; end

    #===========================================================================
    # Canonical perspective-symmetric state hasher & desync diagnostic logger.
    # Side 0 is ALWAYS Host; Side 1 is ALWAYS Guest.
    # Uses sorted-key canonical JSON so hashes match identically across Ruby
    # 1.8.7 (unordered hashes) and Ruby 3.x.
    #===========================================================================
    module StateHasher
      def self.canonical_snapshot(battle, is_host)
        if is_host
          host_active_idx  = [0, 2]
          guest_active_idx = [1, 3]
          host_party       = battle.party1
          guest_party      = battle.party2
        else
          host_active_idx  = [1, 3]
          guest_active_idx = [0, 2]
          host_party       = battle.party2
          guest_party      = battle.party1
        end

        {
          "turn"  => battle.turncount.to_i,
          "sides" => [
            {
              "active" => host_active_idx.map { |i| extract_battler(battle.battlers[i]) },
              "party"  => extract_party(host_party)
            },
            {
              "active" => guest_active_idx.map { |i| extract_battler(battle.battlers[i]) },
              "party"  => extract_party(guest_party)
            }
          ]
        }
      end

      def self.extract_battler(b)
        if b.nil?
          return {
            "species"     => 0,
            "hp"          => 0,
            "totalhp"     => 0,
            "status"      => 0,
            "statusCount" => 0,
            "fainted"     => true,
            "form"        => 0,
            "item"        => 0,
            "stages"      => []
          }
        end

        hp_val = b.respond_to?(:hp) ? b.hp.to_i : 0
        fainted = if b.respond_to?(:isFainted?)
                    !!b.isFainted?
                  elsif b.respond_to?(:fainted?)
                    !!b.fainted?
                  else
                    hp_val <= 0
                  end

        form_val = 0
        begin
          form_val = b.respond_to?(:form) ? (b.form || 0).to_i : 0
        rescue Exception
          form_val = 0
        end

        stages_val = []
        if b.respond_to?(:stages) && b.stages.is_a?(Array)
          stages_val = b.stages.map { |s| s.to_i }
        end

        {
          "species"     => (b.respond_to?(:species) ? b.species.to_i : 0),
          "hp"          => hp_val,
          "totalhp"     => (b.respond_to?(:totalhp) ? b.totalhp.to_i : 0),
          "status"      => (b.respond_to?(:status) ? b.status.to_i : 0),
          "statusCount" => (b.respond_to?(:statusCount) ? b.statusCount.to_i : 0),
          "fainted"     => fainted,
          "form"        => form_val,
          "item"        => (b.respond_to?(:item) ? b.item.to_i : 0),
          "stages"      => stages_val
        }
      end

      def self.extract_party(party)
        return [] unless party.is_a?(Array)
        party.map do |p|
          if p.nil?
            {
              "species" => 0,
              "hp"      => 0,
              "totalhp" => 0,
              "status"  => 0,
              "fainted" => true
            }
          else
            hp_val = p.respond_to?(:hp) ? p.hp.to_i : 0
            fainted = if p.respond_to?(:isFainted?)
                        !!p.isFainted?
                      elsif p.respond_to?(:fainted?)
                        !!p.fainted?
                      else
                        hp_val <= 0
                      end
            {
              "species" => (p.respond_to?(:species) ? p.species.to_i : 0),
              "hp"      => hp_val,
              "totalhp" => (p.respond_to?(:totalhp) ? p.totalhp.to_i : 0),
              "status"  => (p.respond_to?(:status) ? p.status.to_i : 0),
              "fainted" => fainted
            }
          end
        end
      end

      # Deterministic JSON dump with sorted keys for Ruby 1.8.7 / 3.x parity.
      def self.canonical_json(obj)
        case obj
        when Hash
          keys = obj.keys.map { |k| [k.to_s, k] }.sort { |a, b| a[0] <=> b[0] }
          pairs = keys.map do |pair|
            "#{MultiZ::JSON.dump_string(pair[0])}:#{canonical_json(obj[pair[1]])}"
          end
          "{" + pairs.join(",") + "}"
        when Array
          "[" + obj.map { |v| canonical_json(v) }.join(",") + "]"
        else
          MultiZ::JSON.dump(obj)
        end
      end

      def self.crc32(str)
        if defined?(Zlib)
          return Zlib.crc32(str) & 0xFFFFFFFF
        end
        # Pure-Ruby IEEE 802.3 CRC32 fallback
        crc = 0xFFFFFFFF
        len = MultiZ.bytesize(str)
        i = 0
        while i < len
          byte = str.respond_to?(:getbyte) ? str.getbyte(i) : str[i]
          crc ^= byte
          8.times do
            if (crc & 1) != 0
              crc = (crc >> 1) ^ 0xEDB88320
            else
              crc = (crc >> 1)
            end
          end
          i += 1
        end
        (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF
      end

      def self.hash_snapshot(snapshot)
        sprintf("%08x", crc32(canonical_json(snapshot)))
      end

      def self.write_desync_log(turn, local_hash, remote_hash, local_snap, remote_summary)
        begin
          stamp = Time.now.strftime("%Y%m%d_%H%M%S")
          path = File.join(MultiZ.log_dir, "desync_#{stamp}_t#{turn.to_i}.log")
          File.open(path, "w") do |f|
            f.puts "=== Multi-Z PvP Desync Diagnostic ==="
            f.puts "Timestamp   : #{Time.now.strftime('%Y-%m-%d %H:%M:%S')}"
            f.puts "Turn        : #{turn.to_i}"
            f.puts "Local Hash  : #{local_hash}"
            f.puts "Remote Hash : #{remote_hash}"
            f.puts ""
            f.puts "--- Local Canonical Snapshot ---"
            f.puts canonical_json(local_snap)
            f.puts ""
            f.puts "--- Remote Canonical Snapshot ---"
            f.puts canonical_json(remote_summary)
          end
          path
        rescue Exception => e
          MultiZ.log("Failed to write desync log: #{e.message}")
          nil
        end
      end
    end

    #===========================================================================
    # Mixin containing all deterministic lockstep PvP battle logic so core
    # helpers and turn/switch/checksum loops can be unit-tested cleanly even
    # without RGSS / PokeBattle_Battle loaded.
    #===========================================================================
    module PvPBattleMethods
      attr_reader :session, :pvp_rules, :pvp_rng, :pvp_adapter
      attr_reader :pvp_forfeited_by, :pvp_desync_turn, :pvp_desync_log

      def init_pvp_state(session, rules, rng_seed, adapter = nil)
        @session           = session
        @pvp_rules         = MultiZ::Protocol.normalize_rules(rules)
        @pvp_rng           = MultiZ::Battle::RNG.new(rng_seed)
        @pvp_adapter       = adapter
        @pvp_forfeited_by  = nil
        @pvp_desync_turn   = nil
        @pvp_desync_log    = nil
        @pvp_rules_active  = false
        @pvp_timer_active  = false
        @pvp_timer_expired = false
        @pvp_in_subscene   = false
        @pvp_turn_deadline = nil
        @pvp_timer_hud     = nil
        @pvp_wait_overlay  = nil
        @pvp_last_poll_at  = 0.0
        @pvp_last_hud_sec  = nil
        @pvp_scene_hooked  = false

        @internalbattle = false
        @doublebattle   = (@pvp_rules["format"] == "doubles")
        @fullparty1     = false
        @fullparty2     = false
        @shiftStyle     = false
        @cantescape     = false
        @items          = nil
      end

      # Canonical battler index order: Host side (0, 2) ALWAYS precedes Guest
      # side (1, 3) on both clients.
      def canonical_battler_indices
        (@session && @session.host?) ? [0, 1, 2, 3] : [1, 0, 3, 2]
      end

      def local_battler_indices
        @doublebattle ? [0, 2] : [0]
      end

      def remote_battler_indices
        @doublebattle ? [1, 3] : [1]
      end

      # Canonical side-grouped order for simultaneous post-faint switch-ins:
      # Host's replacements always enter before Guest's replacements.
      def canonical_switch_order
        (@session && @session.host?) ? [0, 2, 1, 3] : [1, 3, 0, 2]
      end

      # Perspective flip for battler targets: 0<->1, 2<->3, negatives unchanged.
      def flip_target(target)
        return target unless target.is_a?(Integer) && target >= 0
        target ^ 1
      end

      # Maps peer's local slot (0 or 2) to opponent slot on this client (1 or 3).
      def local_to_remote_slot(slot)
        slot.to_i ^ 1
      end

      # Deterministic battle RNG hooks.
      def pbRandom(x)
        @pvp_rng.rand(x)
      end

      def pbAIRandom(x)
        @pvp_rng.rand(x)
      end

      # Disable EXP gain in PvP battles.
      def pbGainEXP
        # No EXP gained in sandboxed PvP
      end

      # Wrap battle core execution with deterministic Kernel#rand and adapter rules.
      def pbStartBattleCore(canlose)
        install_scene_frame_hook!
        with_pvp_execution_context do
          if defined?(super)
            super(true)
          else
            @decision
          end
        end
      end

      def pbAttackPhase
        with_pvp_execution_context do
          super if defined?(super)
        end
      end

      # Protect local $PokemonBag when executing an opponent's Bag Item.
      def pbUseItemOnPokemon(*args)
        user_battler = args[2]
        if user_battler && pbIsOpposing?(user_battler.index)
          with_protected_local_bag(args[0]) { super if defined?(super) }
        else
          super if defined?(super)
        end
      end

      def pbUseItemOnBattler(*args)
        user_battler = args[2]
        if user_battler && pbIsOpposing?(user_battler.index)
          with_protected_local_bag(args[0]) { super if defined?(super) }
        else
          super if defined?(super)
        end
      end

      def pbUseItemInBattle(*args)
        user_battler = args[2]
        if user_battler && pbIsOpposing?(user_battler.index)
          with_protected_local_bag(args[0]) { super if defined?(super) }
        else
          super if defined?(super)
        end
      end

      #=========================================================================
      # Deterministic canonical pbPriority(ignorequickclaw = false, log = false)
      # Evaluates Quick Claw / Custap Berry and resolves speed ties in
      # canonical_battler_indices order so Host and Guest always agree 100%.
      #=========================================================================
      def pbPriority(ignorequickclaw = false, log = false)
        return @priority if @usepriority && @priority

        trick_room = false
        if @field && @field.respond_to?(:effects) && defined?(PBEffects::TrickRoom)
          trick_room = (@field.effects[PBEffects::TrickRoom].to_i > 0)
        end
        @prioritytrickroom = trick_room

        entries = []
        canonical_battler_indices.each do |idx|
          b = @battlers[idx]
          next unless b
          next if b.respond_to?(:isFainted?) && b.isFainted?
          next if !b.respond_to?(:isFainted?) && b.respond_to?(:fainted?) && b.fainted?

          pri    = 0
          subpri = 0
          qc_triggered = false
          choice = @choices[idx]

          if choice && choice[0] == 1 && choice[2]
            move = choice[2]
            pri = compute_move_priority(b, move)

            # Quick Claw & Custap Berry (evaluated in canonical battler order!)
            if !ignorequickclaw && !b.isFainted?
              if battler_has_item?(b, :QUICKCLAW) && pbRandom(100) < 20
                subpri = 1
                qc_triggered = true
              elsif defined?(PBEffects::CustapBerry) && b.respond_to?(:effects) &&
                    b.effects[PBEffects::CustapBerry]
                subpri = 1
              end
            end

            # Stall / Lagging Tail / Full Incense move last in bracket
            if subpri == 0 && (battler_has_ability?(b, :STALL) ||
                               battler_has_item?(b, :LAGGINGTAIL) ||
                               battler_has_item?(b, :FULLINCENSE))
              subpri = -1
            end
          end

          spd = b.respond_to?(:pbSpeed) ? b.pbSpeed.to_i : (b.respond_to?(:speed) ? b.speed.to_i : 0)
          entries << {
            :battler => b,
            :pri     => pri,
            :subpri  => subpri,
            :speed   => spd,
            :qc      => qc_triggered
          }
        end

        # Deterministic bubble sort starting from canonical order
        n = entries.length
        if n > 1
          i = 0
          while i < n - 1
            j = 0
            while j < n - 1 - i
              a = entries[j]
              b = entries[j + 1]
              swap = false
              if a[:pri] != b[:pri]
                swap = (b[:pri] > a[:pri])
              elsif a[:subpri] != b[:subpri]
                swap = (b[:subpri] > a[:subpri])
              elsif a[:speed] != b[:speed]
                swap = trick_room ? (b[:speed] < a[:speed]) : (b[:speed] > a[:speed])
              else
                swap = (pbRandom(2) == 1)
              end
              if swap
                entries[j]     = b
                entries[j + 1] = a
              end
              j += 1
            end
            i += 1
          end
        end

        if log
          entries.each do |e|
            if e[:qc] && respond_to?(:pbDisplay)
              name = e[:battler].respond_to?(:pbThis) ? e[:battler].pbThis : "Pokémon"
              if defined?(PBItems) && defined?(PBItems::QUICKCLAW)
                item_name = PBItems.getName(PBItems::QUICKCLAW)
                pbDisplay("#{name}'s #{item_name} let it move first!")
              else
                pbDisplay("#{name}'s Quick Claw let it move first!")
              end
            end
          end
        end

        @priority = entries.map { |e| e[:battler] }
        @priority
      end

      #=========================================================================
      # Clean forfeit in PvP battles.
      #=========================================================================
      def pbRun(idxPokemon, duringBattle = false)
        return 0 if duringBattle
        confirmed = confirm_forfeit?
        if confirmed
          @session.send_msg(MultiZ::Protocol::Msg::FORFEIT, { "turn" => @turncount.to_i }) if @session
          @decision = 2
          @pvp_forfeited_by = :local
          show_battle_message(MultiZ::I18n.t(:you_forfeited))
          return 1
        end
        0
      end

      #=========================================================================
      # Command Phase: local input (with turn timer & bag rule), wire exchange
      # of Msg::TURN_CMD, target index flipping, and Mega Evolution sync.
      #=========================================================================
      def pbCommandPhase
        install_scene_frame_hook!

        @scene.pbBeginCommandPhase if @scene && @scene.respond_to?(:pbBeginCommandPhase)
        @scene.pbResetCommandIndices if @scene && @scene.respond_to?(:pbResetCommandIndices)

        # Reset choices ONLY for slots that can show commands or are fainted
        # (preserves locked multi-turn moves like Outrage / Fly / SolarBeam / Recharge).
        4.times do |i|
          if @battlers[i] && @battlers[i].respond_to?(:effects) && defined?(PBEffects::SkipTurn)
            @battlers[i].effects[PBEffects::SkipTurn] = false
          end
          can_show = !respond_to?(:pbCanShowCommands?) || pbCanShowCommands?(i)
          is_fainted = @battlers[i].nil? || @battlers[i].isFainted?
          if can_show || is_fainted
            if respond_to?(:pbClearChoice)
              pbClearChoice(i)
            else
              @choices[i] = [0, 0, nil, -1]
            end
          end
        end

        # Reset pending Mega Evolution selections for this round
        if defined?(@megaEvolution) && @megaEvolution.is_a?(Array)
          @megaEvolution.each do |side_arr|
            next unless side_arr.is_a?(Array)
            side_arr.each_with_index do |val, idx|
              side_arr[idx] = -1 if val.is_a?(Integer) && val >= 0
            end
          end
        end

        # Check early peer forfeit or disconnect
        return if check_peer_forfeit_or_disconnect!

        local_slots = local_battler_indices
        begin_turn_timer!
        begin
          pos = 0
          while pos < local_slots.length && @decision == 0
            slot = local_slots[pos]
            battler = @battlers[slot]
            if battler.nil? || battler.isFainted? || (respond_to?(:pbCanShowCommands?) && !pbCanShowCommands?(slot))
              pos += 1
              next
            end
            if @choices[slot] && @choices[slot][0].to_i != 0
              pos += 1
              next
            end

            raise TurnTimerExpired.new("Turn timer expired") if @pvp_timer_expired

            cmd = pbCommandMenu(slot)
            raise TurnTimerExpired.new("Turn timer expired") if @pvp_timer_expired
            if cmd == 0 # Fight
              if pvp_choose_fight_command(slot)
                pos += 1
              end
            elsif cmd != 0 && battler.respond_to?(:effects) && defined?(PBEffects::SkyDrop) &&
                  battler.effects[PBEffects::SkyDrop]
              show_battle_message("#{battler.pbThis(true)} no puede liberarse de Caída Libre!")
            elsif cmd == 1 # Bag
              if @pvp_rules["bag_items"]
                if pvp_choose_item_command(slot)
                  pos += 1
                end
              else
                show_battle_message(bag_disallowed_message)
              end
            elsif cmd == 2 # Pokémon (Switch)
              if respond_to?(:pbCanSwitch?) && !pbCanSwitch?(slot, -1, true)
                next
              end
              chosen = with_subscene_guard { pbSwitchPlayer(slot, false, true) }
              raise TurnTimerExpired.new("Turn timer expired") if @pvp_timer_expired
              if chosen >= 0 && pbRegisterSwitch(slot, chosen)
                pos += 1
              end
            elsif cmd == 3 # Run (Forfeit)
              if pbRun(slot) > 0
                break
              end
            elsif cmd == -1 # Cancel -> back to previous doubles slot
              if pos > 0
                pos -= 1
                prev_slot = local_slots[pos]
                if @choices[prev_slot] && @choices[prev_slot][0] == 3 &&
                   defined?($PokemonBag) && $PokemonBag && $PokemonBag.respond_to?(:pbCanStore?) &&
                   $PokemonBag.pbCanStore?(@choices[prev_slot][1])
                  $PokemonBag.pbStoreItem(@choices[prev_slot][1])
                end
                if respond_to?(:pbClearChoice)
                  pbClearChoice(prev_slot)
                else
                  @choices[prev_slot] = [0, 0, nil, -1]
                end
                clear_local_mega_registration(prev_slot)
              end
            end
          end
        rescue TurnTimerExpired
          @pvp_timer_expired = false
          hide_scene_command_windows!
          show_battle_message(MultiZ::I18n.t(:timer_expired))
          local_slots.each do |slot|
            battler = @battlers[slot]
            next if battler.nil? || battler.isFainted?
            next if respond_to?(:pbCanShowCommands?) && !pbCanShowCommands?(slot)
            next if @choices[slot] && @choices[slot][0].to_i != 0
            pvp_auto_pick_choice(slot)
          end
        ensure
          end_turn_timer!
        end

        return if @decision != 0

        # Send local turn commands and wait non-blockingly for peer's commands
        local_payload = encode_local_commands
        @session.send_msg(MultiZ::Protocol::Msg::TURN_CMD, local_payload)

        wait_msg = MultiZ::I18n.t(:waiting_peer_cmd, @session.peer_name)
        remote_payload = wait_for_peer_message(MultiZ::Protocol::Msg::TURN_CMD, wait_msg, @turncount.to_i)
        return if remote_payload == :forfeit || @decision != 0

        apply_remote_commands(remote_payload)
      end

      # Essentials v16 Fight selection (uses @scene.pbFightMenu + pbRegisterMove + pbChooseTarget).
      def pvp_choose_fight_command(slot)
        if respond_to?(:pbCanShowFightMenu?) && !pbCanShowFightMenu?(slot)
          pbAutoChooseMove(slot) if respond_to?(:pbAutoChooseMove)
          return true
        end
        if respond_to?(:pbAutoFightMenu) && pbAutoFightMenu(slot)
          return true
        end
        loop do
          move_idx = if @scene && @scene.respond_to?(:pbFightMenu)
                       @scene.pbFightMenu(slot)
                     else
                       -1
                     end
          if move_idx.nil? || move_idx < 0
            clear_local_mega_registration(slot)
            return false
          end
          next if respond_to?(:pbRegisterMove) && !pbRegisterMove(slot, move_idx)
          if @doublebattle && @battlers[slot] && @battlers[slot].respond_to?(:moves) &&
             @battlers[slot].respond_to?(:pbTarget) && defined?(PBTargets)
            thismove = @battlers[slot].moves[move_idx]
            target = thismove ? @battlers[slot].pbTarget(thismove) : -1
            if target == PBTargets::SingleNonUser
              chosen_target = @scene.pbChooseTarget(slot, target)
              next if chosen_target.nil? || chosen_target < 0
              pbRegisterTarget(slot, chosen_target) if respond_to?(:pbRegisterTarget)
            elsif defined?(PBTargets::UserOrPartner) && target == PBTargets::UserOrPartner
              chosen_target = @scene.pbChooseTarget(slot, target)
              next if chosen_target.nil? || chosen_target < 0 || (chosen_target & 1) == 1
              pbRegisterTarget(slot, chosen_target) if respond_to?(:pbRegisterTarget)
            end
          end
          return true
        end
      end

      # Essentials v16 Bag Item selection (pbItemMenu returns [item_id, target_idx]).
      def pvp_choose_item_command(slot)
        item = with_subscene_guard { pbItemMenu(slot) }
        raise TurnTimerExpired.new("Turn timer expired") if @pvp_timer_expired
        if item.is_a?(Array) && item[0].to_i > 0
          return !!pbRegisterItem(slot, item[0], item[1]) if respond_to?(:pbRegisterItem)
          @choices[slot] = [3, item[0].to_i, item[1].nil? ? -1 : item[1].to_i, -1]
          return true
        end
        false
      end

      # Encode local player's chosen commands for the wire protocol.
      def encode_local_commands
        cmds = []
        local_battler_indices.each do |slot|
          choice = @choices[slot] || [0, 0, nil, -1]
          kind   = choice[0].to_i
          idx    = 0
          target = -1
          extra  = -1
          mega   = false

          if kind == 1 # Fight
            idx    = choice[1].to_i
            target = choice[3].nil? ? -1 : choice[3].to_i
            mega   = local_mega_registered?(slot)
          elsif kind == 2 # Switch
            idx    = choice[1].to_i
            target = -1
          elsif kind == 3 # Bag Item
            idx    = choice[1].to_i
            target = choice[2].nil? ? -1 : choice[2].to_i
            extra  = choice[3].nil? ? -1 : choice[3].to_i
          end

          locked = @battlers[slot] && !@battlers[slot].isFainted? &&
                   respond_to?(:pbCanShowCommands?) && !pbCanShowCommands?(slot)

          entry = {
            "slot"   => slot,
            "kind"   => kind,
            "idx"    => idx,
            "target" => target,
            "mega"   => mega
          }
          entry["locked"] = true if locked
          entry["extra"] = extra if kind == 3
          cmds << entry
        end

        {
          "turn" => @turncount.to_i,
          "cmds" => cmds
        }
      end

      # Apply peer's wire commands to opponent battler slots (1, 3).
      def apply_remote_commands(remote_payload)
        cmds = (remote_payload && remote_payload["cmds"].is_a?(Array)) ? remote_payload["cmds"] : []
        cmds.each do |cmd|
          next unless cmd.is_a?(Hash)
          sender_slot = cmd["slot"].to_i
          opp_slot    = local_to_remote_slot(sender_slot)
          next if cmd["locked"] && @choices[opp_slot] && @choices[opp_slot][0].to_i != 0
          kind        = cmd["kind"].to_i
          idx         = cmd["idx"].to_i
          target      = cmd["target"].nil? ? -1 : cmd["target"].to_i
          mega        = !!cmd["mega"]

          case kind
          when 1 # Fight
            mapped_target = flip_target(target)
            if idx == -1
              if respond_to?(:pbAutoChooseMove)
                pbAutoChooseMove(opp_slot, false)
              else
                @choices[opp_slot] = [1, -1, @struggle, -1]
              end
            else
              if respond_to?(:pbRegisterMove)
                pbRegisterMove(opp_slot, idx, false)
              else
                mv = (@battlers[opp_slot] && @battlers[opp_slot].respond_to?(:moves)) ? @battlers[opp_slot].moves[idx] : nil
                @choices[opp_slot] = [1, idx, mv, -1]
              end
              if mapped_target >= 0
                if respond_to?(:pbRegisterTarget)
                  pbRegisterTarget(opp_slot, mapped_target)
                else
                  @choices[opp_slot][3] = mapped_target
                end
              end
            end
            if mega && respond_to?(:pbRegisterMegaEvolution)
              pbRegisterMegaEvolution(opp_slot)
            end
          when 2 # Switch
            if respond_to?(:pbRegisterSwitch)
              pbRegisterSwitch(opp_slot, idx)
            else
              @choices[opp_slot] = [2, idx, nil, -1]
            end
          when 3 # Bag Item (does not consume local $PokemonBag)
            extra = cmd["extra"].nil? ? -1 : cmd["extra"].to_i
            @choices[opp_slot] = [3, idx, target, extra]
          else
            @choices[opp_slot] = [0, 0, nil, -1]
          end
        end
      end

      #=========================================================================
      # Mid-turn single switch (U-turn, Volt Switch, Baton Pass, Eject Button).
      #=========================================================================
      def pbSwitchInBetween(index, lax, cancancel)
        if !pbIsOpposing?(index)
          chosen = -1
          begin_turn_timer!
          begin
            chosen = with_subscene_guard { pbSwitchPlayer(index, lax, cancancel) }
            if @pvp_timer_expired && chosen < 0
              chosen = pvp_first_usable_switch(index, [])
            end
          rescue TurnTimerExpired
            @pvp_timer_expired = false
            hide_scene_command_windows!
            show_battle_message(MultiZ::I18n.t(:timer_expired))
            chosen = pvp_first_usable_switch(index, [])
          ensure
            end_turn_timer!
          end
          if chosen >= 0
            @session.send_msg(MultiZ::Protocol::Msg::SWITCH_CMD, {
              "turn"        => @turncount.to_i,
              "slot"        => index,
              "party_index" => chosen
            })
          end
          return chosen
        else
          expected_sender_slot = local_to_remote_slot(index)
          wait_msg = MultiZ::I18n.t(:waiting_peer_switch, @session.peer_name)
          msg = wait_for_peer_switch(expected_sender_slot, wait_msg)
          return -1 if msg == :forfeit || @decision != 0
          return msg["party_index"].to_i
        end
      end

      #=========================================================================
      # Post-faint switch phase supporting single-side and simultaneous
      # dual-side faint replacements in canonical side order.
      #=========================================================================
      def pbSwitch(favorDraws = false)
        return if @decision > 0

        loop do
          p1_dead = party_all_fainted?(@party1)
          p2_dead = party_all_fainted?(@party2)
          if p1_dead && p2_dead
            @decision = 5
            return
          elsif p1_dead
            @decision = 2
            return
          elsif p2_dead
            @decision = 1
            return
          end

          local_need  = fainted_slots_needing_switch(local_battler_indices, @party1)
          remote_need = fainted_slots_needing_switch(remote_battler_indices, @party2)
          break if local_need.empty? && remote_need.empty?

          local_picks  = {}
          remote_picks = {}
          chosen_local_parties = []

          # 1. Local side picks replacements and immediately sends SWITCH_CMD
          if !local_need.empty?
            begin_turn_timer!
            begin
              local_need.each do |slot|
                chosen = choose_local_faint_replacement(slot, chosen_local_parties)
                if chosen >= 0
                  chosen_local_parties << chosen
                  local_picks[slot] = chosen
                  @session.send_msg(MultiZ::Protocol::Msg::SWITCH_CMD, {
                    "turn"        => @turncount.to_i,
                    "slot"        => slot,
                    "party_index" => chosen
                  })
                end
              end
            rescue TurnTimerExpired
              hide_scene_command_windows!
              show_battle_message(MultiZ::I18n.t(:timer_expired))
              local_need.each do |slot|
                next if local_picks.key?(slot)
                chosen = pvp_first_usable_switch(slot, chosen_local_parties)
                if chosen >= 0
                  chosen_local_parties << chosen
                  local_picks[slot] = chosen
                  @session.send_msg(MultiZ::Protocol::Msg::SWITCH_CMD, {
                    "turn"        => @turncount.to_i,
                    "slot"        => slot,
                    "party_index" => chosen
                  })
                end
              end
            ensure
              end_turn_timer!
            end
          end

          # 2. Wait non-blockingly for peer's SWITCH_CMD(s)
          remote_need.each do |opp_slot|
            expected_sender_slot = local_to_remote_slot(opp_slot)
            wait_msg = MultiZ::I18n.t(:waiting_peer_switch, @session.peer_name)
            msg = wait_for_peer_switch(expected_sender_slot, wait_msg)
            return if msg == :forfeit || @decision != 0
            target_opp_slot = local_to_remote_slot(msg["slot"].to_i)
            remote_picks[target_opp_slot] = msg["party_index"].to_i
          end

          # 3. Send out all replacements in canonical side order so entry
          # hazards and switch-in abilities trigger identically on both clients.
          switched = []
          canonical_switch_order.each do |idx|
            party_idx = local_picks.key?(idx) ? local_picks[idx] : remote_picks[idx]
            next if party_idx.nil?
            execute_pvp_switch_in(idx, party_idx)
            switched << idx
          end

          if !switched.empty? && respond_to?(:pbPriority)
            @usepriority = false
            prio = pbPriority(true)
            prio.each do |b|
              if b && switched.include?(b.index) && b.respond_to?(:pbAbilitiesOnSwitchIn)
                b.pbAbilitiesOnSwitchIn(true)
              end
            end
          end

          break if switched.empty?
        end
      end

      #=========================================================================
      # End-of-Round Phase: runs super under deterministic RNG, then exchanges
      # per-turn canonical StateHasher checksums (Msg::CHECKSUM).
      #=========================================================================
      def pbEndOfRoundPhase
        with_pvp_execution_context do
          super if defined?(super)
        end

        pbJudge if respond_to?(:pbJudge) && @decision == 0
        verify_turn_checksum! if @decision == 0
      end

      def verify_turn_checksum!
        snap       = StateHasher.canonical_snapshot(self, @session.host?)
        local_hash = StateHasher.hash_snapshot(snap)
        @session.send_msg(MultiZ::Protocol::Msg::CHECKSUM, {
          "turn"    => @turncount.to_i,
          "hash"    => local_hash,
          "summary" => snap
        })

        wait_msg = MultiZ::I18n.t(:waiting_peer_ready, @session.peer_name)
        peer_msg = wait_for_peer_message(MultiZ::Protocol::Msg::CHECKSUM, wait_msg, @turncount.to_i)
        return true if peer_msg == :forfeit || @decision != 0

        peer_hash = peer_msg["hash"].to_s
        if peer_hash != local_hash
          @pvp_desync_turn = @turncount.to_i
          @pvp_desync_log  = StateHasher.write_desync_log(
            @pvp_desync_turn, local_hash, peer_hash, snap, peer_msg["summary"]
          )
          MultiZ.log(
            "DESYNC turn=#{@pvp_desync_turn} local=#{local_hash} remote=#{peer_hash} log=#{@pvp_desync_log}"
          )
          @decision = 3
          raise PvPDesyncError.new(
            "Turn #{@pvp_desync_turn} checksum mismatch (local=#{local_hash}, remote=#{peer_hash})"
          )
        end
        true
      end

      # Called every frame from the hooked scene's pbGraphicsUpdate to keep TCP
      # heartbeats alive during animations/input and update the turn timer HUD.
      def pvp_on_frame_tick
        now = MultiZ.now
        if @session && (now - @pvp_last_poll_at) >= 0.05
          @pvp_last_poll_at = now
          @session.poll
        end

        if @pvp_timer_active && @pvp_turn_deadline
          remaining = (@pvp_turn_deadline - now).ceil
          remaining = 0 if remaining < 0
          if @pvp_timer_hud && remaining != @pvp_last_hud_sec
            @pvp_last_hud_sec = remaining
            update_timer_hud(@pvp_timer_hud, remaining)
          end
          if now >= @pvp_turn_deadline
            @pvp_timer_expired = true
            unless @pvp_in_subscene
              raise TurnTimerExpired.new("Turn timer expired")
            end
          end
        end
      end

      private

      def with_subscene_guard
        prev = @pvp_in_subscene
        @pvp_in_subscene = true
        begin
          yield
        ensure
          @pvp_in_subscene = prev
        end
      end

      def with_pvp_execution_context
        MultiZ::Battle::RNG.with_deterministic_kernel_rand(@pvp_rng) do
          if !@pvp_rules_active && @pvp_adapter && @pvp_adapter.respond_to?(:with_battle_rules)
            @pvp_rules_active = true
            begin
              @pvp_adapter.with_battle_rules(@pvp_rules, self) { yield }
            ensure
              @pvp_rules_active = false
            end
          else
            yield
          end
        end
      end

      def with_protected_local_bag(item)
        saved_qty = nil
        if defined?($PokemonBag) && $PokemonBag && $PokemonBag.respond_to?(:pbQuantity)
          saved_qty = $PokemonBag.pbQuantity(item)
        end
        begin
          yield
        ensure
          if !saved_qty.nil? && defined?($PokemonBag) && $PokemonBag &&
             $PokemonBag.respond_to?(:pbQuantity)
            cur_qty = $PokemonBag.pbQuantity(item)
            if cur_qty < saved_qty && $PokemonBag.respond_to?(:pbStoreItem)
              $PokemonBag.pbStoreItem(item, saved_qty - cur_qty)
            end
          end
        end
      end

      def install_scene_frame_hook!
        return if @pvp_scene_hooked || @scene.nil?
        return unless @scene.respond_to?(:pbGraphicsUpdate)
        battle_ref = self
        sc = @scene
        sc.instance_variable_set(:@multiz_pvp_battle, battle_ref)
        class << sc
          unless method_defined?(:multiz_orig_pbGraphicsUpdate)
            alias_method :multiz_orig_pbGraphicsUpdate, :pbGraphicsUpdate
            def pbGraphicsUpdate
              multiz_orig_pbGraphicsUpdate
              @multiz_pvp_battle.pvp_on_frame_tick if @multiz_pvp_battle
            end
          end
        end
        @pvp_scene_hooked = true
      end

      def begin_turn_timer!
        limit = @pvp_rules["turn_timer"].to_i
        @pvp_last_hud_sec = nil
        if limit > 0
          @pvp_turn_deadline = MultiZ.now + limit
          @pvp_timer_active  = true
          if defined?(MultiZ::UI::Helpers::TimerHUD)
            begin
              @pvp_timer_hud = MultiZ::UI::Helpers::TimerHUD.new
              update_timer_hud(@pvp_timer_hud, limit)
              @pvp_last_hud_sec = limit
            rescue Exception
              @pvp_timer_hud = nil
            end
          end
        else
          @pvp_turn_deadline = nil
          @pvp_timer_active  = false
        end
      end

      def end_turn_timer!
        @pvp_timer_active  = false
        @pvp_turn_deadline = nil
        @pvp_last_hud_sec  = nil
        if @pvp_timer_hud
          begin
            @pvp_timer_hud.dispose if @pvp_timer_hud.respond_to?(:dispose)
          rescue Exception
          end
          @pvp_timer_hud = nil
        end
      end

      def update_timer_hud(hud, seconds)
        if hud.respond_to?(:update)
          hud.update(seconds)
        elsif hud.respond_to?(:set_seconds)
          hud.set_seconds(seconds)
        elsif hud.respond_to?(:text=)
          hud.text = MultiZ::I18n.t(:timer_remaining, seconds)
        end
      end

      def hide_scene_command_windows!
        return unless @scene
        if defined?(PokeBattle_Scene::MESSAGEBOX) && @scene.respond_to?(:pbShowWindow)
          begin
            @scene.pbShowWindow(PokeBattle_Scene::MESSAGEBOX)
          rescue Exception
          end
        end
      end

      def show_battle_message(text)
        if respond_to?(:pbDisplay)
          pbDisplay(text)
        elsif @scene && @scene.respond_to?(:pbDisplayMessage)
          @scene.pbDisplayMessage(text)
        end
      end

      def show_waiting_text(text)
        if defined?(Graphics) && defined?(Viewport) && defined?(Sprite) && defined?(Bitmap) && defined?(MultiZ::UI::Theme)
          begin
            unless @pvp_wait_overlay
              vp = Viewport.new(0, 0, Graphics.width, Graphics.height)
              vp.z = 999998
              sp = Sprite.new(vp)
              sp.z = 999998
              sp.bitmap = Bitmap.new(Graphics.width, 46)
              sp.x = 0
              sp.y = Graphics.height - 54
              @pvp_wait_overlay = [vp, sp]
            end
            sp = @pvp_wait_overlay[1]
            bmp = sp.bitmap
            bmp.clear
            c = MultiZ::UI::Theme.colors
            bw = [Graphics.width - 28, 460].min
            bx = ((Graphics.width - bw) / 2).to_i
            MultiZ::UI::Theme.draw_pill(bmp, bx, 2, bw, 42, c[:panel_bg], c[:pill_blue])
            bmp.fill_rect(bx + 1, 3, 5, 40, c[:pill_blue])
            MultiZ::UI::Theme.apply_font(bmp, 17, true)
            MultiZ::UI::Theme.draw_shadow_text(bmp, bx + 14, 4, bw - 24, 20, text.to_s, 0, c[:text_main], c[:text_shadow])
            hint = (MultiZ::I18n.lang == :en) ? "[X / Esc] Forfeit & exit" : "[X / Esc] Rendirse y salir"
            MultiZ::UI::Theme.apply_font(bmp, 15, false)
            MultiZ::UI::Theme.draw_shadow_text(bmp, bx + 14, 23, bw - 24, 18, hint, 0, c[:text_muted], nil)
            sp.visible = true
            return
          rescue Exception
          end
        end
        return unless @scene
        if @scene.respond_to?(:sprites) && @scene.sprites && @scene.sprites["messagewindow"]
          begin
            hide_scene_command_windows!
            mw = @scene.sprites["messagewindow"]
            mw.letterbyletter = false if mw.respond_to?(:letterbyletter=)
            mw.visible = true if mw.respond_to?(:visible=)
            mw.text = text if mw.respond_to?(:text=)
            mw.update if mw.respond_to?(:update)
          rescue Exception
          end
        end
      end

      def hide_waiting_text!
        return unless @pvp_wait_overlay
        begin
          vp, sp = @pvp_wait_overlay
          sp.bitmap.dispose if sp && sp.bitmap && !sp.bitmap.disposed?
          sp.dispose if sp && !sp.disposed?
          vp.dispose if vp && !vp.disposed?
        rescue Exception
        end
        @pvp_wait_overlay = nil
      end

      def pump_wait_frame
        if @scene && @scene.respond_to?(:pbFrameUpdate)
          begin
            @scene.pbFrameUpdate
          rescue Exception
          end
        end
        Graphics.update if defined?(Graphics)
        Input.update if defined?(Input)
      end

      def check_wait_escape_forfeit!
        return false unless defined?(Input) && Input.const_defined?(:B)
        return false unless Input.trigger?(Input::B)
        hide_waiting_text!
        if confirm_forfeit?
          @session.send_msg(MultiZ::Protocol::Msg::FORFEIT, { "turn" => @turncount.to_i }) if @session
          @decision = 2
          @pvp_forfeited_by = :local
          show_battle_message(MultiZ::I18n.t(:you_forfeited))
          return true
        end
        false
      end

      def confirm_forfeit?
        msg = MultiZ::I18n.t(:forfeit_confirm)
        if respond_to?(:pbDisplayConfirm)
          return !!pbDisplayConfirm(msg)
        elsif @scene && @scene.respond_to?(:pbConfirm)
          return !!@scene.pbConfirm(msg)
        elsif defined?(MultiZ::UI::Helpers) && MultiZ::UI::Helpers.respond_to?(:confirm?)
          return !!MultiZ::UI::Helpers.confirm?(msg)
        end
        true
      end

      def bag_disallowed_message
        if MultiZ::I18n.lang == :en
          "Bag items are disabled by the battle rules!"
        else
          "¡Los objetos de mochila están desactivados en estas reglas!"
        end
      end

      def local_mega_registered?(slot)
        return false unless defined?(@megaEvolution) && @megaEvolution.is_a?(Array)
        side_arr = @megaEvolution[0]
        return false unless side_arr.is_a?(Array)
        side_arr.include?(slot)
      end

      def clear_local_mega_registration(slot)
        return unless defined?(@megaEvolution) && @megaEvolution.is_a?(Array)
        side_arr = @megaEvolution[0]
        return unless side_arr.is_a?(Array)
        side_arr.each_with_index do |val, idx|
          side_arr[idx] = -1 if val == slot
        end
      end

      def compute_move_priority(battler, move)
        pri = 0
        if move.respond_to?(:pbPriority)
          pri = move.pbPriority(battler).to_i
        elsif move.respond_to?(:priority)
          pri = move.priority.to_i
          if battler_has_ability?(battler, :PRANKSTER) &&
             move.respond_to?(:pbIsStatus?) && move.pbIsStatus?
            pri += 1
          end
          if battler_has_ability?(battler, :GALEWINGS) &&
             defined?(PBTypes::FLYING) && move.respond_to?(:type) &&
             move.type == PBTypes::FLYING
            pri += 1
          end
        end
        pri
      end

      def battler_has_item?(battler, sym)
        return false unless battler
        if battler.respond_to?(:hasWorkingItem)
          return !!battler.hasWorkingItem(sym)
        end
        false
      end

      def battler_has_ability?(battler, sym)
        return false unless battler
        if battler.respond_to?(:hasWorkingAbility)
          return !!battler.hasWorkingAbility(sym)
        end
        false
      end

      def pvp_auto_pick_choice(slot)
        if respond_to?(:pbAutoChooseMove)
          pbAutoChooseMove(slot, false)
          return
        end
        battler = @battlers[slot]
        if battler && battler.respond_to?(:moves) && battler.moves.is_a?(Array)
          battler.moves.each_with_index do |m, idx|
            next unless m && m.respond_to?(:id) && m.id.to_i > 0
            next if m.respond_to?(:pp) && m.pp.to_i <= 0
            @choices[slot] = [1, idx, m, -1]
            return
          end
        end
        @choices[slot] = [1, -1, @struggle, -1]
      end

      def check_peer_forfeit_or_disconnect!
        return false unless @session
        @session.poll
        unless @session.connected?
          @decision = 3
          raise PvPDisconnectError.new(@session.disconnect_reason)
        end
        if @session.pop(MultiZ::Protocol::Msg::FORFEIT)
          @decision = 1
          @pvp_forfeited_by = :peer
          show_battle_message(MultiZ::I18n.t(:peer_forfeited, @session.peer_name))
          return true
        end
        false
      end

      def wait_for_peer_message(msg_type, wait_text, expected_turn = nil)
        start_t = MultiZ.now
        last_phase = -1
        begin
          show_waiting_text(wait_text)
          loop do
            pump_wait_frame
            @session.poll

            unless @session.connected?
              @decision = 3
              raise PvPDisconnectError.new(@session.disconnect_reason)
            end

            if @session.pop(MultiZ::Protocol::Msg::FORFEIT)
              @decision = 1
              @pvp_forfeited_by = :peer
              hide_waiting_text!
              show_battle_message(MultiZ::I18n.t(:peer_forfeited, @session.peer_name))
              return :forfeit
            end

            msg = @session.peek(msg_type)
            if msg
              if expected_turn.nil? || msg["turn"].to_i == expected_turn
                return @session.pop(msg_type)
              elsif msg["turn"].to_i < expected_turn
                @session.pop(msg_type) # Discard stale turn message
              end
            end

            if check_wait_escape_forfeit!
              return :forfeit
            end

            phase = ((MultiZ.now - start_t) * 2.0).to_i % 3
            if phase != last_phase
              last_phase = phase
              dots = "." * (phase + 1)
              show_waiting_text("#{wait_text.sub(/\.+\z/, '')}#{dots}")
            end

            sleep(0.005) unless defined?(Graphics)
          end
        ensure
          hide_waiting_text!
        end
      end

      def wait_for_peer_switch(expected_sender_slot, wait_text)
        start_t = MultiZ.now
        last_phase = -1
        begin
          show_waiting_text(wait_text)
          loop do
            pump_wait_frame
            @session.poll

            unless @session.connected?
              @decision = 3
              raise PvPDisconnectError.new(@session.disconnect_reason)
            end

            if @session.pop(MultiZ::Protocol::Msg::FORFEIT)
              @decision = 1
              @pvp_forfeited_by = :peer
              hide_waiting_text!
              show_battle_message(MultiZ::I18n.t(:peer_forfeited, @session.peer_name))
              return :forfeit
            end

            msg = @session.peek(MultiZ::Protocol::Msg::SWITCH_CMD)
            if msg
              return @session.pop(MultiZ::Protocol::Msg::SWITCH_CMD)
            end

            if check_wait_escape_forfeit!
              return :forfeit
            end

            phase = ((MultiZ.now - start_t) * 2.0).to_i % 3
            if phase != last_phase
              last_phase = phase
              dots = "." * (phase + 1)
              show_waiting_text("#{wait_text.sub(/\.+\z/, '')}#{dots}")
            end

            sleep(0.005) unless defined?(Graphics)
          end
        ensure
          hide_waiting_text!
        end
      end

      def party_all_fainted?(party)
        if respond_to?(:pbAllFainted?)
          return !!pbAllFainted?(party)
        end
        return true unless party.is_a?(Array) && !party.empty?
        party.all? do |p|
          p.nil? || MultiZ::Battle::Serializer.pokemon_egg?(p) || p.hp.to_i <= 0
        end
      end

      def active_party_indices_for_side(side_slots)
        active = []
        side_slots.each do |slot|
          b = @battlers[slot]
          next if b.nil? || b.isFainted?
          if b.respond_to?(:pokemonIndex) && b.pokemonIndex.to_i >= 0
            active << b.pokemonIndex.to_i
          end
        end
        active
      end

      def count_switchable_party(side_slots, party)
        return 0 unless party.is_a?(Array)
        active = active_party_indices_for_side(side_slots)
        count = 0
        party.each_with_index do |p, idx|
          next if p.nil? || MultiZ::Battle::Serializer.pokemon_egg?(p)
          next if p.hp.to_i <= 0
          next if active.include?(idx)
          count += 1
        end
        count
      end

      def fainted_slots_needing_switch(side_slots, party)
        avail = count_switchable_party(side_slots, party)
        return [] if avail <= 0
        need = []
        side_slots.each do |slot|
          b = @battlers[slot]
          next unless b && b.isFainted?
          need << slot
          break if need.length >= avail
        end
        need
      end

      def pvp_first_usable_switch(slot, excluded_indices = [])
        side_slots = pbIsOpposing?(slot) ? remote_battler_indices : local_battler_indices
        party = pbIsOpposing?(slot) ? @party2 : @party1
        active = active_party_indices_for_side(side_slots)
        (party || []).each_with_index do |p, idx|
          next if p.nil? || MultiZ::Battle::Serializer.pokemon_egg?(p)
          next if p.hp.to_i <= 0
          next if active.include?(idx)
          next if excluded_indices.include?(idx)
          return idx
        end
        -1
      end

      def choose_local_faint_replacement(slot, already_chosen)
        loop do
          chosen = with_subscene_guard { pbSwitchPlayer(slot, true, false) }
          if @pvp_timer_expired && chosen < 0
            return pvp_first_usable_switch(slot, already_chosen)
          end
          if chosen >= 0 && !already_chosen.include?(chosen)
            return chosen
          end
          # In Doubles, if player picked the same party index already assigned
          # to partner slot, prompt again (or fallback if no UI).
          unless respond_to?(:pbDisplay)
            return pvp_first_usable_switch(slot, already_chosen)
          end
        end
      end

      def execute_pvp_switch_in(battler_idx, party_idx)
        if respond_to?(:pbRecallAndReplace)
          newpokename = party_idx
          if respond_to?(:pbParty) && respond_to?(:pbGetLastPokeInTeam) &&
             defined?(PBAbilities) && defined?(isConst?)
            party = pbParty(battler_idx)
            if party && party[party_idx] &&
               isConst?(party[party_idx].ability, PBAbilities, :ILLUSION)
              newpokename = pbGetLastPokeInTeam(battler_idx)
            end
          end
          pbRecallAndReplace(battler_idx, party_idx, newpokename, false, false)
        elsif respond_to?(:pbReplace)
          pbReplace(battler_idx, party_idx, false)
          pbOnActiveOne(@battlers[battler_idx]) if respond_to?(:pbOnActiveOne)
        elsif respond_to?(:pvp_apply_switch)
          pvp_apply_switch(battler_idx, party_idx)
        end
      end
    end

    #===========================================================================
    # PvPBattle class: inherits PokeBattle_Battle when running inside RGSS /
    # Pokémon Essentials, or stands alone cleanly for headless Ruby tests.
    #===========================================================================
    if defined?(PokeBattle_Battle)
      class PvPBattle < PokeBattle_Battle
        include PvPBattleMethods

        def initialize(scene, p1, p2, player, opponent, session, rules, rng_seed, adapter = nil, inverse = nil)
          norm_rules = MultiZ::Protocol.normalize_rules(rules)
          if inverse.nil?
            opts = norm_rules["adapter_options"]
            inverse = opts.is_a?(Hash) ? !!opts["inverse"] : false
          else
            inverse = !!inverse
          end

          arity = PokeBattle_Battle.instance_method(:initialize).arity
          if arity == 6 || arity == -6 || arity >= 6 || arity <= -6
            super(scene, p1, p2, player, opponent, inverse)
          else
            super(scene, p1, p2, player, opponent)
          end

          init_pvp_state(session, norm_rules, rng_seed, adapter)
        end
      end
    else
      class PvPBattle
        include PvPBattleMethods

        attr_accessor :scene, :party1, :party2, :player, :opponent
        attr_accessor :battlers, :choices, :decision, :turncount
        attr_accessor :doublebattle, :internalbattle, :shiftStyle, :cantescape
        attr_accessor :field, :priority, :usepriority, :prioritytrickroom
        attr_accessor :megaEvolution, :struggle

        def initialize(scene, p1, p2, player, opponent, session, rules, rng_seed, adapter = nil, inverse = nil)
          @scene      = scene
          @party1     = p1 || []
          @party2     = p2 || []
          @player     = player
          @opponent   = opponent
          @battlers   = [nil, nil, nil, nil]
          @choices    = [[0, 0, nil, -1], [0, 0, nil, -1], [0, 0, nil, -1], [0, 0, nil, -1]]
          @decision   = 0
          @turncount  = 0
          @field      = nil
          @priority   = []
          @usepriority = false
          @prioritytrickroom = false
          @megaEvolution = [[-1], [-1]]
          @struggle   = nil
          @inverse    = !!inverse
          init_pvp_state(session, rules, rng_seed, adapter)
        end

        def pbIsOpposing?(index)
          (index.to_i % 2) == 1
        end

        def pbStartBattle(canlose = true)
          pbStartBattleCore(canlose)
        end
      end
    end

    #===========================================================================
    # High-level PvP Battle Runner wrapped in Sandbox for guaranteed state safety.
    #===========================================================================
    module Runner
      def self.run(session, rules, local_party_dto, remote_party_dto, remote_trainer_dto, rng_seed, adapter = nil)
        norm_rules = MultiZ::Protocol.normalize_rules(rules)
        battle = nil

        Sandbox.new(adapter).with_sandbox(norm_rules) do
          begin
            p1 = Serializer.deserialize_party(local_party_dto)
            p2 = Serializer.deserialize_party(remote_party_dto)
            opponent = Serializer.deserialize_trainer(remote_trainer_dto, adapter)

            player = if defined?($Trainer) && $Trainer
                       $Trainer.party = p1 if $Trainer.respond_to?(:party=)
                       $Trainer
                     else
                       Serializer.deserialize_trainer(
                         { "name" => (session ? session.local_trainer_name : "Player") },
                         adapter
                       )
                     end

            scene = if adapter && adapter.respond_to?(:new_battle_scene)
                      adapter.new_battle_scene
                    elsif defined?(pbNewBattleScene)
                      pbNewBattleScene
                    elsif defined?(PokeBattle_Scene)
                      PokeBattle_Scene.new
                    else
                      nil
                    end

            battle = if adapter && adapter.respond_to?(:create_battle)
                       adapter.create_battle(scene, p1, p2, player, opponent, session, norm_rules, rng_seed)
                     else
                       PvPBattle.new(scene, p1, p2, player, opponent, session, norm_rules, rng_seed, adapter)
                     end

            decision = 0
            if defined?(pbBattleAnimation)
              bgm = (adapter && adapter.respond_to?(:battle_bgm)) ? adapter.battle_bgm : nil
              pbBattleAnimation(bgm) do
                if defined?(pbSceneStandby)
                  pbSceneStandby { decision = battle.pbStartBattle(true) }
                else
                  decision = battle.pbStartBattle(true)
                end
              end
            else
              decision = battle.pbStartBattle(true)
            end

            decision = battle.decision if battle.respond_to?(:decision) && battle.decision.to_i != 0
            turn = battle.respond_to?(:turncount) ? battle.turncount.to_i : 0

            if battle.pvp_forfeited_by == :local
              return { :status => :forfeit_local, :turn => turn, :error => nil }
            elsif battle.pvp_forfeited_by == :peer
              return { :status => :forfeit_peer, :turn => turn, :error => nil }
            end

            status = case decision.to_i
                     when 1 then :win
                     when 2 then :lose
                     when 3 then :forfeit_local
                     when 5 then :draw
                     else :draw
                     end

            return { :status => status, :turn => turn, :error => nil }
          rescue PvPDisconnectError => e
            turn = (battle && battle.respond_to?(:turncount)) ? battle.turncount.to_i : 0
            MultiZ.log("PvP battle disconnected on turn #{turn}: #{e.message}")
            return { :status => :disconnected, :turn => turn, :error => e.message }
          rescue PvPDesyncError => e
            turn = if battle && battle.respond_to?(:pvp_desync_turn) && battle.pvp_desync_turn
                     battle.pvp_desync_turn
                   elsif battle && battle.respond_to?(:turncount)
                     battle.turncount.to_i
                   else
                     0
                   end
            log_path = (battle && battle.respond_to?(:pvp_desync_log)) ? battle.pvp_desync_log : nil
            return { :status => :desync, :turn => turn, :log => log_path, :error => e.message }
          rescue StandardError => e
            turn = (battle && battle.respond_to?(:turncount)) ? battle.turncount.to_i : 0
            bt = e.backtrace ? e.backtrace[0, 8].join("\n  ") : ""
            MultiZ.log("PvP battle unexpected error on turn #{turn}: #{e.class}: #{e.message}\n  #{bt}")
            return { :status => :disconnected, :turn => turn, :error => "#{e.class}: #{e.message}" }
          end
        end
      end
    end
  end
end

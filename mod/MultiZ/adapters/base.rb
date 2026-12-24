#===============================================================================
# MultiZ/adapters/base.rb
# Abstract game adapter interface for Multi-Z.
# Allows Multi-Z core to remain decoupled from specific Pokémon Essentials
# versions or fangame-specific scripts.
#===============================================================================

module MultiZ
  module Adapters
    class Base
      # Unique short identifier for handshake and logging (e.g. "essentials_v16", "pokemon_z").
      def game_id
        "base"
      end

      # Human-readable game name shown in warnings / UI.
      def game_name
        "Pokémon Essentials"
      end

      # Returns true if this adapter matches the currently loaded game runtime.
      def detect?
        false
      end

      # Default UI language (:es or :en) when no user override exists in config.
      def default_language
        :en
      end

      # Game-specific boolean battle rule toggles shown in the Host rules menu.
      # Each entry: { :key => String, :label_key => Symbol, :default => Boolean }
      def extra_rule_definitions
        []
      end

      # Installs hooks into the game's pause menu to expose MultiZ::UI::LobbyScene.start.
      # Must be idempotent (safe to call multiple times).
      def install_pause_menu_hook!
        false
      end

      # Snapshots any game-specific adventure state before a PvP battle begins
      # and temporarily disables adventure-only modifiers that could interfere.
      # Returns a Hash passed back to #restore_adventure_state.
      def snapshot_adventure_state
        {}
      end

      # Unconditionally restores game-specific adventure state after a PvP battle
      # (called inside an ensure block even on disconnect, desync, or error).
      def restore_adventure_state(snap)
        nil
      end

      # Applies adapter-specific battle rules while yielding the battle execution block,
      # restoring previous state in ensure (must be re-entrant for nested calls).
      def with_battle_rules(rules, battle)
        yield if block_given?
      end

      # Instantiates MultiZ::Battle::PvPBattle with any adapter-specific arguments.
      def create_battle(scene, p1, p2, player, opponent, session, rules, rng_seed)
        MultiZ::Battle::PvPBattle.new(scene, p1, p2, player, opponent, session, rules, rng_seed, self)
      end

      # Creates a fresh battle scene compatible with the current game.
      def new_battle_scene
        if defined?(pbNewBattleScene)
          return pbNewBattleScene
        elsif defined?(PokeBattle_Scene)
          return PokeBattle_Scene.new
        end
        nil
      end

      # Returns a battle BGM (AudioFile / filename / nil) for PvP battles.
      def battle_bgm(opponent = nil)
        begin
          if opponent && defined?(pbGetTrainerBattleBGM)
            bgm = pbGetTrainerBattleBGM(opponent)
            return bgm if bgm
          end
          if defined?(pbGetMetadata) && defined?(pbStringToAudioFile)
            if defined?($game_map) && $game_map && defined?(MetadataMapTrainerBattleBGM)
              music = pbGetMetadata($game_map.map_id, MetadataMapTrainerBattleBGM)
              return pbStringToAudioFile(music) if music && music != ""
            end
            if defined?(MetadataTrainerBattleBGM)
              music = pbGetMetadata(0, MetadataTrainerBattleBGM)
              return pbStringToAudioFile(music) if music && music != ""
            end
          end
        rescue Exception => e
          MultiZ.log("Adapter battle_bgm fallback: #{e.class}: #{e.message}")
        end
        nil
      end
    end
  end
end

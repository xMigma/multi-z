#===============================================================================
# MultiZ/adapters/essentials_v16.rb
# Generic Pokémon Essentials v16-v17 adapter.
# Hooks standard PokemonMenu / PokemonMenu_Scene pause menu and isolates
# standard $PokemonGlobal battle/partner fields during PvP.
#===============================================================================

module MultiZ
  module Adapters
    class EssentialsV16 < Base
      @in_pause_menu = false unless instance_variable_defined?(:@in_pause_menu)
      @pause_hook_installed = false unless instance_variable_defined?(:@pause_hook_installed)

      def self.in_pause_menu?
        !!@in_pause_menu
      end

      def self.in_pause_menu=(val)
        @in_pause_menu = !!val
      end

      def self.pause_hook_installed?
        !!@pause_hook_installed
      end

      # Computes the insertion index for the PvP entry in a standard pause menu
      # command list: right before Save or Options if present, otherwise at the end.
      def self.compute_pvp_insert_index(commands)
        return 0 unless commands.is_a?(Array) && !commands.empty?
        save_labels = ["save", "guardar"]
        opt_labels  = ["options", "opciones"]
        save_idx = nil
        opt_idx  = nil
        i = 0
        while i < commands.length
          lbl = commands[i].to_s.strip.downcase
          if save_idx.nil? && save_labels.include?(lbl)
            save_idx = i
          elsif opt_idx.nil? && opt_labels.include?(lbl)
            opt_idx = i
          end
          i += 1
        end
        return save_idx unless save_idx.nil?
        return opt_idx unless opt_idx.nil?
        commands.length
      end

      # Shared wrapper logic for PokemonMenu_Scene#pbShowCommands.
      def self.wrapped_show_commands(scene, commands)
        unless in_pause_menu? && commands.is_a?(Array) && !commands.empty?
          return scene.multiz_orig_pbShowCommands(commands)
        end

        pvp_label = MultiZ::I18n.t(:menu_pvp)
        # Avoid duplicate injection if a menu already includes the label
        if commands.include?(pvp_label)
          return scene.multiz_orig_pbShowCommands(commands)
        end

        pvp_idx = compute_pvp_insert_index(commands)
        display_cmds = commands.dup
        display_cmds.insert(pvp_idx, pvp_label)

        loop do
          raw_choice = scene.multiz_orig_pbShowCommands(display_cmds)
          if raw_choice.nil? || raw_choice < 0
            return -1
          elsif raw_choice == pvp_idx
            scene.pbHideMenu if scene.respond_to?(:pbHideMenu)
            begin
              if defined?(MultiZ::UI::LobbyScene)
                MultiZ::UI::LobbyScene.start
              end
            ensure
              scene.pbRefresh if scene.respond_to?(:pbRefresh)
              scene.pbShowMenu if scene.respond_to?(:pbShowMenu)
            end
            next
          elsif raw_choice > pvp_idx
            return raw_choice - 1
          else
            return raw_choice
          end
        end
      end

      # Installs the pbShowCommands wrapper on a scene class or singleton class (idempotent).
      def self.hook_menu_scene_class!(klass)
        return false unless klass
        return false unless klass.method_defined?(:pbShowCommands)
        return true if klass.method_defined?(:multiz_orig_pbShowCommands)
        klass.class_eval do
          alias multiz_orig_pbShowCommands pbShowCommands
          def pbShowCommands(commands)
            MultiZ::Adapters::EssentialsV16.wrapped_show_commands(self, commands)
          end
        end
        true
      end

      def game_id
        "essentials_v16"
      end

      def game_name
        "Pokémon Essentials"
      end

      # Fallback adapter for any Pokémon Essentials v16-v17 project.
      def detect?
        true
      end

      def default_language
        :en
      end

      def install_pause_menu_hook!
        hooked = false

        if defined?(PokemonMenu_Scene)
          hooked = self.class.hook_menu_scene_class!(PokemonMenu_Scene) || hooked
        end

        if defined?(PokemonMenu) && PokemonMenu.method_defined?(:pbStartPokemonMenu)
          unless PokemonMenu.method_defined?(:multiz_orig_pbStartPokemonMenu)
            PokemonMenu.class_eval do
              alias multiz_orig_pbStartPokemonMenu pbStartPokemonMenu
              def pbStartPokemonMenu
                if @scene && @scene.respond_to?(:pbShowCommands) &&
                   !@scene.respond_to?(:multiz_orig_pbShowCommands)
                  singleton = (class << @scene; self; end)
                  MultiZ::Adapters::EssentialsV16.hook_menu_scene_class!(singleton)
                end
                prev = MultiZ::Adapters::EssentialsV16.in_pause_menu?
                MultiZ::Adapters::EssentialsV16.in_pause_menu = true
                begin
                  return multiz_orig_pbStartPokemonMenu
                ensure
                  MultiZ::Adapters::EssentialsV16.in_pause_menu = prev
                end
              end
            end
          end
          hooked = true
        end

        self.class.instance_variable_set(:@pause_hook_installed, true) if hooked
        hooked
      end

      def snapshot_adventure_state
        snap = super
        if defined?($PokemonGlobal) && $PokemonGlobal
          pg = $PokemonGlobal
          if pg.respond_to?(:nextBattleBGM)
            snap[:next_battle_bgm] = pg.nextBattleBGM
            pg.nextBattleBGM = nil if pg.respond_to?(:nextBattleBGM=)
          end
          if pg.respond_to?(:nextBattleME)
            snap[:next_battle_me] = pg.nextBattleME
            pg.nextBattleME = nil if pg.respond_to?(:nextBattleME=)
          end
          if pg.respond_to?(:nextBattleBack)
            snap[:next_battle_back] = pg.nextBattleBack
            pg.nextBattleBack = nil if pg.respond_to?(:nextBattleBack=)
          end
          if pg.respond_to?(:partner)
            snap[:partner] = pg.partner
            pg.partner = nil if pg.respond_to?(:partner=)
          end
        end
        snap
      end

      def restore_adventure_state(snap)
        if snap.is_a?(Hash) && defined?($PokemonGlobal) && $PokemonGlobal
          pg = $PokemonGlobal
          if snap.key?(:next_battle_bgm) && pg.respond_to?(:nextBattleBGM=)
            pg.nextBattleBGM = snap[:next_battle_bgm]
          end
          if snap.key?(:next_battle_me) && pg.respond_to?(:nextBattleME=)
            pg.nextBattleME = snap[:next_battle_me]
          end
          if snap.key?(:next_battle_back) && pg.respond_to?(:nextBattleBack=)
            pg.nextBattleBack = snap[:next_battle_back]
          end
          if snap.key?(:partner) && pg.respond_to?(:partner=)
            pg.partner = snap[:partner]
          end
        end
        super(snap)
      end
    end
  end
end

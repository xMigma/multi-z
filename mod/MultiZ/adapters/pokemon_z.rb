#===============================================================================
# MultiZ/adapters/pokemon_z.rb
# Pokémon Z adapter (Essentials v16 + Menu Mejorado / DP_PauseMenu,
# Combate Inverso, Anticríticos, Sistema de Puntos).
#===============================================================================

module MultiZ
  module Adapters
    class PokemonZ < EssentialsV16
      DEFAULT_POINTS_VARIABLE      = 234 unless const_defined?(:DEFAULT_POINTS_VARIABLE)
      DEFAULT_CRIT_OVERRIDE_SWITCH = 824 unless const_defined?(:DEFAULT_CRIT_OVERRIDE_SWITCH)
      DEFAULT_FIXED_DMG_SWITCH     = 825 unless const_defined?(:DEFAULT_FIXED_DMG_SWITCH)

      @active_pvp_battle   = false unless instance_variable_defined?(:@active_pvp_battle)
      @active_pvp_no_crits = false unless instance_variable_defined?(:@active_pvp_no_crits)
      @active_pvp_inverse  = false unless instance_variable_defined?(:@active_pvp_inverse)

      def self.active_pvp_battle
        !!@active_pvp_battle
      end

      def self.active_pvp_battle=(val)
        @active_pvp_battle = !!val
      end

      def self.active_pvp_no_crits
        !!@active_pvp_no_crits
      end

      def self.active_pvp_no_crits=(val)
        @active_pvp_no_crits = !!val
      end

      def self.active_pvp_inverse
        !!@active_pvp_inverse
      end

      def self.active_pvp_inverse=(val)
        @active_pvp_inverse = !!val
      end

      # Installs idempotent battle patches for symmetric Anti-Crits and
      # Sistema de Puntos isolation during active PvP battles.
      def self.install_battle_patches!
        # 1. Symmetric Anti-Crits: returns false for BOTH Host and Guest when enabled
        if defined?(PokeBattle_Move) &&
           PokeBattle_Move.method_defined?(:pbIsCritical?) &&
           !PokeBattle_Move.method_defined?(:multiz_orig_pbIsCritical?)
          PokeBattle_Move.class_eval do
            alias multiz_orig_pbIsCritical? pbIsCritical?
            def pbIsCritical?(attacker, opponent)
              return false if MultiZ::Adapters::PokemonZ.active_pvp_no_crits
              return multiz_orig_pbIsCritical?(attacker, opponent)
            end
          end
        end

        # 2. Sistema de Puntos guard on trainer battle victory
        if defined?(PokeBattle_Scene) &&
           PokeBattle_Scene.method_defined?(:pbPoints_pbTrainerBattleSuccess) &&
           !PokeBattle_Scene.method_defined?(:multiz_orig_pbTrainerBattleSuccess)
          PokeBattle_Scene.class_eval do
            alias multiz_orig_pbTrainerBattleSuccess pbTrainerBattleSuccess
            def pbTrainerBattleSuccess
              if MultiZ::Adapters::PokemonZ.active_pvp_battle
                return pbPoints_pbTrainerBattleSuccess
              end
              return multiz_orig_pbTrainerBattleSuccess
            end
          end
        end

        # 3. Sistema de Puntos guard on Pokémon fainting
        if defined?(PokeBattle_Battler) &&
           PokeBattle_Battler.method_defined?(:pbPoints_pbFaint) &&
           !PokeBattle_Battler.method_defined?(:multiz_orig_pbFaint)
          PokeBattle_Battler.class_eval do
            alias multiz_orig_pbFaint pbFaint
            def pbFaint(showMessage = true)
              if MultiZ::Adapters::PokemonZ.active_pvp_battle
                return pbPoints_pbFaint(showMessage)
              end
              return multiz_orig_pbFaint(showMessage)
            end
          end
        end

        true
      end

      # Safely hooks DP_PauseMenu (Menu Mejorado) so PvP appears as an 8th option
      # with compact 44px rows (fitting inside 384px height without clipping) and
      # supports F7 as an instant shortcut.
      def self.install_dp_pause_menu_hook!
        return false unless defined?(DP_PauseMenu)
        return true if DP_PauseMenu.method_defined?(:multiz_orig_main)

        DP_PauseMenu.class_eval do
          alias multiz_orig_main main

          def multiz_safe_icon_path(entry)
            if entry.is_a?(Array)
              gender = (defined?($Trainer) && $Trainer && $Trainer.respond_to?(:gender)) ? $Trainer.gender.to_i : 0
              return entry[gender] || entry[0]
            end
            entry
          end

          def multiz_launch_pvp!
            if @sprites && @sprites.respond_to?(:visible=)
              @sprites.visible = false
            end
            begin
              if defined?(MultiZ::UI::LobbyScene)
                MultiZ::UI::LobbyScene.start
              end
            ensure
              @done = true
            end
          end

          def multiz_setup_pvp_option!
            return false unless @options.is_a?(Array) && @sprites && @viewport
            return true if @multiz_pvp_injected

            @multiz_pvp_injected = true
            pvp_label = MultiZ::I18n.t(:menu_pvp_short)
            menu_ref = self
            @options << [pvp_label, "pokemonA", "pokemonB", proc {
              menu_ref.multiz_launch_pvp!
            }]
            @count = @options.size

            # Restore last_menu_index if it pointed to the newly appended PvP option
            if defined?($PokemonGlobal) && $PokemonGlobal && $PokemonGlobal.respond_to?(:last_menu_index)
              last_idx = $PokemonGlobal.last_menu_index
              if last_idx.is_a?(Integer) && last_idx >= 0 && last_idx < @count
                @option = last_idx
              end
            end
            @option = 0 if !@option.is_a?(Integer) || @option < 0 || @option >= @count

            # Compact 44px row height when 8+ entries so 24 + 44*8 = 376px <= 384px screen
            if @count >= 8
              @multiz_row_h   = 44
              @multiz_icon_y0 = 34
              @multiz_txt_y0  = 18
              @multiz_sel_y0  = 8
            else
              @multiz_row_h   = 48
              @multiz_icon_y0 = 36
              @multiz_txt_y0  = 20
              @multiz_sel_y0  = 10
            end

            vp_h = 24 + @multiz_row_h * @count
            if @viewport.respond_to?(:rect=) && defined?(Rect) && defined?(Graphics)
              @viewport.rect = Rect.new(Graphics.width - 204, 0, 200, vp_h)
            elsif @viewport.respond_to?(:rect) && @viewport.rect && @viewport.rect.respond_to?(:height=)
              @viewport.rect.height = vp_h
            end

            if @sprites["bgMid"]
              @sprites["bgMid"].zoom_y = @multiz_row_h * @count
              if @sprites["bgBtm"]
                @sprites["bgBtm"].y = 12 + @sprites["bgMid"].zoom_y
              end
            end

            if @sprites["sel"]
              @sprites["sel"].y = @multiz_sel_y0 + @multiz_row_h * @option
            end

            # Create icon sprite for the appended PvP entry
            if defined?(Sprite) && !@sprites[pvp_label]
              pvp_spr = Sprite.new(@viewport)
              idx = (@option == @count - 1) ? 2 : 1
              path = multiz_safe_icon_path(@options[@count - 1][idx])
              begin
                pvp_spr.bmp("Graphics/Pictures/DP Pause Menu/#{path}") if pvp_spr.respond_to?(:bmp)
              rescue Exception => e
                MultiZ.log("DP_PauseMenu PvP icon load warning: #{e.class}: #{e.message}")
              end
              pvp_spr.center_origins if pvp_spr.respond_to?(:center_origins)
              @sprites[pvp_label] = pvp_spr
            end

            # Redraw option labels and reposition all option icons cleanly
            if @sprites["txt"] && @sprites["txt"].respond_to?(:clear)
              @sprites["txt"].clear
            end
            base_col = defined?(DP_PauseMenu::BaseColor) ? DP_PauseMenu::BaseColor : (defined?(Color) ? Color.new(250, 250, 250) : nil)
            shad_col = defined?(DP_PauseMenu::ShadowColor) ? DP_PauseMenu::ShadowColor : (defined?(Color) ? Color.new(75, 75, 75) : nil)

            i = 0
            while i < @count
              opt = @options[i]
              if @sprites["txt"] && @sprites["txt"].respond_to?(:draw)
                @sprites["txt"].draw([opt[0], 68, @multiz_txt_y0 + @multiz_row_h * i, 0, base_col, shad_col])
              end
              spr = @sprites[opt[0]]
              if spr
                idx = (i == @option) ? 2 : 1
                path = multiz_safe_icon_path(opt[idx])
                begin
                  spr.bmp("Graphics/Pictures/DP Pause Menu/#{path}") if spr.respond_to?(:bmp)
                rescue Exception
                end
                if spr.respond_to?(:xyz=)
                  spr.xyz = 39, @multiz_icon_y0 + @multiz_row_h * i
                else
                  spr.x = 39 if spr.respond_to?(:x=)
                  spr.y = @multiz_icon_y0 + @multiz_row_h * i if spr.respond_to?(:y=)
                end
              end
              i += 1
            end

            true
          end

          def main
            unless multiz_setup_pvp_option!
              return multiz_orig_main
            end

            row_h  = @multiz_row_h || 48
            sel_y0 = @multiz_sel_y0 || 10
            changed = false
            confirmed = false

            loop do
              update
              old = @option

              # Instant PvP shortcut (F7)
              if defined?(Input::F7) && Input.trigger?(Input::F7)
                multiz_launch_pvp!
                break
              end

              # Pokémon Z Pokévial shortcut (Input::X)
              if defined?(Input::X) && Input.trigger?(Input::X) &&
                 defined?(USOSACTUALES) && defined?(MAXIMOUSOS) &&
                 defined?($PokemonBag) && $PokemonBag &&
                 (($PokemonBag.pbQuantity(:POKEVIAL) rescue 0) > 0)
                cantheal = false
                if $game_variables[USOSACTUALES] < 1
                  Kernel.pbMessage(_INTL("El Pokévial está vacío. Recárgalo en el Centro Pokémon.",
                    $game_variables[MAXIMOUSOS]))
                  cantheal = true
                end
                if !cantheal && Kernel.pbConfirmMessage(_INTL("¿Quieres curar a tu equipo con el Pokévial? Le quedan {1} usos de {2}.",
                  $game_variables[USOSACTUALES], $game_variables[MAXIMOUSOS]))
                  for pkmn in $Trainer.party
                    pkmn.heal
                  end
                  Kernel.pbMessage(_INTL("¡Tu equipo ha sido curado!"))
                  $game_variables[USOSACTUALES] = $game_variables[USOSACTUALES] - 1
                end
              end

              # Pokémon Z PokéRider shortcut (Input::Y)
              if defined?(Input::Y) && Input.trigger?(Input::Y) &&
                 defined?($PokemonBag) && $PokemonBag &&
                 (($PokemonBag.pbQuantity(:POKERIDER) rescue 0) > 0) &&
                 defined?(useMoveFly)
                outdoors = (defined?(MetadataOutdoor) && defined?(pbGetMetadata)) ? pbGetMetadata($game_map.map_id, MetadataOutdoor) : false
                if !outdoors || $game_switches[444] == true || $game_switches[801] == true
                  Kernel.pbMessage(_INTL("No puedes viajar aquí."))
                  next 0
                end
                @done = true
                useMoveFly
              end

              # Pokémon Z DexNav shortcut (Input::Z)
              if defined?(Input::Z) && Input.trigger?(Input::Z) &&
                 defined?(EncounterListUI) &&
                 defined?($PokemonBag) && $PokemonBag &&
                 (($PokemonBag.pbQuantity(:DEXNAV) rescue 0) > 0)
                EncounterListUI.new
                next 1
              end

              if Input.repeat?(Input::DOWN)
                pbSEPlay("VoltorbFlipMark") if defined?(pbSEPlay)
                @option += 1
                @option = 0 if @option >= @count
                changed = true
              end

              if Input.repeat?(Input::UP)
                pbSEPlay("VoltorbFlipMark") if defined?(pbSEPlay)
                @option -= 1
                @option = @count - 1 if @option < 0
                changed = true
              end

              if defined?($mouse) && $mouse
                i = 0
                while i < @count
                  if i != @option && $mouse.inArea?(316, 14 + row_h * i, 184, row_h)
                    @option = i
                    changed = true
                  end
                  i += 1
                end
              end

              confirmed = (defined?($mouse) && $mouse && $mouse.x >= 316 && $mouse.x <= 500 &&
                           $mouse.y >= 14 && $mouse.y <= 14 + row_h * @count && $mouse.click?)
              confirmed = true if Input.trigger?(Input::C)

              if changed
                if defined?($PokemonGlobal) && $PokemonGlobal && $PokemonGlobal.respond_to?(:last_menu_index=)
                  $PokemonGlobal.last_menu_index = @option
                end
                old_spr = @sprites[@options[old][0]]
                if old_spr
                  path = multiz_safe_icon_path(@options[old][1])
                  begin
                    old_spr.bmp("Graphics/Pictures/DP Pause Menu/#{path}") if old_spr.respond_to?(:bmp)
                  rescue Exception
                  end
                  old_spr.angle = 0 if old_spr.respond_to?(:angle=)
                  old_spr.zoom_x = 1 if old_spr.respond_to?(:zoom_x=)
                  old_spr.zoom_y = 1 if old_spr.respond_to?(:zoom_y=)
                end
                if @sprites["sel"]
                  @sprites["sel"].y = sel_y0 + row_h * @option
                end
                new_spr = @sprites[@options[@option][0]]
                if new_spr
                  path = multiz_safe_icon_path(@options[@option][2])
                  begin
                    new_spr.bmp("Graphics/Pictures/DP Pause Menu/#{path}") if new_spr.respond_to?(:bmp)
                  rescue Exception
                  end
                end
                changed = false
                @scaling = 0
              end

              if confirmed
                @options[@option][3].call if @options[@option] && @options[@option][3]
                Input.update if defined?(Input)
              end
              confirmed = false
              break if Input.trigger?(Input::B) || @done
            end

            dispose
            if @globalVp && @globalVp.respond_to?(:disposed?) && !@globalVp.disposed?
              @globalVp.dispose rescue nil
            end
          end
        end

        true
      end

      def game_id
        "pokemon_z"
      end

      def game_name
        "Pokémon Z"
      end

      def detect?
        return true if defined?(DP_PauseMenu)
        return true if defined?(POKEBATTLE_POINTS_VARIABLE)
        return true if defined?(CRIT_OVERRIDE_SWITCH) && File.exist?("mkxp.json")
        false
      end

      def default_language
        :es
      end

      def extra_rule_definitions
        [
          { :key => "inverse",  :label_key => :rules_inverse,  :default => false },
          { :key => "no_crits", :label_key => :rules_no_crits, :default => false }
        ]
      end

      def install_pause_menu_hook!
        dp_hooked = self.class.install_dp_pause_menu_hook!
        std_hooked = super
        self.class.install_battle_patches!
        dp_hooked || std_hooked
      end

      def snapshot_adventure_state
        snap = super
        snap[:prev_active_pvp_battle] = self.class.active_pvp_battle
        self.class.active_pvp_battle = true

        points_var = defined?(POKEBATTLE_POINTS_VARIABLE) ? POKEBATTLE_POINTS_VARIABLE : DEFAULT_POINTS_VARIABLE
        crit_sw    = defined?(CRIT_OVERRIDE_SWITCH) ? CRIT_OVERRIDE_SWITCH : DEFAULT_CRIT_OVERRIDE_SWITCH
        fixed_sw   = defined?(FIXED_DMG_OVERRIDE_SWITCH) ? FIXED_DMG_OVERRIDE_SWITCH : DEFAULT_FIXED_DMG_SWITCH

        if defined?($game_variables) && $game_variables
          snap[:points_var_id]  = points_var
          snap[:points_var_val] = $game_variables[points_var]
        end

        if defined?($game_switches) && $game_switches
          snap[:crit_switch_id]       = crit_sw
          snap[:crit_switch_val]      = $game_switches[crit_sw]
          snap[:fixed_dmg_switch_id]  = fixed_sw
          snap[:fixed_dmg_switch_val] = $game_switches[fixed_sw]
          # Pokemon Z story switches 279 and 453 force-abort battles on turn 2/3
          snap[:story_abort_279]      = $game_switches[279]
          snap[:story_abort_453]      = $game_switches[453]

          # Force story battle override switches OFF during PvP to prevent asymmetric desyncs
          $game_switches[crit_sw]  = false
          $game_switches[fixed_sw] = false
          $game_switches[279]      = false
          $game_switches[453]      = false
        end

        snap
      end

      def restore_adventure_state(snap)
        prev_active = (snap.is_a?(Hash) && snap.key?(:prev_active_pvp_battle)) ? !!snap[:prev_active_pvp_battle] : false
        self.class.active_pvp_battle = prev_active
        unless prev_active
          self.class.active_pvp_no_crits = false
          self.class.active_pvp_inverse  = false
          if defined?(PBTypes) && PBTypes.respond_to?(:setInverse)
            PBTypes.setInverse(false)
          end
        end

        if snap.is_a?(Hash)
          if snap.key?(:points_var_id) && defined?($game_variables) && $game_variables
            $game_variables[snap[:points_var_id]] = snap[:points_var_val]
          end
          if defined?($game_switches) && $game_switches
            if snap.key?(:crit_switch_id)
              $game_switches[snap[:crit_switch_id]] = snap[:crit_switch_val]
            end
            if snap.key?(:fixed_dmg_switch_id)
              $game_switches[snap[:fixed_dmg_switch_id]] = snap[:fixed_dmg_switch_val]
            end
            if snap.key?(:story_abort_279)
              $game_switches[279] = snap[:story_abort_279]
            end
            if snap.key?(:story_abort_453)
              $game_switches[453] = snap[:story_abort_453]
            end
          end
        end

        super(snap)
      end

      def with_battle_rules(rules, battle)
        self.class.install_battle_patches!

        adapter_opts = (rules.is_a?(Hash) && rules["adapter_options"].is_a?(Hash)) ? rules["adapter_options"] : {}
        no_crits = !!adapter_opts["no_crits"]
        inverse  = !!adapter_opts["inverse"]

        prev_battle   = self.class.active_pvp_battle
        prev_no_crits = self.class.active_pvp_no_crits
        prev_inverse  = self.class.active_pvp_inverse

        self.class.active_pvp_battle   = true
        self.class.active_pvp_no_crits = no_crits
        self.class.active_pvp_inverse  = inverse
        if defined?(PBTypes) && PBTypes.respond_to?(:setInverse)
          PBTypes.setInverse(inverse)
        end

        begin
          yield if block_given?
        ensure
          self.class.active_pvp_battle   = prev_battle
          self.class.active_pvp_no_crits = prev_no_crits
          self.class.active_pvp_inverse  = prev_inverse
          if defined?(PBTypes) && PBTypes.respond_to?(:setInverse)
            PBTypes.setInverse(prev_inverse)
          end
        end
      end

      def create_battle(scene, p1, p2, player, opponent, session, rules, rng_seed)
        self.class.install_battle_patches!

        adapter_opts = (rules.is_a?(Hash) && rules["adapter_options"].is_a?(Hash)) ? rules["adapter_options"] : {}
        inverse = !!adapter_opts["inverse"]

        battle = nil
        begin
          battle = MultiZ::Battle::PvPBattle.new(scene, p1, p2, player, opponent, session, rules, rng_seed, self, inverse)
        rescue ArgumentError => e
          if e.message.to_s =~ /wrong number of arguments/i
            battle = MultiZ::Battle::PvPBattle.new(scene, p1, p2, player, opponent, session, rules, rng_seed, self)
          else
            raise
          end
        end

        if battle.respond_to?(:inverse=)
          battle.inverse = inverse
        end
        if defined?(PBTypes) && PBTypes.respond_to?(:setInverse)
          PBTypes.setInverse(inverse)
        end
        battle
      end
    end
  end
end

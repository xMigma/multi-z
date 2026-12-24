#===============================================================================
# MultiZ/core/battle/serializer.rb
# Safe JSON-compatible serialization/deserialization for Pokémon Essentials
# trainers and Pokémon (v16-v17), plus non-mutating rule preparation (egg
# filtering, healing, Flat Lv. 50 / Flat Lv. 100 normalization, Team Preview).
#===============================================================================

module MultiZ
  module Battle
    module Serializer
      STANDARD_PKMN_IVARS = [
        "@species", "@exp", "@level", "@name", "@personalID", "@trainerID",
        "@form", "@hp", "@totalhp", "@attack", "@defense", "@speed",
        "@spatk", "@spdef", "@status", "@statusCount", "@item",
        "@itemRecycle", "@itemInitial", "@belch", "@happiness", "@pokerus",
        "@ballused", "@ot", "@otgender", "@language", "@abilityflag",
        "@genderflag", "@natureflag", "@shinyflag", "@eggsteps", "@iv",
        "@ev", "@moves", "@firstmoves", "@mail", "@fused", "@ribbons",
        "@markings", "@obtainMode", "@obtainMap", "@obtainLevel",
        "@obtainText", "@hatchedMap", "@timeReceived", "@timeEggHatched",
        "@forcedForm", "@formTime", "@cool", "@beauty", "@cute", "@smart",
        "@tough", "@sheen"
      ]

      # Lightweight fallback classes used when running unit tests outside RGSS.
      class StubTrainer
        attr_accessor :name, :id, :trainertype, :outfit, :metaID, :badges

        def initialize(name, trainertype)
          @name        = name.to_s
          @trainertype = trainertype.to_i
          @id          = 0
          @outfit      = 0
          @metaID      = 0
          @badges      = []
        end
      end

      class StubMove
        attr_accessor :id, :pp, :ppup, :totalpp

        def initialize(id, pp = 15, ppup = 0)
          @id      = id.to_i
          @ppup    = ppup.to_i
          @totalpp = (pp.to_i > 0 ? pp.to_i : 15) + (@ppup * 3)
          @pp      = pp.to_i
        end
      end

      class StubPokemon
        attr_accessor :species, :level, :exp, :name, :personalID, :trainerID
        attr_accessor :form, :hp, :totalhp, :attack, :defense, :speed, :spatk, :spdef
        attr_accessor :status, :statusCount, :item, :happiness, :pokerus
        attr_accessor :ballused, :ot, :otgender, :language
        attr_accessor :abilityflag, :genderflag, :natureflag, :shinyflag
        attr_accessor :eggsteps, :iv, :ev, :moves, :forcedForm

        def initialize(species, level)
          @species     = species.to_i
          @level       = level.to_i
          @exp         = @level * @level * @level
          @name        = "Pkmn#{@species}"
          @personalID  = 0
          @trainerID   = 0
          @form        = 0
          @status      = 0
          @statusCount = 0
          @item        = 0
          @happiness   = 70
          @pokerus     = 0
          @ballused    = 0
          @ot          = ""
          @otgender    = 0
          @language    = 2
          @abilityflag = nil
          @genderflag  = nil
          @natureflag  = nil
          @shinyflag   = nil
          @eggsteps    = 0
          @iv          = [0, 0, 0, 0, 0, 0]
          @ev          = [0, 0, 0, 0, 0, 0]
          @moves       = []
          @forcedForm  = nil
          calcStats
          @hp          = @totalhp
        end

        def egg?
          @eggsteps.to_i > 0
        end

        def isEgg?
          egg?
        end

        def fainted?
          @hp.to_i <= 0
        end

        def isFainted?
          fainted?
        end

        def growthrate
          0
        end

        def calcStats
          base = 50
          @totalhp = (((2 * base + @iv[0].to_i + (@ev[0].to_i / 4)) * @level) / 100) + @level + 10
          @attack  = (((2 * base + @iv[1].to_i + (@ev[1].to_i / 4)) * @level) / 100) + 5
          @defense = (((2 * base + @iv[2].to_i + (@ev[2].to_i / 4)) * @level) / 100) + 5
          @speed   = (((2 * base + @iv[3].to_i + (@ev[3].to_i / 4)) * @level) / 100) + 5
          @spatk   = (((2 * base + @iv[4].to_i + (@ev[4].to_i / 4)) * @level) / 100) + 5
          @spdef   = (((2 * base + @iv[5].to_i + (@ev[5].to_i / 4)) * @level) / 100) + 5
          @hp = @totalhp if @hp.nil? || @hp > @totalhp
        end

        def heal
          calcStats
          @hp = @totalhp
          @status = 0
          @statusCount = 0
          @moves.each do |m|
            next unless m
            m.pp = m.totalpp if m.respond_to?(:pp=) && m.respond_to?(:totalpp)
          end
        end
      end

      def self.pokemon_egg?(pkmn)
        return true if pkmn.nil?
        if pkmn.is_a?(Hash)
          return pkmn["eggsteps"].to_i > 0
        end
        return true if pkmn.respond_to?(:egg?) && pkmn.egg?
        return true if pkmn.respond_to?(:isEgg?) && pkmn.isEgg?
        return true if pkmn.respond_to?(:eggsteps) && pkmn.eggsteps.to_i > 0
        false
      end

      def self.json_scalar?(val)
        val.nil? || val.is_a?(Integer) || val.is_a?(Float) ||
          val.is_a?(String) || val.is_a?(TrueClass) || val.is_a?(FalseClass)
      end

      def self.serialize_trainer(trainer)
        return {} unless trainer
        return trainer.dup if trainer.is_a?(Hash)
        badges = []
        if trainer.respond_to?(:badges) && trainer.badges.is_a?(Array)
          badges = trainer.badges.map { |b| !!b }
        end
        {
          "name"        => (trainer.respond_to?(:name) ? trainer.name.to_s : "Trainer"),
          "id"          => (trainer.respond_to?(:id) ? trainer.id.to_i : 0),
          "trainertype" => (trainer.respond_to?(:trainertype) ? trainer.trainertype.to_i : 0),
          "outfit"      => (trainer.respond_to?(:outfit) ? trainer.outfit.to_i : 0),
          "metaID"      => (trainer.respond_to?(:metaID) ? trainer.metaID.to_i : 0),
          "badges"      => badges
        }
      end

      def self.deserialize_trainer(hash, adapter = nil)
        return hash unless hash.is_a?(Hash)
        name        = (hash["name"] || "Rival").to_s
        trainertype = hash["trainertype"].to_i

        trainer = nil
        if adapter && adapter.respond_to?(:build_trainer)
          trainer = adapter.build_trainer(name, trainertype)
        elsif defined?(PokeBattle_Trainer)
          trainer = PokeBattle_Trainer.new(name, trainertype)
        else
          trainer = StubTrainer.new(name, trainertype)
        end

        trainer.id     = hash["id"].to_i     if trainer.respond_to?(:id=)
        trainer.outfit = hash["outfit"].to_i if trainer.respond_to?(:outfit=)
        trainer.metaID = hash["metaID"].to_i if trainer.respond_to?(:metaID=)
        if hash["badges"].is_a?(Array) && trainer.respond_to?(:badges=)
          trainer.badges = hash["badges"].map { |b| !!b }
        end
        trainer
      end

      def self.serialize_pokemon(pkmn)
        return nil unless pkmn
        return deep_dup_hash(pkmn) if pkmn.is_a?(Hash)

        form_val = 0
        begin
          form_val = pkmn.respond_to?(:form) ? (pkmn.form || 0).to_i : 0
        rescue Exception
          form_val = (pkmn.instance_variable_get(:@form) || 0).to_i
        end

        ivs = [0, 0, 0, 0, 0, 0]
        if pkmn.respond_to?(:iv) && pkmn.iv.is_a?(Array)
          6.times { |i| ivs[i] = pkmn.iv[i].to_i }
        end

        evs = [0, 0, 0, 0, 0, 0]
        if pkmn.respond_to?(:ev) && pkmn.ev.is_a?(Array)
          6.times { |i| evs[i] = pkmn.ev[i].to_i }
        end

        moves_arr = []
        if pkmn.respond_to?(:moves) && pkmn.moves.is_a?(Array)
          pkmn.moves.each do |m|
            next unless m && m.respond_to?(:id) && m.id.to_i > 0
            moves_arr << {
              "id"   => m.id.to_i,
              "pp"   => (m.respond_to?(:pp) ? m.pp.to_i : 0),
              "ppup" => (m.respond_to?(:ppup) ? m.ppup.to_i : 0)
            }
          end
        end

        type1_val = -1
        type2_val = -1
        begin
          type1_val = pkmn.respond_to?(:type1) ? pkmn.type1.to_i : -1
          type2_val = pkmn.respond_to?(:type2) ? pkmn.type2.to_i : type1_val
        rescue Exception
          type1_val = -1
          type2_val = -1
        end

        is_female = false
        is_shiny  = false
        begin
          is_female = pkmn.respond_to?(:isFemale?) ? !!pkmn.isFemale? : (read_flag(pkmn, :genderflag, :@genderflag) == 1)
          is_shiny  = pkmn.respond_to?(:isShiny?) ? !!pkmn.isShiny? : (read_flag(pkmn, :shinyflag, :@shinyflag) == true)
        rescue Exception
        end

        data = {
          "species"     => (pkmn.respond_to?(:species) ? pkmn.species.to_i : 0),
          "level"       => (pkmn.respond_to?(:level) ? pkmn.level.to_i : 1),
          "exp"         => (pkmn.respond_to?(:exp) ? pkmn.exp.to_i : 0),
          "name"        => (pkmn.respond_to?(:name) ? pkmn.name.to_s : ""),
          "personalID"  => (pkmn.respond_to?(:personalID) ? pkmn.personalID.to_i : 0),
          "trainerID"   => (pkmn.respond_to?(:trainerID) ? pkmn.trainerID.to_i : 0),
          "form"        => form_val,
          "type1"       => type1_val,
          "type2"       => type2_val,
          "female"      => is_female,
          "shiny"       => is_shiny,
          "hp"          => (pkmn.respond_to?(:hp) ? pkmn.hp.to_i : 0),
          "status"      => (pkmn.respond_to?(:status) ? pkmn.status.to_i : 0),
          "statusCount" => (pkmn.respond_to?(:statusCount) ? pkmn.statusCount.to_i : 0),
          "item"        => (pkmn.respond_to?(:item) ? pkmn.item.to_i : 0),
          "happiness"   => (pkmn.respond_to?(:happiness) ? pkmn.happiness.to_i : 70),
          "pokerus"     => (pkmn.respond_to?(:pokerus) ? pkmn.pokerus.to_i : 0),
          "ballused"    => (pkmn.respond_to?(:ballused) ? pkmn.ballused.to_i : 0),
          "ot"          => (pkmn.respond_to?(:ot) ? pkmn.ot.to_s : ""),
          "otgender"    => (pkmn.respond_to?(:otgender) ? pkmn.otgender.to_i : 0),
          "language"    => (pkmn.respond_to?(:language) ? pkmn.language.to_i : 2),
          "abilityflag" => read_flag(pkmn, :abilityflag, :@abilityflag),
          "genderflag"  => read_flag(pkmn, :genderflag, :@genderflag),
          "natureflag"  => read_flag(pkmn, :natureflag, :@natureflag),
          "shinyflag"   => read_flag(pkmn, :shinyflag, :@shinyflag),
          "eggsteps"    => (pkmn.respond_to?(:eggsteps) ? pkmn.eggsteps.to_i : 0),
          "iv"          => ivs,
          "ev"          => evs,
          "moves"       => moves_arr
        }

        if pkmn.instance_variable_defined?(:@forcedForm)
          ff = pkmn.instance_variable_get(:@forcedForm)
          data["forcedForm"] = ff if json_scalar?(ff) && !ff.nil?
        elsif pkmn.respond_to?(:forcedForm)
          ff = pkmn.forcedForm
          data["forcedForm"] = ff if json_scalar?(ff) && !ff.nil?
        end

        extra = {}
        pkmn.instance_variables.each do |ivar|
          ivar_name = ivar.to_s
          next if STANDARD_PKMN_IVARS.include?(ivar_name)
          val = pkmn.instance_variable_get(ivar)
          if json_scalar?(val)
            extra[ivar_name] = val
          end
        end
        data["extra"] = extra unless extra.empty?

        data
      end

      def self.deserialize_pokemon(hash)
        return nil unless hash
        return hash unless hash.is_a?(Hash)

        species = hash["species"].to_i
        level   = hash["level"].to_i
        level   = 1 if level < 1

        if defined?(PokeBattle_Pokemon)
          arity = PokeBattle_Pokemon.instance_method(:initialize).arity
          if arity <= -4 || arity >= 4
            pkmn = PokeBattle_Pokemon.new(species, level, nil, false)
          else
            pkmn = PokeBattle_Pokemon.new(species, level)
          end
        else
          pkmn = StubPokemon.new(species, level)
        end

        assign_attr(pkmn, :personalID, :@personalID, hash["personalID"].to_i)
        assign_attr(pkmn, :trainerID,  :@trainerID,  hash["trainerID"].to_i)
        assign_attr(pkmn, :ot,         :@ot,         (hash["ot"] || "").to_s)
        assign_attr(pkmn, :otgender,   :@otgender,   hash["otgender"].to_i)
        assign_attr(pkmn, :language,   :@language,   hash["language"].to_i)
        if hash["name"] && hash["name"].to_s != ""
          assign_attr(pkmn, :name, :@name, hash["name"].to_s)
        end

        assign_attr(pkmn, :abilityflag, :@abilityflag, hash["abilityflag"])
        assign_attr(pkmn, :genderflag,  :@genderflag,  hash["genderflag"])
        assign_attr(pkmn, :natureflag,  :@natureflag,  hash["natureflag"])
        assign_attr(pkmn, :shinyflag,   :@shinyflag,   hash["shinyflag"])

        assign_attr(pkmn, :happiness, :@happiness, hash.key?("happiness") ? hash["happiness"].to_i : 70)
        assign_attr(pkmn, :pokerus,   :@pokerus,   hash["pokerus"].to_i)
        assign_attr(pkmn, :ballused,  :@ballused,  hash["ballused"].to_i)
        assign_attr(pkmn, :eggsteps,  :@eggsteps,  hash["eggsteps"].to_i)

        # Restore form without triggering unwanted map/time form overrides.
        pkmn.instance_variable_set(:@form, hash["form"].to_i)
        if hash.key?("forcedForm")
          pkmn.instance_variable_set(:@forcedForm, hash["forcedForm"])
        end

        # Restore exp & level (Essentials v16 derives level from @exp).
        if hash.key?("exp") && hash["exp"].to_i > 0 && pkmn.respond_to?(:exp=)
          pkmn.exp = hash["exp"].to_i
        end
        if pkmn.respond_to?(:level) && pkmn.level.to_i != level
          if pkmn.respond_to?(:level=)
            pkmn.level = level
          elsif defined?(PBExperience) && pkmn.respond_to?(:growthrate) && pkmn.respond_to?(:exp=)
            pkmn.exp = PBExperience.pbGetStartExperience(level, pkmn.growthrate)
          end
        end

        if hash["iv"].is_a?(Array)
          ivs = [0, 0, 0, 0, 0, 0]
          6.times { |i| ivs[i] = hash["iv"][i].to_i }
          assign_attr(pkmn, :iv, :@iv, ivs)
        end

        if hash["ev"].is_a?(Array)
          evs = [0, 0, 0, 0, 0, 0]
          6.times { |i| evs[i] = hash["ev"][i].to_i }
          assign_attr(pkmn, :ev, :@ev, evs)
        end

        assign_attr(pkmn, :item, :@item, hash["item"].to_i)

        built_moves = []
        raw_moves = hash["moves"].is_a?(Array) ? hash["moves"] : []
        raw_moves.each do |m_hash|
          next unless m_hash.is_a?(Hash)
          m_id = m_hash["id"].to_i
          next if m_id <= 0
          m_pp   = m_hash["pp"].to_i
          m_ppup = m_hash["ppup"].to_i
          if defined?(PBMove)
            mv = PBMove.new(m_id)
            mv.ppup = m_ppup if mv.respond_to?(:ppup=)
            mv.pp   = m_pp   if mv.respond_to?(:pp=)
          else
            mv = StubMove.new(m_id, m_pp, m_ppup)
          end
          built_moves << mv
          break if built_moves.length >= 4
        end
        if defined?(PBMove)
          while built_moves.length < 4
            built_moves << PBMove.new(0)
          end
        end
        assign_attr(pkmn, :moves, :@moves, built_moves)

        if hash["extra"].is_a?(Hash)
          hash["extra"].each do |ivar_name, val|
            next unless ivar_name.is_a?(String) && ivar_name[0, 1] == "@"
            next if STANDARD_PKMN_IVARS.include?(ivar_name)
            next unless json_scalar?(val)
            pkmn.instance_variable_set(ivar_name.to_sym, val)
          end
        end

        pkmn.calcStats if pkmn.respond_to?(:calcStats)

        assign_attr(pkmn, :status,      :@status,      hash["status"].to_i)
        assign_attr(pkmn, :statusCount, :@statusCount, hash["statusCount"].to_i)

        hp_val = hash.key?("hp") ? hash["hp"].to_i : (pkmn.respond_to?(:totalhp) ? pkmn.totalhp.to_i : 1)
        max_hp = pkmn.respond_to?(:totalhp) ? pkmn.totalhp.to_i : hp_val
        hp_val = max_hp if max_hp > 0 && hp_val > max_hp
        hp_val = 0 if hp_val < 0
        assign_attr(pkmn, :hp, :@hp, hp_val)

        pkmn
      end

      def self.serialize_party(party)
        return [] unless party.is_a?(Array)
        result = []
        party.each do |pkmn|
          next unless pkmn
          result << serialize_pokemon(pkmn)
        end
        result
      end

      def self.deserialize_party(arr)
        return [] unless arr.is_a?(Array)
        result = []
        arr.each do |entry|
          next unless entry
          result << deserialize_pokemon(entry)
        end
        result
      end

      # Returns cloned, egg-filtered, healed, level-normalized Pokémon objects
      # without mutating the original party.
      def self.prepare_party_objects_for_rules(party, rules = nil)
        return [] unless party.is_a?(Array)
        norm_rules = rules.is_a?(Hash) ? rules : {}
        level_mode = (norm_rules["level_mode"] || "actual").to_s
        target_level = nil
        if level_mode == "flat50"
          target_level = 50
        elsif level_mode == "flat100"
          target_level = 100
        end

        prepared = []
        party.each do |orig|
          next if orig.nil?
          next if pokemon_egg?(orig)

          clone = clone_pokemon(orig)
          next if clone.nil? || pokemon_egg?(clone)

          (clone.makeUnmega rescue nil)   if clone.respond_to?(:makeUnmega)
          (clone.makeUnprimal rescue nil) if clone.respond_to?(:makeUnprimal)

          if target_level
            if defined?(PBExperience) && clone.respond_to?(:growthrate) && clone.respond_to?(:exp=)
              clone.exp = PBExperience.pbGetStartExperience(target_level, clone.growthrate)
            elsif clone.respond_to?(:level=)
              clone.level = target_level
            end
            if clone.respond_to?(:level) && clone.level.to_i != target_level && clone.respond_to?(:level=)
              clone.level = target_level
            end
            clone.calcStats if clone.respond_to?(:calcStats)
          end

          heal_clone!(clone)
          prepared << clone
        end
        prepared
      end

      # Returns cloned, egg-filtered, healed, level-normalized Pokémon objects
      # without mutating the original party.
      def self.prepare_party_for_rules(party, rules = nil)
        prepare_party_objects_for_rules(party, rules)
      end

      # Convenience helper returning JSON-safe party DTO array directly.
      def self.prepare_party_dto_for_rules(party, rules = nil)
        serialize_party(prepare_party_objects_for_rules(party, rules))
      end

      # Lightweight summary array for Team Preview (includes sprite & type metadata).
      def self.party_summary(party_hashes)
        return [] unless party_hashes.is_a?(Array)
        party_hashes.map do |entry|
          h = entry.is_a?(Hash) ? entry : serialize_pokemon(entry)
          {
            "species"    => h["species"].to_i,
            "level"      => h["level"].to_i,
            "form"       => h["form"].to_i,
            "type1"      => h.key?("type1") ? h["type1"].to_i : -1,
            "type2"      => h.key?("type2") ? h["type2"].to_i : -1,
            "female"     => !!h["female"],
            "shiny"      => !!h["shiny"],
            "item"       => h["item"].to_i,
            "genderflag" => h["genderflag"],
            "shinyflag"  => h["shinyflag"],
            "name"       => h["name"].to_s
          }
        end
      end

      def self.clone_pokemon(orig)
        return deserialize_pokemon(orig) if orig.is_a?(Hash)
        begin
          return Marshal.load(Marshal.dump(orig))
        rescue Exception
          return deserialize_pokemon(serialize_pokemon(orig))
        end
      end

      def self.heal_clone!(clone)
        saved_nuz = nil
        has_nuz = defined?($PokemonGlobal) && $PokemonGlobal &&
                  $PokemonGlobal.respond_to?(:nuzlocke) &&
                  $PokemonGlobal.respond_to?(:nuzlocke=)
        if has_nuz
          saved_nuz = $PokemonGlobal.nuzlocke
          $PokemonGlobal.nuzlocke = false
        end
        begin
          clone.heal if clone.respond_to?(:heal)
          clone.calcStats if clone.respond_to?(:calcStats)
          if clone.respond_to?(:totalhp) && clone.respond_to?(:hp=)
            clone.hp = clone.totalhp.to_i if clone.totalhp.to_i > 0
          end
          clone.status = 0 if clone.respond_to?(:status=)
          clone.statusCount = 0 if clone.respond_to?(:statusCount=)
          if clone.respond_to?(:moves) && clone.moves.is_a?(Array)
            clone.moves.each do |m|
              next unless m && m.respond_to?(:pp=) && m.respond_to?(:totalpp)
              m.pp = m.totalpp
            end
          end
        ensure
          $PokemonGlobal.nuzlocke = saved_nuz if has_nuz
        end
      end

      def self.read_flag(obj, reader, ivar)
        if obj.respond_to?(reader)
          obj.send(reader)
        elsif obj.instance_variable_defined?(ivar)
          obj.instance_variable_get(ivar)
        else
          nil
        end
      end

      def self.assign_attr(obj, name, ivar, val)
        setter = "#{name}=".to_sym
        if obj.respond_to?(setter)
          obj.send(setter, val)
        else
          obj.instance_variable_set(ivar, val)
        end
      end

      def self.deep_dup_hash(obj)
        case obj
        when Hash
          out = {}
          obj.each { |k, v| out[k] = deep_dup_hash(v) }
          out
        when Array
          obj.map { |v| deep_dup_hash(v) }
        when String
          obj.dup
        else
          obj
        end
      end
    end
  end
end

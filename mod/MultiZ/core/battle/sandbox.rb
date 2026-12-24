#===============================================================================
# MultiZ/core/battle/sandbox.rb
# Guarantees PvP battles leave the player's save, party, bag, money, Nuzlocke
# state, and game-specific adventure state completely untouched — even on
# exception, disconnect, or desync.
#===============================================================================

module MultiZ
  module Battle
    class Sandbox
      def initialize(adapter = nil)
        @adapter = adapter
      end

      def with_sandbox(rules = nil)
        snap = capture_snapshot(rules)
        begin
          yield
        ensure
          restore_snapshot(snap)
        end
      end

      private

      def capture_snapshot(rules)
        snap = {
          :has_party    => false,
          :party_dump   => nil,
          :party_fallback => nil,
          :has_money    => false,
          :money        => nil,
          :has_bag      => false,
          :bag_dump     => nil,
          :has_nuzlocke => false,
          :nuzlocke     => nil,
          :adapter_snap => nil
        }

        if defined?($Trainer) && $Trainer
          if $Trainer.respond_to?(:party) && $Trainer.respond_to?(:party=)
            snap[:has_party] = true
            begin
              snap[:party_dump] = Marshal.dump($Trainer.party)
            rescue Exception => e
              MultiZ.log("Sandbox party Marshal.dump fallback: #{e.message}")
              snap[:party_fallback] = MultiZ::Battle::Serializer.serialize_party($Trainer.party)
            end
          end

          if $Trainer.respond_to?(:money) && $Trainer.respond_to?(:money=)
            snap[:has_money] = true
            snap[:money] = $Trainer.money
          end
        end

        if defined?($PokemonBag) && $PokemonBag
          begin
            snap[:bag_dump] = Marshal.dump($PokemonBag)
            snap[:has_bag] = true
          rescue Exception => e
            MultiZ.log("Sandbox bag Marshal.dump warning: #{e.message}")
          end
        end

        if defined?($PokemonGlobal) && $PokemonGlobal
          if $PokemonGlobal.respond_to?(:nuzlocke) && $PokemonGlobal.respond_to?(:nuzlocke=)
            snap[:has_nuzlocke] = true
            snap[:nuzlocke] = $PokemonGlobal.nuzlocke
            $PokemonGlobal.nuzlocke = false
          elsif $PokemonGlobal.instance_variable_defined?(:@nuzlocke)
            snap[:has_nuzlocke] = :ivar
            snap[:nuzlocke] = $PokemonGlobal.instance_variable_get(:@nuzlocke)
            $PokemonGlobal.instance_variable_set(:@nuzlocke, false)
          end
        end

        if @adapter && @adapter.respond_to?(:snapshot_adventure_state)
          begin
            snap[:adapter_snap] = @adapter.snapshot_adventure_state
          rescue Exception => e
            MultiZ.log("Sandbox adapter snapshot error: #{e.message}")
          end
        end

        snap
      end

      def restore_snapshot(snap)
        return unless snap.is_a?(Hash)

        if @adapter && @adapter.respond_to?(:restore_adventure_state) && !snap[:adapter_snap].nil?
          begin
            @adapter.restore_adventure_state(snap[:adapter_snap])
          rescue Exception => e
            MultiZ.log("Sandbox adapter restore error: #{e.message}")
          end
        end

        if snap[:has_nuzlocke] && defined?($PokemonGlobal) && $PokemonGlobal
          begin
            if snap[:has_nuzlocke] == :ivar
              $PokemonGlobal.instance_variable_set(:@nuzlocke, snap[:nuzlocke])
            else
              $PokemonGlobal.nuzlocke = snap[:nuzlocke]
            end
          rescue Exception => e
            MultiZ.log("Sandbox nuzlocke restore error: #{e.message}")
          end
        end

        if snap[:has_bag] && snap[:bag_dump]
          begin
            $PokemonBag = Marshal.load(snap[:bag_dump])
          rescue Exception => e
            MultiZ.log("Sandbox bag restore error: #{e.message}")
          end
        end

        if defined?($Trainer) && $Trainer
          if snap[:has_money]
            begin
              $Trainer.money = snap[:money]
            rescue Exception => e
              MultiZ.log("Sandbox money restore error: #{e.message}")
            end
          end

          if snap[:has_party]
            begin
              if snap[:party_dump]
                $Trainer.party = Marshal.load(snap[:party_dump])
              elsif snap[:party_fallback]
                $Trainer.party = MultiZ::Battle::Serializer.deserialize_party(snap[:party_fallback])
              end
            rescue Exception => e
              MultiZ.log("Sandbox party restore error: #{e.message}")
            end
          end
        end
      end
    end
  end
end

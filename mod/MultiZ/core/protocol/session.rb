#===============================================================================
# MultiZ/core/protocol/session.rb
# Host/Guest session state machine: handshake, version/fingerprint validation,
# rules negotiation, team sync, in-battle command/switch/checksum exchange,
# forfeit, and rematch.
#===============================================================================

module MultiZ
  module Protocol
    class Session
      attr_reader :role, :transport, :peer_info, :rules, :warnings
      attr_accessor :local_game_id, :local_game_name, :local_fingerprint, :local_trainer_name

      def initialize(role, transport, local_meta = {})
        @role = role # :host or :guest
        @transport = transport
        @local_game_id      = local_meta[:game_id] || "essentials_v16"
        @local_game_name    = local_meta[:game_name] || "Pokemon Essentials"
        @local_fingerprint  = local_meta[:fingerprint] || "00000000"
        @local_trainer_name = local_meta[:trainer_name] || "Player"
        @peer_info = nil
        @warnings = []
        @rules = nil
        @handshake_done = false
        @handshake_error = nil
        @pending_by_type = {}
      end

      def host?
        @role == :host
      end

      def guest?
        @role == :guest
      end

      def connected?
        @transport && @transport.connected?
      end

      def disconnect_reason
        @transport ? @transport.disconnect_reason : "Disconnected"
      end

      def handshake_done?
        @handshake_done
      end

      def handshake_error
        @handshake_error
      end

      def peer_name
        (@peer_info && @peer_info["trainer_name"]) || "Rival"
      end

      def start_handshake
        @transport.send_message(Msg::HELLO, {
          "protocol_version" => MultiZ::Version::PROTOCOL_VERSION,
          "mod_version"      => MultiZ::Version::MOD_VERSION,
          "game_id"          => @local_game_id,
          "game_name"        => @local_game_name,
          "fingerprint"      => @local_fingerprint,
          "trainer_name"     => @local_trainer_name
        })
      end

      def send_msg(type, data = {})
        @transport.send_message(type, data)
      end

      # Poll transport and dispatch incoming messages into typed queues.
      def poll
        return false unless @transport.poll
        while (msg = @transport.pop_message)
          type = msg["type"]
          data = msg["data"]
          if !@handshake_done && type == Msg::HELLO
            handle_peer_hello(data)
          else
            @pending_by_type[type] ||= []
            @pending_by_type[type] << data
          end
        end
        true
      end

      def pop(type)
        q = @pending_by_type[type]
        return nil unless q && !q.empty?
        q.shift
      end

      def peek(type)
        q = @pending_by_type[type]
        return nil unless q && !q.empty?
        q[0]
      end

      def clear_battle_queues!
        [
          Msg::TURN_CMD, Msg::SWITCH_CMD, Msg::CHECKSUM,
          Msg::FORFEIT, Msg::BATTLE_START, Msg::PARTY_OFFER,
          Msg::TEAM_SELECTED
        ].each { |t| @pending_by_type.delete(t) }
      end

      def close(send_bye = true)
        @transport.close(send_bye) if @transport
      end

      private

      def handle_peer_hello(data)
        @peer_info = data
        peer_proto = data["protocol_version"].to_i
        if peer_proto != MultiZ::Version::PROTOCOL_VERSION
          @handshake_error = MultiZ::I18n.t(
            :protocol_mismatch,
            MultiZ::Version::PROTOCOL_VERSION,
            peer_proto
          )
          @handshake_done = true
          return
        end

        @warnings = []
        peer_game = data["game_id"].to_s
        peer_fp   = data["fingerprint"].to_s
        if peer_game != @local_game_id || peer_fp != @local_fingerprint
          @warnings << {
            "type"             => "game_mismatch",
            "local_game_name"  => @local_game_name,
            "peer_game_name"   => data["game_name"].to_s,
            "local_fp"         => @local_fingerprint,
            "peer_fp"          => peer_fp
          }
        end
        @handshake_done = true
      end
    end
  end
end

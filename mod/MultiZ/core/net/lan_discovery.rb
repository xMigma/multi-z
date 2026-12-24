#===============================================================================
# MultiZ/core/net/lan_discovery.rb
# Zero-config UDP Broadcast LAN discovery for Multi-Z PvP rooms.
# Host broadcasts a tiny JSON beacon every 1s; Guest scans non-blockingly and
# gets the Host's exact reachable LAN IPv4 directly from recvfrom().
# 100% compatible with Ruby 1.8.7 and Ruby 3.x.
#===============================================================================

module MultiZ
  module Net
    module LanDiscovery
      DISCOVERY_PORT  = 18766
      MAGIC           = "MULTIZ_LAN_V1"
      BEACON_INTERVAL = 1.0
      ROOM_TTL        = 4.5
    end

    # Broadcasts Host room availability on the local network (and 127.0.0.1 for
    # convenient 2-window testing on the same PC).
    class LanAdvertiser
      def initialize(meta = {})
        @tcp_port  = (meta[:tcp_port] || MultiZ::Version::DEFAULT_PORT).to_i
        @disc_port = (meta[:discovery_port] || LanDiscovery::DISCOVERY_PORT).to_i
        @trainer   = (meta[:trainer_name] || "Host").to_s
        @game_id   = (meta[:game_id] || "essentials_v16").to_s
        @game_name = (meta[:game_name] || "Pokemon Essentials").to_s
        @room_id   = sprintf("%08x", ((Time.now.to_f * 1000000).to_i ^ (object_id * 2654435761)) & 0xFFFFFFFF)
        @last_sent = 0.0
        @socket    = nil
        @payload   = MultiZ::JSON.dump({
          "magic"    => LanDiscovery::MAGIC,
          "room_id"  => @room_id,
          "protocol" => MultiZ::Version::PROTOCOL_VERSION,
          "trainer"  => @trainer,
          "game_id"  => @game_id,
          "game"     => @game_name,
          "port"     => @tcp_port
        })
        begin
          @socket = MultiZ::Net::UDPSocket.open_broadcast_sender
        rescue Exception => e
          MultiZ.log("LanAdvertiser init failed (non-fatal): #{e.message}")
          @socket = nil
        end
      end

      def active?
        !@socket.nil? && !@socket.closed?
      end

      def tick(force = false)
        return unless active?
        now = MultiZ.now
        return if !force && (now - @last_sent) < LanDiscovery::BEACON_INTERVAL
        @last_sent = now
        @socket.send_to(@payload, "255.255.255.255", @disc_port)
        # Also send to loopback so 2 local instances on the same PC discover each other
        @socket.send_to(@payload, "127.0.0.1", @disc_port)
      end

      def close
        return unless @socket
        @socket.close
        @socket = nil
      end
    end

    # Listens non-blockingly for LAN room beacons and keeps a fresh list of rooms.
    class LanScanner
      attr_reader :error

      def initialize(discovery_port = LanDiscovery::DISCOVERY_PORT, ttl = LanDiscovery::ROOM_TTL)
        @disc_port = discovery_port.to_i
        @ttl       = ttl.to_f
        @rooms     = {}
        @socket    = nil
        @error     = nil
        begin
          @socket = MultiZ::Net::UDPSocket.open_broadcast_listener(@disc_port)
        rescue Exception => e
          @error = e.message
          MultiZ.log("LanScanner bind failed on UDP #{@disc_port} (non-fatal): #{e.message}")
          @socket = nil
        end
      end

      def active?
        !@socket.nil? && !@socket.closed?
      end

      # Call once per frame. Returns true if the discovered room list changed.
      def poll
        changed = false
        now = MultiZ.now

        if active?
          16.times do
            res = @socket.recvfrom_nonblock(2048)
            break if res.nil? || res == :would_block
            raw_data, sender_ip, _sender_port = res
            next unless raw_data && sender_ip && sender_ip != ""

            msg = nil
            begin
              msg = MultiZ::JSON.parse(raw_data)
            rescue Exception
              next
            end
            next unless msg.is_a?(Hash) && msg["magic"] == LanDiscovery::MAGIC

            tcp_port = msg["port"].to_i
            next if tcp_port < 1 || tcp_port > 65535

            rid = msg["room_id"].to_s
            key = (rid != "") ? rid : "#{sender_ip}:#{tcp_port}"
            prev = @rooms[key]

            # Prefer real LAN IP over 127.0.0.1 when the same room arrives via both
            chosen_ip = sender_ip
            if prev && sender_ip == "127.0.0.1" && prev[:ip] != "127.0.0.1"
              chosen_ip = prev[:ip]
            end

            entry = {
              :ip        => chosen_ip,
              :port      => tcp_port,
              :trainer   => (msg["trainer"] || "Host").to_s,
              :game_id   => (msg["game_id"] || "").to_s,
              :game_name => (msg["game"] || "Pokemon Essentials").to_s,
              :protocol  => msg["protocol"].to_i,
              :last_seen => now
            }
            if prev.nil? || prev[:ip] != entry[:ip] || prev[:trainer] != entry[:trainer] || prev[:game_name] != entry[:game_name]
              changed = true
            end
            @rooms[key] = entry
          end
        end

        # Prune expired rooms
        expired = []
        @rooms.each do |k, r|
          expired << k if (now - r[:last_seen]) > @ttl
        end
        unless expired.empty?
          expired.each { |k| @rooms.delete(k) }
          changed = true
        end

        changed
      end

      def rooms
        list = @rooms.values
        # Prefer non-loopback LAN entries first if duplicate, otherwise stable sort by ip:port
        list.sort do |a, b|
          cmp = a[:trainer].downcase <=> b[:trainer].downcase
          cmp == 0 ? ("#{a[:ip]}:#{a[:port]}" <=> "#{b[:ip]}:#{b[:port]}") : cmp
        end
      end

      def close
        return unless @socket
        @socket.close
        @socket = nil
      end
    end
  end
end

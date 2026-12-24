#===============================================================================
# MultiZ/core/net/transport.rb
# Non-blocking length-prefixed JSON frame transport with heartbeat & timeouts.
# Wire format: [4-byte big-endian uint32 payload length][UTF-8 JSON payload]
#===============================================================================

module MultiZ
  module Net
    class Transport
      MAX_FRAME_SIZE     = 2 * 1024 * 1024 # 2 MB safety cap
      HEARTBEAT_INTERVAL = 3.0
      DEFAULT_TIMEOUT    = 30.0

      attr_reader :disconnect_reason

      def initialize(socket, timeout = DEFAULT_TIMEOUT)
        @socket = socket
        @timeout = timeout
        @read_buf = MultiZ.binary_string("")
        @write_buf = MultiZ.binary_string("")
        @inbox = []
        @closed = false
        @disconnect_reason = nil
        now = MultiZ.now
        @last_recv_at = now
        @last_ping_at = now
      end

      def peer_ip
        @socket ? @socket.peer_ip : nil
      end

      def connected?
        !@closed && @socket && @socket.connected?
      end

      def send_message(type, payload = {})
        return false unless connected?
        envelope = {
          "type" => type.to_s,
          "data" => payload || {}
        }
        body = MultiZ.binary_string(MultiZ::JSON.dump(envelope))
        len = MultiZ.bytesize(body)
        if len > MAX_FRAME_SIZE
          raise NetworkError.new("Outgoing frame too large (#{len} bytes)")
        end
        header = [len].pack("N")
        @write_buf << header
        @write_buf << body
        flush_writes
        true
      end

      def pop_message
        @inbox.shift
      end

      def has_messages?
        !@inbox.empty?
      end

      # Call once per frame inside Graphics.update loops.
      # Returns true while healthy, false if disconnected.
      def poll
        return false if @closed
        unless @socket && @socket.connected?
          mark_disconnected("Socket closed")
          return false
        end

        flush_writes
        return false if @closed

        read_available
        return false if @closed

        now = MultiZ.now
        if (now - @last_recv_at) > @timeout
          mark_disconnected("Connection timed out (#{@timeout.to_i}s)")
          return false
        end

        if (now - @last_ping_at) >= HEARTBEAT_INTERVAL
          @last_ping_at = now
          send_message("PING", { "t" => now })
        end

        true
      end

      def close(send_bye = false)
        return if @closed
        if send_bye && @socket && @socket.connected?
          begin
            send_message("BYE", {})
            flush_writes
          rescue Exception
          end
        end
        @closed = true
        @socket.close if @socket
      end

      private

      def mark_disconnected(reason)
        @disconnect_reason ||= reason
        @closed = true
        @socket.close if @socket
      end

      def flush_writes
        while MultiZ.bytesize(@write_buf) > 0
          begin
            written = @socket.send_nonblock(@write_buf)
          rescue NetworkError => e
            mark_disconnected(e.message)
            return
          end
          break if written == :would_block
          if written <= 0
            break
          elsif written >= MultiZ.bytesize(@write_buf)
            @write_buf = MultiZ.binary_string("")
          else
            @write_buf = MultiZ.byteslice(@write_buf, written, MultiZ.bytesize(@write_buf) - written)
          end
        end
      end

      def read_available
        8.times do
          begin
            chunk = @socket.recv_nonblock(16384)
          rescue NetworkError => e
            mark_disconnected(e.message)
            return
          end
          break if chunk == :would_block
          if chunk.nil?
            mark_disconnected("Peer closed connection")
            return
          end
          @last_recv_at = MultiZ.now
          @read_buf << chunk
          decode_frames
          break if @closed
        end
      end

      def decode_frames
        loop do
          buf_len = MultiZ.bytesize(@read_buf)
          break if buf_len < 4
          frame_len = MultiZ.byteslice(@read_buf, 0, 4).unpack("N")[0]
          if frame_len > MAX_FRAME_SIZE
            mark_disconnected("Invalid frame length: #{frame_len}")
            return
          end
          break if buf_len < (4 + frame_len)

          raw = MultiZ.byteslice(@read_buf, 4, frame_len)
          rem = buf_len - (4 + frame_len)
          @read_buf = rem > 0 ? MultiZ.byteslice(@read_buf, 4 + frame_len, rem) : MultiZ.binary_string("")

          begin
            msg = MultiZ::JSON.parse(raw)
          rescue Exception => e
            mark_disconnected("Malformed JSON frame: #{e.message}")
            return
          end

          next unless msg.is_a?(Hash) && msg["type"]
          type = msg["type"].to_s
          data = msg["data"].is_a?(Hash) ? msg["data"] : {}

          case type
          when "PING"
            send_message("PONG", { "t" => data["t"] })
          when "PONG"
            # Heartbeat acknowledged; @last_recv_at already refreshed
          when "BYE"
            mark_disconnected("Peer disconnected cleanly")
            return
          else
            @inbox << { "type" => type, "data" => data }
          end
        end
      end
    end

    #---------------------------------------------------------------------------
    # Global Graphics.update Heartbeat Pump
    # Keeps TCP heartbeats alive even while the player is inside RGSS sub-scenes
    # that do not call PokeBattle_Scene#pbGraphicsUpdate (e.g. Party switch,
    # Bag screen, pbFadeOutIn transitions, battle animations, dialogs).
    #---------------------------------------------------------------------------
    module HeartbeatPump
      POLL_INTERVAL = 0.10
      @active_session = nil
      @last_poll_at   = 0.0
      @hooked         = false
      @polling        = false

      def self.attach(session)
        @active_session = session
        @last_poll_at   = MultiZ.now
        install_graphics_hook!
      end

      def self.detach(session = nil)
        if session.nil? || @active_session == session
          @active_session = nil
        end
      end

      def self.tick
        return if @polling || @active_session.nil?
        now = MultiZ.now
        return if (now - @last_poll_at) < POLL_INTERVAL
        @last_poll_at = now
        @polling = true
        begin
          @active_session.poll if @active_session && @active_session.connected?
        rescue Exception
          # Never crash Graphics.update
        ensure
          @polling = false
        end
      end

      def self.install_graphics_hook!
        return if @hooked || !defined?(Graphics)
        @hooked = true
        Graphics.instance_eval do
          unless respond_to?(:multiz_hb_orig_update)
            class << self
              alias multiz_hb_orig_update update
              def update(*args)
                multiz_hb_orig_update(*args)
                MultiZ::Net::HeartbeatPump.tick
              end
            end
          end
        end
      rescue Exception
        # Ignore if Graphics cannot be hooked in headless environment
      end
    end
  end
end

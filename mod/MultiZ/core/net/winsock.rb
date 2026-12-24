#===============================================================================
# MultiZ/core/net/winsock.rb
# Cross-runtime non-blocking TCP Server & Client sockets.
# - On Windows / Wine (mkxp-z Ruby 1.8.7): uses Winsock2 (ws2_32.dll) via Win32API.
# - On Ruby with stdlib 'socket' (unit tests / modern mkxp-z): uses native Socket.
#===============================================================================

module MultiZ
  module Net
    class NetworkError < StandardError; end

    # Choose backend: prefer Winsock via Win32API when native Socket isn't loaded.
    def self.use_winsock?
      return @use_winsock unless @use_winsock.nil?
      if defined?(::Win32API) && !(begin; require 'socket'; true; rescue Exception; false; end)
        @use_winsock = true
      else
        @use_winsock = false
      end
    end

    def self.force_winsock!(flag)
      @use_winsock = flag
    end

    #---------------------------------------------------------------------------
    # Low-level Winsock2 wrapper (ws2_32.dll)
    #---------------------------------------------------------------------------
    module Winsock2
      DLL = "ws2_32"

      AF_INET       = 2
      SOCK_STREAM   = 1
      SOCK_DGRAM    = 2
      IPPROTO_TCP   = 6
      IPPROTO_UDP   = 17
      SOL_SOCKET    = 0xFFFF
      SO_REUSEADDR  = 0x0004
      SO_BROADCAST  = 0x0020
      SO_ERROR      = 0x1007
      TCP_NODELAY   = 0x0001
      FIONBIO       = 0x8004667E

      WSAEWOULDBLOCK = 10035
      WSAEINPROGRESS = 10036
      WSAEALREADY    = 10037
      WSAEISCONN     = 10056
      WSAECONNRESET  = 10054

      @initialized = false

      def self.init!
        return if @initialized
        wsa_data = "\0" * 408
        res = fn("WSAStartup", "lp", "i").call(0x0202, wsa_data)
        raise NetworkError.new("WSAStartup failed with code #{res}") if res != 0
        @initialized = true
      end

      def self.fn(name, args, ret)
        @fns ||= {}
        key = "#{name}_#{args}_#{ret}"
        @fns[key] ||= Win32API.new(DLL, name, args, ret)
      end

      def self.err?(val)
        val.nil? || val < 0 || val == 0xFFFFFFFF
      end

      def self.last_error
        fn("WSAGetLastError", "", "i").call
      end

      def self.socket(domain, type, proto)
        init!
        fn("socket", "lll", "i").call(domain, type, proto)
      end

      def self.closesocket(fd)
        fn("closesocket", "l", "i").call(fd)
      end

      def self.setsockopt(fd, level, optname, optval_str)
        fn("setsockopt", "lllpl", "i").call(fd, level, optname, optval_str, MultiZ.bytesize(optval_str))
      end

      def self.getsockopt_int(fd, level, optname)
        buf = [0].pack("i")
        len = [4].pack("i")
        res = fn("getsockopt", "lllpp", "i").call(fd, level, optname, buf, len)
        return nil if err?(res)
        buf.unpack("i")[0]
      end

      def self.set_nonblocking(fd, enabled = true)
        arg = [enabled ? 1 : 0].pack("L")
        fn("ioctlsocket", "llp", "i").call(fd, FIONBIO, arg)
      end

      def self.bind(fd, sockaddr)
        fn("bind", "lpl", "i").call(fd, sockaddr, MultiZ.bytesize(sockaddr))
      end

      def self.listen(fd, backlog)
        fn("listen", "ll", "i").call(fd, backlog)
      end

      def self.accept(fd)
        peer_buf = "\0" * 16
        peer_len = [16].pack("i")
        client_fd = fn("accept", "lpp", "i").call(fd, peer_buf, peer_len)
        return [client_fd, nil] if err?(client_fd)
        ip = peer_buf[4, 4].unpack("C4").join(".")
        [client_fd, ip]
      end

      def self.connect(fd, sockaddr)
        fn("connect", "lpl", "i").call(fd, sockaddr, MultiZ.bytesize(sockaddr))
      end

      def self.send(fd, data)
        fn("send", "lpll", "i").call(fd, data, MultiZ.bytesize(data), 0)
      end

      def self.recv(fd, max_bytes)
        buf = "\0" * max_bytes
        n = fn("recv", "lpll", "i").call(fd, buf, max_bytes, 0)
        [n, buf]
      end

      def self.sendto(fd, data, sockaddr)
        fn("sendto", "lpllpl", "i").call(
          fd, data, MultiZ.bytesize(data), 0, sockaddr, MultiZ.bytesize(sockaddr)
        )
      end

      def self.recvfrom(fd, max_bytes)
        buf = "\0" * max_bytes
        from_buf = "\0" * 16
        from_len = [16].pack("i")
        n = fn("recvfrom", "lpllpp", "i").call(fd, buf, max_bytes, 0, from_buf, from_len)
        return [n, nil, nil, nil] if err?(n)
        port = from_buf[2, 2].unpack("n")[0]
        ip   = from_buf[4, 4].unpack("C4").join(".")
        [n, buf, ip, port]
      end

      # Winsock fd_set: { u_int fd_count; SOCKET fd_array[64]; }
      def self.fd_set(fd)
        [1, fd].pack("LL")
      end

      def self.select_status(fd)
        # Returns [readable, writable, errored]
        rfds = fd_set(fd)
        wfds = fd_set(fd)
        efds = fd_set(fd)
        tv   = [0, 0].pack("ll")
        res = fn("select", "lpppp", "i").call(0, rfds, wfds, efds, tv)
        return [false, false, false] if err?(res) || res == 0
        [
          rfds.unpack("L")[0] > 0,
          wfds.unpack("L")[0] > 0,
          efds.unpack("L")[0] > 0
        ]
      end

      def self.resolve_ipv4(host)
        init!
        h = host.to_s.strip
        return [0, 0, 0, 0] if h == "" || h == "0.0.0.0"
        return [127, 0, 0, 1] if h.downcase == "localhost"
        if h =~ /\A(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\z/
          octets = [$1.to_i, $2.to_i, $3.to_i, $4.to_i]
          raise NetworkError.new("Invalid IPv4 address: #{h}") if octets.any? { |o| o < 0 || o > 255 }
          return octets
        end
        # DNS lookup via gethostbyname + RtlMoveMemory (32-bit struct hostent)
        ptr = fn("gethostbyname", "p", "L").call(h)
        raise NetworkError.new("Could not resolve host: #{h}") if ptr == 0
        rtl = (@rtl ||= Win32API.new("kernel32", "RtlMoveMemory", "pLl", ""))
        hostent = "\0" * 16
        rtl.call(hostent, ptr, 16)
        # struct hostent (x86): h_name(4), h_aliases(4), h_addrtype(2), h_length(2), h_addr_list(4)
        addr_list_ptr = hostent[12, 4].unpack("L")[0]
        raise NetworkError.new("No address list for host: #{h}") if addr_list_ptr == 0
        first_addr_ptr_buf = "\0" * 4
        rtl.call(first_addr_ptr_buf, addr_list_ptr, 4)
        first_addr_ptr = first_addr_ptr_buf.unpack("L")[0]
        raise NetworkError.new("No IPv4 address for host: #{h}") if first_addr_ptr == 0
        ip_buf = "\0" * 4
        rtl.call(ip_buf, first_addr_ptr, 4)
        ip_buf.unpack("C4")
      end

      def self.describe_error(code)
        es = (defined?(MultiZ::I18n) && MultiZ::I18n.lang == :es)
        case code.to_i
        when 10061
          es ? "Conexión rechazada (10061): no hay sala abierta en esa IP/puerto" : "Connection refused (10061): no Host listening at that IP/port"
        when 10060
          es ? "Tiempo agotado (10060): revisa IP, VPN o firewall" : "Connection timed out (10060): check IP, VPN, or firewall"
        when 10065, 10051
          es ? "Host o red inaccesible (#{code}): comprueba la IP/VPN" : "Host or network unreachable (#{code}): check IP/VPN"
        when 10048
          es ? "Puerto en uso (10048): prueba otro puerto" : "Port already in use (10048): try another port"
        else
          es ? "Error de red (#{code})" : "Network error (#{code})"
        end
      end

      def self.pack_sockaddr_in(host, port)
        octets = resolve_ipv4(host)
        [AF_INET, port.to_i, octets[0], octets[1], octets[2], octets[3], 0, 0].pack("SnC4LL")
      end
    end

    #---------------------------------------------------------------------------
    # Unified Non-Blocking TCP Client Socket
    #---------------------------------------------------------------------------
    class TCPClientSocket
      attr_reader :peer_ip

      def self.connect_nonblock(host, port)
        if MultiZ::Net.use_winsock?
          fd = Winsock2.socket(Winsock2::AF_INET, Winsock2::SOCK_STREAM, Winsock2::IPPROTO_TCP)
          raise NetworkError.new("socket() failed: #{Winsock2.last_error}") if Winsock2.err?(fd)
          Winsock2.set_nonblocking(fd, true)
          Winsock2.setsockopt(fd, Winsock2::IPPROTO_TCP, Winsock2::TCP_NODELAY, [1].pack("L"))
          sockaddr = Winsock2.pack_sockaddr_in(host, port)
          res = Winsock2.connect(fd, sockaddr)
          connected = false
          if !Winsock2.err?(res)
            connected = true
          else
            err = Winsock2.last_error
            unless err == Winsock2::WSAEWOULDBLOCK || err == Winsock2::WSAEINPROGRESS || err == Winsock2::WSAEALREADY
              Winsock2.closesocket(fd)
              raise NetworkError.new("connect() failed with Winsock error #{err}")
            end
          end
          new(:winsock, fd, host.to_s, connected)
        else
          require 'socket'
          sock = ::Socket.new(::Socket::AF_INET, ::Socket::SOCK_STREAM, 0)
          sock.setsockopt(::Socket::IPPROTO_TCP, ::Socket::TCP_NODELAY, 1)
          sockaddr = ::Socket.sockaddr_in(port.to_i, host.to_s)
          connected = false
          begin
            sock.connect_nonblock(sockaddr)
            connected = true
          rescue Errno::EINPROGRESS, Errno::EALREADY, Errno::EWOULDBLOCK
            connected = false
          rescue Exception => e
            sock.close rescue nil
            raise NetworkError.new("connect() failed: #{e.message}")
          end
          new(:native, sock, host.to_s, connected)
        end
      end

      def self.from_accepted(backend, handle, peer_ip)
        new(backend, handle, peer_ip, true)
      end

      def initialize(backend, handle, peer_ip, connected)
        @backend = backend
        @handle = handle
        @peer_ip = peer_ip
        @connected = connected
        @closed = false
      end

      def closed?
        @closed
      end

      def connected?
        @connected && !@closed
      end

      # Poll non-blocking connect progress.
      # Returns :connected, :connecting, or raises NetworkError on failure.
      def check_connected
        return :closed if @closed
        return :connected if @connected
        if @backend == :winsock
          _r, writable, errored = Winsock2.select_status(@handle)
          if errored
            err = Winsock2.getsockopt_int(@handle, Winsock2::SOL_SOCKET, Winsock2::SO_ERROR) || Winsock2.last_error
            close
            raise NetworkError.new(Winsock2.describe_error(err))
          end
          if writable
            err = Winsock2.getsockopt_int(@handle, Winsock2::SOL_SOCKET, Winsock2::SO_ERROR)
            if err && err != 0
              close
              raise NetworkError.new(Winsock2.describe_error(err))
            end
            @connected = true
            return :connected
          end
          :connecting
        else
          _r, w, e = IO.select(nil, [@handle], [@handle], 0)
          if (w && !w.empty?) || (e && !e.empty?)
            so_err = @handle.getsockopt(::Socket::SOL_SOCKET, ::Socket::SO_ERROR).int
            if so_err != 0
              close
              raise NetworkError.new("Connection failed (errno #{so_err})")
            end
            @connected = true
            return :connected
          end
          :connecting
        end
      end

      # Returns bytes sent (Integer), :would_block, or raises NetworkError.
      def send_nonblock(data)
        raise NetworkError.new("Socket closed") if @closed
        return 0 if MultiZ.bytesize(data) == 0
        if @backend == :winsock
          n = Winsock2.send(@handle, data)
          if Winsock2.err?(n)
            err = Winsock2.last_error
            return :would_block if err == Winsock2::WSAEWOULDBLOCK
            close
            raise NetworkError.new("send() failed (error #{err})")
          end
          n
        else
          begin
            @handle.write_nonblock(data)
          rescue Errno::EAGAIN, Errno::EWOULDBLOCK
            :would_block
          rescue Exception => e
            close
            raise NetworkError.new("send() failed: #{e.message}")
          end
        end
      end

      # Returns binary String, :would_block, or nil on clean EOF.
      def recv_nonblock(max_bytes = 16384)
        return nil if @closed
        if @backend == :winsock
          n, buf = Winsock2.recv(@handle, max_bytes)
          if n == 0
            close
            return nil
          elsif Winsock2.err?(n)
            err = Winsock2.last_error
            return :would_block if err == Winsock2::WSAEWOULDBLOCK
            close
            raise NetworkError.new("recv() failed (error #{err})")
          end
          MultiZ.binary_string(MultiZ.byteslice(buf, 0, n))
        else
          begin
            chunk = @handle.read_nonblock(max_bytes)
            MultiZ.binary_string(chunk)
          rescue Errno::EAGAIN, Errno::EWOULDBLOCK
            :would_block
          rescue EOFError
            close
            nil
          rescue Exception => e
            close
            raise NetworkError.new("recv() failed: #{e.message}")
          end
        end
      end

      def close
        return if @closed
        @closed = true
        @connected = false
        begin
          if @backend == :winsock
            Winsock2.closesocket(@handle)
          else
            @handle.close
          end
        rescue Exception
          # Ignore close errors
        end
      end
    end

    #---------------------------------------------------------------------------
    # Unified Non-Blocking TCP Server Socket
    #---------------------------------------------------------------------------
    class TCPServerSocket
      attr_reader :port

      def self.open(port, bind_host = "0.0.0.0")
        if MultiZ::Net.use_winsock?
          fd = Winsock2.socket(Winsock2::AF_INET, Winsock2::SOCK_STREAM, Winsock2::IPPROTO_TCP)
          raise NetworkError.new("socket() failed: #{Winsock2.last_error}") if Winsock2.err?(fd)
          Winsock2.setsockopt(fd, Winsock2::SOL_SOCKET, Winsock2::SO_REUSEADDR, [1].pack("L"))
          Winsock2.set_nonblocking(fd, true)
          sockaddr = Winsock2.pack_sockaddr_in(bind_host, port)
          if Winsock2.err?(Winsock2.bind(fd, sockaddr))
            err = Winsock2.last_error
            Winsock2.closesocket(fd)
            raise NetworkError.new("bind(#{bind_host}:#{port}) failed (error #{err})")
          end
          if Winsock2.err?(Winsock2.listen(fd, 4))
            err = Winsock2.last_error
            Winsock2.closesocket(fd)
            raise NetworkError.new("listen() failed (error #{err})")
          end
          new(:winsock, fd, port.to_i)
        else
          require 'socket'
          srv = ::TCPServer.new(bind_host, port.to_i)
          actual_port = srv.addr[1]
          new(:native, srv, actual_port)
        end
      end

      def initialize(backend, handle, port)
        @backend = backend
        @handle = handle
        @port = port
        @closed = false
      end

      def closed?
        @closed
      end

      # Returns TCPClientSocket or nil if no incoming connection yet.
      def accept_nonblock
        return nil if @closed
        if @backend == :winsock
          client_fd, peer_ip = Winsock2.accept(@handle)
          if Winsock2.err?(client_fd)
            err = Winsock2.last_error
            return nil if err == Winsock2::WSAEWOULDBLOCK
            raise NetworkError.new("accept() failed (error #{err})")
          end
          Winsock2.set_nonblocking(client_fd, true)
          Winsock2.setsockopt(client_fd, Winsock2::IPPROTO_TCP, Winsock2::TCP_NODELAY, [1].pack("L"))
          TCPClientSocket.from_accepted(:winsock, client_fd, peer_ip)
        else
          begin
            sock = @handle.accept_nonblock
            sock.setsockopt(::Socket::IPPROTO_TCP, ::Socket::TCP_NODELAY, 1)
            peer_ip = (sock.peeraddr[3] rescue "unknown")
            TCPClientSocket.from_accepted(:native, sock, peer_ip)
          rescue Errno::EAGAIN, Errno::EWOULDBLOCK
            nil
          rescue Exception => e
            raise NetworkError.new("accept() failed: #{e.message}")
          end
        end
      end

      def close
        return if @closed
        @closed = true
        begin
          if @backend == :winsock
            Winsock2.closesocket(@handle)
          else
            @handle.close
          end
        rescue Exception
        end
      end
    end

    #---------------------------------------------------------------------------
    # Unified Non-Blocking UDP Socket (for LAN auto-discovery broadcasts)
    #---------------------------------------------------------------------------
    class UDPSocket
      def self.open_broadcast_sender
        if MultiZ::Net.use_winsock?
          fd = Winsock2.socket(Winsock2::AF_INET, Winsock2::SOCK_DGRAM, Winsock2::IPPROTO_UDP)
          raise NetworkError.new("UDP socket() failed: #{Winsock2.last_error}") if Winsock2.err?(fd)
          Winsock2.setsockopt(fd, Winsock2::SOL_SOCKET, Winsock2::SO_BROADCAST, [1].pack("L"))
          Winsock2.set_nonblocking(fd, true)
          new(:winsock, fd)
        else
          require 'socket'
          sock = ::UDPSocket.new(::Socket::AF_INET)
          sock.setsockopt(::Socket::SOL_SOCKET, ::Socket::SO_BROADCAST, 1)
          new(:native, sock)
        end
      end

      def self.open_broadcast_listener(port, bind_host = "0.0.0.0")
        if MultiZ::Net.use_winsock?
          fd = Winsock2.socket(Winsock2::AF_INET, Winsock2::SOCK_DGRAM, Winsock2::IPPROTO_UDP)
          raise NetworkError.new("UDP socket() failed: #{Winsock2.last_error}") if Winsock2.err?(fd)
          Winsock2.setsockopt(fd, Winsock2::SOL_SOCKET, Winsock2::SO_REUSEADDR, [1].pack("L"))
          Winsock2.setsockopt(fd, Winsock2::SOL_SOCKET, Winsock2::SO_BROADCAST, [1].pack("L"))
          Winsock2.set_nonblocking(fd, true)
          sockaddr = Winsock2.pack_sockaddr_in(bind_host, port)
          if Winsock2.err?(Winsock2.bind(fd, sockaddr))
            err = Winsock2.last_error
            Winsock2.closesocket(fd)
            raise NetworkError.new("UDP bind(#{bind_host}:#{port}) failed: #{Winsock2.describe_error(err)}")
          end
          new(:winsock, fd)
        else
          require 'socket'
          sock = ::UDPSocket.new(::Socket::AF_INET)
          sock.setsockopt(::Socket::SOL_SOCKET, ::Socket::SO_REUSEADDR, 1)
          begin
            sock.setsockopt(::Socket::SOL_SOCKET, ::Socket::SO_BROADCAST, 1)
          rescue Exception
          end
          sock.bind(bind_host, port.to_i)
          new(:native, sock)
        end
      end

      def initialize(backend, handle)
        @backend = backend
        @handle = handle
        @closed = false
      end

      def closed?
        @closed
      end

      def send_to(data, host, port)
        return 0 if @closed
        begin
          if @backend == :winsock
            sockaddr = Winsock2.pack_sockaddr_in(host, port)
            Winsock2.sendto(@handle, data, sockaddr)
          else
            @handle.send(data, 0, host.to_s, port.to_i)
          end
        rescue Exception
          0
        end
      end

      # Returns [binary_string, sender_ip, sender_port], :would_block, or nil.
      def recvfrom_nonblock(max_bytes = 2048)
        return nil if @closed
        if @backend == :winsock
          n, buf, ip, port = Winsock2.recvfrom(@handle, max_bytes)
          if Winsock2.err?(n)
            err = Winsock2.last_error
            return :would_block if err == Winsock2::WSAEWOULDBLOCK
            return :would_block
          end
          return :would_block if n <= 0
          [MultiZ.binary_string(MultiZ.byteslice(buf, 0, n)), ip, port]
        else
          begin
            data, addr = @handle.recvfrom_nonblock(max_bytes)
            ip = addr ? addr[3].to_s : "0.0.0.0"
            port = addr ? addr[1].to_i : 0
            [MultiZ.binary_string(data), ip, port]
          rescue Errno::EAGAIN, Errno::EWOULDBLOCK
            :would_block
          rescue Exception
            :would_block
          end
        end
      end

      def close
        return if @closed
        @closed = true
        begin
          if @backend == :winsock
            Winsock2.closesocket(@handle)
          else
            @handle.close
          end
        rescue Exception
        end
      end
    end
  end
end

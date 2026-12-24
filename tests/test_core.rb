#!/usr/bin/env ruby
#===============================================================================
# tests/test_core.rb
# Standalone zero-dependency test suite for Multi-Z core modules:
#   - core/compat.rb (MultiZ helpers + MultiZ::JSON)
#   - core/version.rb (constants + compute_fingerprint)
#   - core/i18n.rb (ES/EN localization, placeholders, toggle, key parity)
#   - core/config.rb (load/save roundtrip, defaults, corrupt file fallback)
#   - core/net/winsock.rb + core/net/transport.rb (loopback TCP, framing,
#     multi-frame, large frame, partial chunked delivery, heartbeat, BYE, timeout)
#   - core/protocol/messages.rb + core/protocol/session.rb (rules normalization,
#     Host<->Guest handshake, protocol mismatch, game fingerprint mismatch)
#===============================================================================

require 'tmpdir'
require 'fileutils'

REPO_ROOT = File.expand_path("..", File.dirname(__FILE__))
MOD_ROOT  = File.join(REPO_ROOT, "mod", "MultiZ")

[
  "core/compat.rb",
  "core/version.rb",
  "core/i18n.rb",
  "core/config.rb",
  "core/net/winsock.rb",
  "core/net/lan_discovery.rb",
  "core/net/transport.rb",
  "core/protocol/messages.rb",
  "core/protocol/session.rb"
].each do |rel|
  load File.join(MOD_ROOT, rel)
end

#-------------------------------------------------------------------------------
# Minimal zero-dependency test runner
#-------------------------------------------------------------------------------
module MiniRunner
  @passed = 0
  @failed = 0

  def self.assert(cond, msg = "Assertion failed")
    raise "AssertionError: #{msg}" unless cond
  end

  def self.assert_equal(expected, actual, msg = nil)
    unless expected == actual
      detail = msg ? "#{msg}: " : ""
      raise "AssertionError: #{detail}expected #{expected.inspect}, got #{actual.inspect}"
    end
  end

  def self.assert_raises(err_class, msg = nil)
    raised = false
    begin
      yield
    rescue err_class
      raised = true
    end
    unless raised
      raise "AssertionError: #{msg || "expected #{err_class} to be raised"}"
    end
  end

  def self.test(name)
    begin
      yield
      @passed += 1
      puts "  [PASS] #{name}"
    rescue Exception => e
      @failed += 1
      puts "  [FAIL] #{name}"
      puts "         #{e.class}: #{e.message}"
      if e.backtrace
        e.backtrace[0, 4].each { |line| puts "           #{line}" }
      end
    end
  end

  def self.summary!
    puts ""
    puts "Summary: PASS=#{@passed} FAIL=#{@failed} TOTAL=#{@passed + @failed}"
    exit(@failed == 0 ? 0 : 1)
  end
end

#-------------------------------------------------------------------------------
# Helpers for loopback TCP tests
#-------------------------------------------------------------------------------
def open_loopback_pair
  server = MultiZ::Net::TCPServerSocket.open(0, "127.0.0.1")
  client = MultiZ::Net::TCPClientSocket.connect_nonblock("127.0.0.1", server.port)
  accepted = nil
  deadline = Time.now + 3.0
  while Time.now < deadline
    accepted ||= server.accept_nonblock
    status = client.check_connected
    break if accepted && status == :connected
    sleep 0.005
  end
  server.close
  raise "Loopback TCP handshake timed out" unless accepted && client.connected?
  [accepted, client]
end

def poll_until(timeout = 2.0)
  deadline = Time.now + timeout
  while Time.now < deadline
    return true if yield
    sleep 0.005
  end
  false
end

# Mock socket delivering scripted chunks to test partial/fragmented TCP reads
class ChunkedMockSocket
  attr_reader :peer_ip, :sent_bytes

  def initialize(incoming_chunks)
    @peer_ip = "127.0.0.1"
    @incoming = incoming_chunks.dup
    @sent_bytes = MultiZ.binary_string("")
    @connected = true
  end

  def connected?
    @connected
  end

  def send_nonblock(data)
    @sent_bytes << data
    MultiZ.bytesize(data)
  end

  def recv_nonblock(_max_bytes = 16384)
    return nil unless @connected
    return :would_block if @incoming.empty?
    chunk = @incoming.shift
    if chunk.nil?
      @connected = false
      return nil
    end
    MultiZ.binary_string(chunk)
  end

  def close
    @connected = false
  end
end

puts "=== Multi-Z Core Unit Tests ==="

#-------------------------------------------------------------------------------
# 1. compat.rb & MultiZ::JSON
#-------------------------------------------------------------------------------
MiniRunner.test("compat: byte helpers handle ASCII and multi-byte UTF-8") do
  s = MultiZ.utf8_string("Pokémon")
  MiniRunner.assert_equal(8, MultiZ.bytesize(s), "UTF-8 byte length of Pokémon")
  bin = MultiZ.binary_string("\x00\x01\xFF")
  MiniRunner.assert_equal(3, MultiZ.bytesize(bin))
  MiniRunner.assert_equal(MultiZ.binary_string("\x01\xFF"), MultiZ.byteslice(bin, 1, 2))
end

MiniRunner.test("JSON: roundtrip nested hashes, arrays, types, symbols, UTF-8 Spanish") do
  payload = {
    :str      => "Pokémon Z — ¡Combate rápido! ñÑáéíóúü",
    "escapes" => "quote:\" slash:\\ nl:\n cr:\r tab:\t bs:\b ff:\f ctrl:\x01",
    "ints"    => [0, 1, -42, 2147483647],
    "floats"  => [0.0, 3.14159, -0.5],
    "bools"   => [true, false, nil],
    "nested"  => { "empty_arr" => [], "empty_obj" => {}, "deep" => [{ "k" => "v" }] }
  }
  dumped = MultiZ::JSON.dump(payload)
  parsed = MultiZ::JSON.parse(dumped)

  MiniRunner.assert_equal(payload[:str], parsed["str"])
  MiniRunner.assert_equal(payload["escapes"], parsed["escapes"])
  MiniRunner.assert_equal(payload["ints"], parsed["ints"])
  MiniRunner.assert_equal(payload["floats"], parsed["floats"])
  MiniRunner.assert_equal(payload["bools"], parsed["bools"])
  MiniRunner.assert_equal(payload["nested"], parsed["nested"])
end

MiniRunner.test("JSON: scientific notation, unicode escapes, and NaN/Infinity") do
  parsed = MultiZ::JSON.parse('{"sci":1.5e2,"neg":-2.5E-1,"uni":"\\u0041\\u00e9\\u2605"}')
  MiniRunner.assert_equal(150.0, parsed["sci"])
  MiniRunner.assert_equal(-0.25, parsed["neg"])
  MiniRunner.assert_equal(MultiZ.utf8_string("Aé★"), parsed["uni"])

  nan_json = MultiZ::JSON.dump({ "a" => (0.0 / 0.0), "b" => (1.0 / 0.0) })
  MiniRunner.assert_equal({ "a" => nil, "b" => nil }, MultiZ::JSON.parse(nan_json))
end

MiniRunner.test("JSON: raises ParseError on malformed inputs") do
  [nil, "", "{", '{"a":', "{} trailing", "tru", "{a:1}", '"\\z"', '"\\u123"', "[1, 2,]"].each do |bad|
    MiniRunner.assert_raises(MultiZ::JSON::ParseError, "Expected ParseError for #{bad.inspect}") do
      MultiZ::JSON.parse(bad)
    end
  end
end

#-------------------------------------------------------------------------------
# 2. version.rb
#-------------------------------------------------------------------------------
MiniRunner.test("Version: constants and compute_fingerprint determinism + change detection") do
  MiniRunner.assert(MultiZ::Version::MOD_VERSION.is_a?(String) && !MultiZ::Version::MOD_VERSION.empty?)
  MiniRunner.assert(MultiZ::Version::PROTOCOL_VERSION.is_a?(Integer) && MultiZ::Version::PROTOCOL_VERSION >= 1)
  MiniRunner.assert(MultiZ::Version::DEFAULT_PORT >= 1024 && MultiZ::Version::DEFAULT_PORT <= 65535)

  Dir.mktmpdir do |dir|
    empty_fp = MultiZ::Version.compute_fingerprint(dir)
    MiniRunner.assert(empty_fp =~ /\A[0-9a-f]{8}\z/, "Empty dir fingerprint must be 8 hex chars")

    data_dir = File.join(dir, "Data")
    FileUtils.mkdir_p(data_dir)
    scripts_path = File.join(data_dir, "Scripts.rxdata")
    moves_path   = File.join(data_dir, "moves.dat")

    # Write > 64 KB to exercise head + mid + tail hashing
    File.open(scripts_path, "wb") { |f| f.write(("A" * 20000) + ("B" * 25000) + ("C" * 20000)) }
    File.open(moves_path, "wb")   { |f| f.write("moves-v1") }

    fp1 = MultiZ::Version.compute_fingerprint(dir)
    fp2 = MultiZ::Version.compute_fingerprint(dir)
    MiniRunner.assert_equal(fp1, fp2, "Fingerprint must be deterministic")
    MiniRunner.assert(fp1 != empty_fp, "Fingerprint must reflect game files")

    # Mutate middle chunk of Scripts.rxdata
    File.open(scripts_path, "wb") { |f| f.write(("A" * 20000) + ("X" * 25000) + ("C" * 20000)) }
    fp3 = MultiZ::Version.compute_fingerprint(dir)
    MiniRunner.assert(fp3 != fp1, "Fingerprint must change when middle of file changes")

    # Mutate small data file
    File.open(moves_path, "wb") { |f| f.write("moves-v2") }
    fp4 = MultiZ::Version.compute_fingerprint(dir)
    MiniRunner.assert(fp4 != fp3, "Fingerprint must change when moves.dat changes")
  end
end

#-------------------------------------------------------------------------------
# 3. i18n.rb
#-------------------------------------------------------------------------------
MiniRunner.test("I18n: ES/EN translation, placeholders, toggle, fallback, and key parity") do
  MultiZ::I18n.lang = :es
  MiniRunner.assert_equal(:es, MultiZ::I18n.lang)
  MiniRunner.assert(MultiZ::I18n.t(:cmd_host).include?("Host"))
  MiniRunner.assert_equal("Modo PvP Online (Multi-Z v0.1.0)", MultiZ::I18n.t(:title_main, "0.1.0"))

  MultiZ::I18n.toggle_lang!
  MiniRunner.assert_equal(:en, MultiZ::I18n.lang)
  MiniRunner.assert_equal("Host Room", MultiZ::I18n.t(:cmd_host))
  MiniRunner.assert(MultiZ::I18n.t(:game_mismatch_warn, "GameA", "GameB", "1111", "2222").include?("GameA vs GameB"))

  MultiZ::I18n.lang = "invalid_code"
  MiniRunner.assert_equal(:es, MultiZ::I18n.lang)
  MiniRunner.assert_equal("nonexistent_key", MultiZ::I18n.t(:nonexistent_key))

  es_keys = MultiZ::I18n::STRINGS[:es].keys.map { |k| k.to_s }.sort
  en_keys = MultiZ::I18n::STRINGS[:en].keys.map { |k| k.to_s }.sort
  MiniRunner.assert_equal(es_keys, en_keys, "ES and EN tables must have identical keys")
end

#-------------------------------------------------------------------------------
# 4. config.rb
#-------------------------------------------------------------------------------
MiniRunner.test("Config: defaults, save/load roundtrip, and corrupt file recovery") do
  orig_root = MultiZ.instance_variable_get(:@root_dir)
  Dir.mktmpdir do |dir|
    begin
      MultiZ.instance_variable_set(:@root_dir, dir)
      cfg = MultiZ::Config.load
      MiniRunner.assert_equal("127.0.0.1", cfg.last_ip)
      MiniRunner.assert_equal(MultiZ::Version::DEFAULT_PORT, cfg.last_port)
      MiniRunner.assert_equal("es", cfg.language)
      MiniRunner.assert_equal("singles", cfg.default_rules["format"])

      cfg.last_ip = "100.64.1.25"
      cfg.last_port = 19999
      cfg.language = "en"
      cfg.default_rules["format"] = "doubles"
      cfg.default_rules["level_mode"] = "flat50"
      cfg.default_rules["adapter_options"] = { "inverse" => true, "no_crits" => true }
      cfg.save

      MiniRunner.assert(File.file?(File.join(dir, "config.json")), "config.json must be written")

      MultiZ::I18n.lang = :es
      reloaded = MultiZ::Config.load
      MiniRunner.assert_equal("100.64.1.25", reloaded.last_ip)
      MiniRunner.assert_equal(19999, reloaded.last_port)
      MiniRunner.assert_equal("en", reloaded.language)
      MiniRunner.assert_equal(:en, MultiZ::I18n.lang, "Config.load should sync I18n.lang")
      MiniRunner.assert_equal("doubles", reloaded.default_rules["format"])
      MiniRunner.assert_equal("flat50", reloaded.default_rules["level_mode"])
      MiniRunner.assert_equal(true, reloaded.default_rules["adapter_options"]["inverse"])

      # Corrupt JSON recovery
      File.open(File.join(dir, "config.json"), "wb") { |f| f.write("{broken json") }
      recovered = MultiZ::Config.load
      MiniRunner.assert_equal("127.0.0.1", recovered.last_ip)
    ensure
      MultiZ.instance_variable_set(:@root_dir, orig_root)
      MultiZ::I18n.lang = :es
    end
  end
end

#-------------------------------------------------------------------------------
# 5. winsock.rb + transport.rb
#-------------------------------------------------------------------------------
MiniRunner.test("Transport: loopback TCP multiple frames, UTF-8, and large (~128KB) frame") do
  srv_sock, cli_sock = open_loopback_pair
  begin
    t_srv = MultiZ::Net::Transport.new(srv_sock, 5.0)
    t_cli = MultiZ::Net::Transport.new(cli_sock, 5.0)

    # Burst of 5 small messages
    5.times do |i|
      MiniRunner.assert(t_cli.send_message("MSG", { "seq" => i, "txt" => "Pokémon ##{i}" }))
    end

    # Large payload (~128 KB, well over 16 KB recv buffer)
    big_blob = "Z" * (128 * 1024)
    MiniRunner.assert(t_cli.send_message("BIG", { "blob" => big_blob }))

    received = []
    ok = poll_until(3.0) do
      t_cli.poll
      t_srv.poll
      while (m = t_srv.pop_message)
        received << m
      end
      received.length >= 6
    end

    MiniRunner.assert(ok, "Server transport did not receive all 6 messages (got #{received.length})")
    5.times do |i|
      MiniRunner.assert_equal("MSG", received[i]["type"])
      MiniRunner.assert_equal(i, received[i]["data"]["seq"])
      MiniRunner.assert_equal("Pokémon ##{i}", received[i]["data"]["txt"])
    end
    MiniRunner.assert_equal("BIG", received[5]["type"])
    MiniRunner.assert_equal(big_blob, received[5]["data"]["blob"])
  ensure
    srv_sock.close
    cli_sock.close
  end
end

MiniRunner.test("Transport: partial/chunked frame delivery & PING/PONG transparency") do
  frame1_body = MultiZ.binary_string(MultiZ::JSON.dump({ "type" => "PING", "data" => { "t" => 123 } }))
  frame2_body = MultiZ.binary_string(MultiZ::JSON.dump({ "type" => "TEST", "data" => { "ok" => true, "name" => "Ash" } }))
  stream = [MultiZ.bytesize(frame1_body)].pack("N") + frame1_body +
           [MultiZ.bytesize(frame2_body)].pack("N") + frame2_body

  # Split stream into tiny 3-byte chunks (splitting header and body across reads!)
  chunks = []
  pos = 0
  while pos < MultiZ.bytesize(stream)
    chunks << MultiZ.byteslice(stream, pos, 3)
    pos += 3
  end

  mock_sock = ChunkedMockSocket.new(chunks)
  transport = MultiZ::Net::Transport.new(mock_sock, 5.0)

  # Poll enough times to consume all 3-byte chunks
  30.times { transport.poll }

  msg = transport.pop_message
  MiniRunner.assert(!msg.nil?, "Expected TEST message after chunked reassembly")
  MiniRunner.assert_equal("TEST", msg["type"])
  MiniRunner.assert_equal(true, msg["data"]["ok"])
  MiniRunner.assert_equal("Ash", msg["data"]["name"])
  MiniRunner.assert_equal(nil, transport.pop_message, "PING must not appear in inbox")

  # Verify transport automatically responded with a PONG frame
  MiniRunner.assert(MultiZ.bytesize(mock_sock.sent_bytes) > 4, "Expected automatic PONG response")
  pong_len = MultiZ.byteslice(mock_sock.sent_bytes, 0, 4).unpack("N")[0]
  pong = MultiZ::JSON.parse(MultiZ.byteslice(mock_sock.sent_bytes, 4, pong_len))
  MiniRunner.assert_equal("PONG", pong["type"])
  MiniRunner.assert_equal(123, pong["data"]["t"])
end

MiniRunner.test("Transport: clean BYE disconnect and idle timeout") do
  srv_sock, cli_sock = open_loopback_pair
  begin
    t_srv = MultiZ::Net::Transport.new(srv_sock, 5.0)
    t_cli = MultiZ::Net::Transport.new(cli_sock, 5.0)

    t_cli.close(true)
    MiniRunner.assert(!t_cli.connected?)

    ok = poll_until(2.0) { !t_srv.poll }
    MiniRunner.assert(ok, "Server should detect BYE disconnect")
    MiniRunner.assert(!t_srv.connected?)
    MiniRunner.assert(t_srv.disconnect_reason.to_s.include?("cleanly"), "Expected clean disconnect reason, got: #{t_srv.disconnect_reason}")
  ensure
    srv_sock.close
    cli_sock.close
  end

  # Idle timeout test
  idle_sock = ChunkedMockSocket.new([])
  t_idle = MultiZ::Net::Transport.new(idle_sock, 0.12)
  MiniRunner.assert(t_idle.poll)
  sleep 0.15
  MiniRunner.assert(!t_idle.poll, "Transport should time out after 0.12s idle")
  MiniRunner.assert(t_idle.disconnect_reason.to_s.include?("timed out"))
end

#-------------------------------------------------------------------------------
# 6. protocol/messages.rb + protocol/session.rb
#-------------------------------------------------------------------------------
MiniRunner.test("Protocol.normalize_rules clamps invalid inputs and keeps adapter_options") do
  norm = MultiZ::Protocol.normalize_rules({
    "format"          => "triples",
    "level_mode"      => "flat999",
    "bag_items"       => 1,
    "team_preview"    => true,
    "team_size"       => 99,
    "turn_timer"      => 45,
    "adapter_options" => { "inverse" => true }
  })
  MiniRunner.assert_equal("singles", norm["format"])
  MiniRunner.assert_equal("actual", norm["level_mode"])
  MiniRunner.assert_equal(true, norm["bag_items"])
  MiniRunner.assert_equal(true, norm["team_preview"])
  MiniRunner.assert_equal(6, norm["team_size"])
  MiniRunner.assert_equal(0, norm["turn_timer"])
  MiniRunner.assert_equal({ "inverse" => true }, norm["adapter_options"])

  norm2 = MultiZ::Protocol.normalize_rules({
    "format"     => "doubles",
    "series"     => "bo3",
    "level_mode" => "flat50",
    "team_size"  => 4,
    "turn_timer" => 60
  })
  MiniRunner.assert_equal("doubles", norm2["format"])
  MiniRunner.assert_equal("bo3", norm2["series"])
  MiniRunner.assert_equal("flat50", norm2["level_mode"])
  MiniRunner.assert_equal(4, norm2["team_size"])
  MiniRunner.assert_equal(60, norm2["turn_timer"])
end

MiniRunner.test("Session: full Host<->Guest handshake (matching versions & fingerprints)") do
  srv_sock, cli_sock = open_loopback_pair
  begin
    host = MultiZ::Protocol::Session.new(:host, MultiZ::Net::Transport.new(srv_sock, 5.0), {
      :game_id      => "pokemon_z",
      :game_name    => "Pokémon Z",
      :fingerprint  => "deadbeef",
      :trainer_name => "Red"
    })
    guest = MultiZ::Protocol::Session.new(:guest, MultiZ::Net::Transport.new(cli_sock, 5.0), {
      :game_id      => "pokemon_z",
      :game_name    => "Pokémon Z",
      :fingerprint  => "deadbeef",
      :trainer_name => "Blue"
    })

    MiniRunner.assert(host.host? && !host.guest?)
    MiniRunner.assert(guest.guest? && !guest.host?)

    host.start_handshake
    guest.start_handshake

    ok = poll_until(2.0) do
      host.poll
      guest.poll
      host.handshake_done? && guest.handshake_done?
    end
    MiniRunner.assert(ok, "Handshake timed out")
    MiniRunner.assert_equal(nil, host.handshake_error)
    MiniRunner.assert_equal(nil, guest.handshake_error)
    MiniRunner.assert_equal([], host.warnings)
    MiniRunner.assert_equal([], guest.warnings)
    MiniRunner.assert_equal("Blue", host.peer_name)
    MiniRunner.assert_equal("Red", guest.peer_name)

    # Verify typed message routing & clear_battle_queues!
    host.send_msg(MultiZ::Protocol::Msg::TURN_CMD, { "turn" => 1, "cmds" => [] })
    ok2 = poll_until(2.0) do
      host.poll
      guest.poll
      !guest.peek(MultiZ::Protocol::Msg::TURN_CMD).nil?
    end
    MiniRunner.assert(ok2, "Guest should receive TURN_CMD")
    MiniRunner.assert_equal(1, guest.peek(MultiZ::Protocol::Msg::TURN_CMD)["turn"])
    guest.clear_battle_queues!
    MiniRunner.assert_equal(nil, guest.pop(MultiZ::Protocol::Msg::TURN_CMD))
  ensure
    srv_sock.close
    cli_sock.close
  end
end

MiniRunner.test("Session: game/fingerprint mismatch produces warning without error") do
  srv_sock, cli_sock = open_loopback_pair
  begin
    host = MultiZ::Protocol::Session.new(:host, MultiZ::Net::Transport.new(srv_sock, 5.0), {
      :game_id      => "pokemon_z",
      :game_name    => "Pokémon Z",
      :fingerprint  => "11111111",
      :trainer_name => "HostPlayer"
    })
    guest = MultiZ::Protocol::Session.new(:guest, MultiZ::Net::Transport.new(cli_sock, 5.0), {
      :game_id      => "pokemon_z",
      :game_name    => "Pokémon Z",
      :fingerprint  => "22222222",
      :trainer_name => "GuestPlayer"
    })

    host.start_handshake
    guest.start_handshake

    ok = poll_until(2.0) do
      host.poll
      guest.poll
      host.handshake_done? && guest.handshake_done?
    end
    MiniRunner.assert(ok, "Handshake timed out")
    MiniRunner.assert_equal(nil, host.handshake_error)
    MiniRunner.assert_equal(nil, guest.handshake_error)
    MiniRunner.assert_equal(1, host.warnings.length)
    MiniRunner.assert_equal("game_mismatch", host.warnings[0]["type"])
    MiniRunner.assert_equal("11111111", host.warnings[0]["local_fp"])
    MiniRunner.assert_equal("22222222", host.warnings[0]["peer_fp"])
    MiniRunner.assert_equal(1, guest.warnings.length)
  ensure
    srv_sock.close
    cli_sock.close
  end
end

MiniRunner.test("Session: protocol version mismatch sets handshake_error") do
  srv_sock, cli_sock = open_loopback_pair
  begin
    t_host  = MultiZ::Net::Transport.new(srv_sock, 5.0)
    t_guest = MultiZ::Net::Transport.new(cli_sock, 5.0)

    host = MultiZ::Protocol::Session.new(:host, t_host, {
      :game_id      => "pokemon_z",
      :game_name    => "Pokémon Z",
      :fingerprint  => "abcdef01",
      :trainer_name => "Host"
    })

    # Send a HELLO with an incompatible protocol_version from the guest side
    t_guest.send_message(MultiZ::Protocol::Msg::HELLO, {
      "protocol_version" => MultiZ::Version::PROTOCOL_VERSION + 99,
      "mod_version"      => "9.9.9",
      "game_id"          => "pokemon_z",
      "game_name"        => "Pokémon Z",
      "fingerprint"      => "abcdef01",
      "trainer_name"     => "FutureGuest"
    })

    ok = poll_until(2.0) do
      t_guest.poll
      host.poll
      host.handshake_done?
    end
    MiniRunner.assert(ok, "Host should finish handshake with error")
    MiniRunner.assert(!host.handshake_error.nil?, "Expected handshake_error on protocol mismatch")
    MiniRunner.assert(host.handshake_error.include?((MultiZ::Version::PROTOCOL_VERSION + 99).to_s))
  ensure
    srv_sock.close
    cli_sock.close
  end
end

MiniRunner.test("LanDiscovery: UDP broadcast advertiser & scanner discover room and expire TTL") do
  disc_port = 19876
  scanner = MultiZ::Net::LanScanner.new(disc_port, 0.25)
  adv = MultiZ::Net::LanAdvertiser.new({
    :tcp_port       => 18765,
    :discovery_port => disc_port,
    :trainer_name   => "Miguel",
    :game_id        => "pokemon_z",
    :game_name      => "Pokémon Z"
  })
  begin
    MiniRunner.assert_equal(true, scanner.active?)
    MiniRunner.assert_equal(true, adv.active?)
    adv.tick(true)

    found = []
    30.times do
      scanner.poll
      found = scanner.rooms
      break unless found.empty?
      sleep(0.01)
    end
    MiniRunner.assert(!found.empty?, "Expected at least one discovered LAN room")
    room = found[0]
    MiniRunner.assert_equal("Miguel", room[:trainer])
    MiniRunner.assert_equal("Pokémon Z", room[:game_name])
    MiniRunner.assert_equal(18765, room[:port])

    sleep(0.30)
    scanner.poll
    MiniRunner.assert_equal(0, scanner.rooms.length, "Expired room should be pruned")
  ensure
    adv.close
    scanner.close
  end
end

MiniRunner.summary!

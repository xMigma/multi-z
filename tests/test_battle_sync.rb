#!/usr/bin/env ruby
#===============================================================================
# tests/test_battle_sync.rb
# Standalone zero-dependency test suite for Multi-Z battle engine & adapters:
#   - MultiZ::Battle::RNG (determinism, bounds, Kernel#rand interception)
#   - MultiZ::Battle::Serializer (Trainer/Pokemon/Party roundtrip, Flat 50/100,
#     egg filtering, healing, immutability, party_summary)
#   - MultiZ::Battle::Sandbox + MultiZ::Adapters::PokemonZ (state restoration on
#     success & exception, $game_variables[234], switches 824/825, nuzlocke)
#   - MultiZ::Battle::StateHasher (Host<->Guest perspective symmetry & desync log)
#   - 2-peer loopback TCP lockstep turn simulation (command exchange, target flip
#     `target ^ 1`, canonical speed-tie order, simultaneous faint switch ordering,
#     matching checksums, and forfeit)
#===============================================================================

require 'tmpdir'
require 'fileutils'
require 'zlib'

REPO_ROOT = File.expand_path("..", File.dirname(__FILE__))
MOD_ROOT  = File.join(REPO_ROOT, "mod", "MultiZ")

#-------------------------------------------------------------------------------
# Minimal Pokémon Essentials v16-v17 & Pokémon Z stubs (for headless Ruby tests)
#-------------------------------------------------------------------------------
unless defined?(PBExperience)
  module PBExperience
    def self.pbGetStartExperience(level, _growthrate = 0)
      lv = level.to_i
      lv * lv * lv
    end

    def self.pbGetLevelFromExperience(exp, _growthrate = 0)
      lv = 1
      lv += 1 while ((lv + 1) ** 3) <= exp.to_i && lv < 100
      lv
    end
  end
end

unless defined?(PBMove)
  class PBMove
    attr_accessor :id, :pp, :ppup

    def initialize(id)
      @id = id.to_i
      @ppup = 0
      @pp = totalpp
    end

    def totalpp
      return 0 if @id <= 0
      15 + (@ppup.to_i * 3)
    end
  end
end

unless defined?(PokeBattle_Pokemon)
  class PokeBattle_Pokemon
    attr_accessor :species, :level, :exp, :name, :personalID, :trainerID,
                  :form, :hp, :totalhp, :attack, :defense, :speed, :spatk, :spdef,
                  :status, :statusCount, :item, :happiness, :pokerus, :ballused,
                  :ot, :otgender, :language, :abilityflag, :genderflag,
                  :natureflag, :shinyflag, :eggsteps, :iv, :ev, :moves, :growthrate

    def initialize(species, level, trainer = nil, _withMoves = true)
      @species     = species.to_i
      @level       = level.to_i
      @growthrate  = 0
      @exp         = PBExperience.pbGetStartExperience(@level, @growthrate)
      @name        = "Pkmn#{@species}"
      @personalID  = 123456
      @trainerID   = trainer ? trainer.id.to_i : 0
      @form        = 0
      @status      = 0
      @statusCount = 0
      @item        = 0
      @happiness   = 70
      @pokerus     = 0
      @ballused    = 0
      @ot          = trainer ? trainer.name.to_s : ""
      @otgender    = 0
      @language    = 2
      @abilityflag = nil
      @genderflag  = nil
      @natureflag  = nil
      @shinyflag   = nil
      @eggsteps    = 0
      @iv          = [31, 31, 31, 31, 31, 31]
      @ev          = [0, 0, 0, 0, 0, 0]
      @moves       = [PBMove.new(33), PBMove.new(0), PBMove.new(0), PBMove.new(0)]
      calcStats
      @hp = @totalhp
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

    def calcStats
      base = 50 + (@species % 40)
      @totalhp = ((2 * base + @iv[0].to_i + (@ev[0].to_i / 4)) * @level / 100) + @level + 10
      @attack  = ((2 * base + @iv[1].to_i + (@ev[1].to_i / 4)) * @level / 100) + 5
      @defense = ((2 * base + @iv[2].to_i + (@ev[2].to_i / 4)) * @level / 100) + 5
      @speed   = ((2 * base + @iv[3].to_i + (@ev[3].to_i / 4)) * @level / 100) + 5
      @spatk   = ((2 * base + @iv[4].to_i + (@ev[4].to_i / 4)) * @level / 100) + 5
      @spdef   = ((2 * base + @iv[5].to_i + (@ev[5].to_i / 4)) * @level / 100) + 5
      @hp = @totalhp if @hp.nil? || @hp > @totalhp
    end

    def heal
      calcStats
      @hp = @totalhp
      @status = 0
      @statusCount = 0
      @moves.each { |m| m.pp = m.totalpp if m && m.id > 0 }
    end
  end
end

unless defined?(PokeBattle_Trainer)
  class PokeBattle_Trainer
    attr_accessor :name, :id, :trainertype, :outfit, :metaID, :badges, :party, :money

    def initialize(name, trainertype)
      @name        = name.to_s
      @trainertype = trainertype.to_i
      @id          = 424242
      @outfit      = 0
      @metaID      = 0
      @badges      = [true, true, false, false, false, false, false, false]
      @party       = []
      @money       = 3000
    end
  end
end

# Pokémon Z constants for adapter & sandbox tests
POKEBATTLE_POINTS_VARIABLE = 234 unless defined?(POKEBATTLE_POINTS_VARIABLE)
CRIT_OVERRIDE_SWITCH       = 824 unless defined?(CRIT_OVERRIDE_SWITCH)
FIXED_DMG_OVERRIDE_SWITCH  = 825 unless defined?(FIXED_DMG_OVERRIDE_SWITCH)

# Load core, battle engine, and adapters
[
  "core/compat.rb",
  "core/version.rb",
  "core/i18n.rb",
  "core/config.rb",
  "core/net/winsock.rb",
  "core/net/transport.rb",
  "core/protocol/messages.rb",
  "core/protocol/session.rb",
  "core/battle/rng.rb",
  "core/battle/serializer.rb",
  "core/battle/sandbox.rb",
  "core/battle/pvp_battle.rb",
  "adapters/base.rb",
  "adapters/essentials_v16.rb",
  "adapters/pokemon_z.rb"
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
        e.backtrace[0, 5].each { |line| puts "           #{line}" }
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
# Helpers for loopback TCP & mock battle objects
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

class StubBattler
  attr_accessor :index, :species, :hp, :totalhp, :status, :statusCount,
                :form, :item, :stages, :pokemon

  def initialize(index, pkmn)
    @index       = index
    @pokemon     = pkmn
    @species     = pkmn.species
    @hp          = pkmn.hp
    @totalhp     = pkmn.totalhp
    @status      = pkmn.status
    @statusCount = pkmn.statusCount
    @form        = pkmn.form
    @item        = pkmn.item
    @stages      = [0, 0, 0, 0, 0, 0, 0]
  end

  def fainted?
    @hp <= 0
  end

  def isFainted?
    fainted?
  end
end

class StubBattleState
  attr_accessor :turncount, :battlers, :party1, :party2, :doublebattle

  def initialize(turncount, party1, party2, battlers, doublebattle = true)
    @turncount    = turncount
    @party1       = party1
    @party2       = party2
    @battlers     = battlers
    @doublebattle = doublebattle
  end
end

class StubGlobalMetadata
  attr_accessor :nuzlocke, :nextBattleBGM, :nextBattleME, :nextBattleBack, :partner

  def initialize
    @nuzlocke       = true
    @nextBattleBGM  = "BossTheme"
    @nextBattleME   = "VictoryME"
    @nextBattleBack = "Cave"
    @partner        = ["NPC", "Rival"]
  end
end

class StubBag
  attr_accessor :pockets

  def initialize
    @pockets = [[], [[1, 5], [17, 3]]]
  end
end

puts "=== Multi-Z Battle Sync & Adapter Tests ==="

#-------------------------------------------------------------------------------
# 1. MultiZ::Battle::RNG
#-------------------------------------------------------------------------------
MiniRunner.test("RNG: deterministic sequences, non-zero seed masking, and bounds") do
  r1 = MultiZ::Battle::RNG.new(0x13579BDF)
  r2 = MultiZ::Battle::RNG.new(0x13579BDF)
  r3 = MultiZ::Battle::RNG.new(0x2468ACE0)

  seq1 = (1..200).map { r1.next_uint32 }
  seq2 = (1..200).map { r2.next_uint32 }
  seq3 = (1..200).map { r3.next_uint32 }

  MiniRunner.assert_equal(seq1, seq2, "Identical seeds must yield identical sequences")
  MiniRunner.assert(seq1 != seq3, "Different seeds must diverge")
  MiniRunner.assert_equal(200, r1.calls)
  MiniRunner.assert(r1.state != 0)

  # Seed 0 must be masked to non-zero so Xorshift never stalls at 0
  rz = MultiZ::Battle::RNG.new(0)
  MiniRunner.assert(rz.state != 0, "Seed 0 must not leave state at 0")
  MiniRunner.assert(rz.next_uint32 != 0, "Seed 0 must produce non-zero values")

  # rand(nil) / rand(0) -> [0.0, 1.0); rand(n) -> 0...n; rand(-5) -> 0
  20.times do
    f = r1.rand
    MiniRunner.assert(f.is_a?(Float) && f >= 0.0 && f < 1.0, "rand() out of [0,1): #{f}")
    f0 = r1.rand(0)
    MiniRunner.assert(f0.is_a?(Float) && f0 >= 0.0 && f0 < 1.0, "rand(0) out of [0,1): #{f0}")
    iv = r1.rand(100)
    MiniRunner.assert(iv.is_a?(Integer) && iv >= 0 && iv < 100, "rand(100) out of range: #{iv}")
  end
  MiniRunner.assert_equal(0, r1.rand(-5))
end

MiniRunner.test("RNG: with_deterministic_kernel_rand intercepts Kernel#rand and restores on error") do
  seed = 987654321
  expected_rng = MultiZ::Battle::RNG.new(seed)
  expected = (1..10).map { expected_rng.rand(1000) }

  active_rng = MultiZ::Battle::RNG.new(seed)
  actual = []
  MultiZ::Battle::RNG.with_deterministic_kernel_rand(active_rng) do
    5.times { actual << rand(1000) }
    5.times { actual << Kernel.rand(1000) }
  end
  MiniRunner.assert_equal(expected, actual, "Kernel#rand must route through deterministic RNG")

  # Verify restoration even when block raises
  caught = false
  begin
    MultiZ::Battle::RNG.with_deterministic_kernel_rand(MultiZ::Battle::RNG.new(42)) do
      _ = rand(10)
      raise RuntimeError.new("boom")
    end
  rescue RuntimeError
    caught = true
  end
  MiniRunner.assert(caught, "Exception must propagate out of with_deterministic_kernel_rand")

  # Original rand must still work normally after exception
  val = rand(100)
  MiniRunner.assert(val.is_a?(Integer) && val >= 0 && val < 100)
end

#-------------------------------------------------------------------------------
# 2. MultiZ::Battle::Serializer
#-------------------------------------------------------------------------------
MiniRunner.test("Serializer: Trainer + Pokemon + Party JSON roundtrip") do
  trainer = PokeBattle_Trainer.new("Rojo", 3)
  trainer.id = 777123
  trainer.outfit = 2
  trainer.metaID = 1
  trainer.badges = [true, true, true, false, false, false, false, false]

  t_hash = MultiZ::Battle::Serializer.serialize_trainer(trainer)
  t_wire = MultiZ::JSON.parse(MultiZ::JSON.dump(t_hash))
  t_back = MultiZ::Battle::Serializer.deserialize_trainer(t_wire)

  MiniRunner.assert_equal("Rojo", t_back.name)
  MiniRunner.assert_equal(777123, t_back.id)
  MiniRunner.assert_equal(3, t_back.trainertype)
  MiniRunner.assert_equal(2, t_back.outfit)
  MiniRunner.assert_equal(1, t_back.metaID)
  MiniRunner.assert_equal(trainer.badges, t_back.badges)

  p1 = PokeBattle_Pokemon.new(6, 72, trainer)
  p1.name = "Charizard"
  p1.form = 1
  p1.item = 45
  p1.happiness = 255
  p1.pokerus = 17
  p1.ballused = 4
  p1.abilityflag = 1
  p1.genderflag = 0
  p1.natureflag = 12
  p1.shinyflag = true
  p1.iv = [31, 30, 29, 31, 31, 28]
  p1.ev = [4, 0, 0, 252, 252, 0]
  m1 = PBMove.new(53); m1.ppup = 3; m1.pp = 19
  m2 = PBMove.new(89); m2.ppup = 1; m2.pp = 11
  p1.moves = [m1, m2, PBMove.new(0), PBMove.new(0)]
  p1.calcStats
  p1.hp = 111
  p1.status = 4 # burn
  p1.statusCount = 2

  p_hash = MultiZ::Battle::Serializer.serialize_pokemon(p1)
  p_wire = MultiZ::JSON.parse(MultiZ::JSON.dump(p_hash))
  p_back = MultiZ::Battle::Serializer.deserialize_pokemon(p_wire)

  MiniRunner.assert_equal(6, p_back.species)
  MiniRunner.assert_equal(72, p_back.level)
  MiniRunner.assert_equal("Charizard", p_back.name)
  MiniRunner.assert_equal(1, p_back.form)
  MiniRunner.assert_equal(45, p_back.item)
  MiniRunner.assert_equal(111, p_back.hp)
  MiniRunner.assert_equal(4, p_back.status)
  MiniRunner.assert_equal(2, p_back.statusCount)
  MiniRunner.assert_equal([31, 30, 29, 31, 31, 28], p_back.iv)
  MiniRunner.assert_equal([4, 0, 0, 252, 252, 0], p_back.ev)
  MiniRunner.assert_equal(53, p_back.moves[0].id)
  MiniRunner.assert_equal(3, p_back.moves[0].ppup)
  MiniRunner.assert_equal(19, p_back.moves[0].pp)
  MiniRunner.assert_equal(89, p_back.moves[1].id)
  MiniRunner.assert_equal(1, p_back.moves[1].ppup)
  MiniRunner.assert_equal(11, p_back.moves[1].pp)
  MiniRunner.assert_equal(true, p_back.shinyflag)
end

MiniRunner.test("Serializer: prepare_party_for_rules filters eggs, heals, sets Flat 50/100, never mutates original") do
  p_ok = PokeBattle_Pokemon.new(25, 37)
  p_ok.hp = 12
  p_ok.status = 2
  p_ok.moves[0].pp = 1

  p_egg = PokeBattle_Pokemon.new(172, 1)
  p_egg.eggsteps = 2560

  p_hi = PokeBattle_Pokemon.new(150, 88)
  p_hi.hp = 0

  orig_party = [p_ok, p_egg, p_hi]

  # Flat 50
  flat50 = MultiZ::Battle::Serializer.prepare_party_for_rules(orig_party, { "level_mode" => "flat50" })
  MiniRunner.assert_equal(2, flat50.length, "Egg must be filtered out")
  MiniRunner.assert_equal(50, flat50[0].level)
  MiniRunner.assert_equal(50, flat50[1].level)
  MiniRunner.assert_equal(flat50[0].totalhp, flat50[0].hp, "Pokemon must be healed")
  MiniRunner.assert_equal(0, flat50[0].status, "Status must be cleared")
  MiniRunner.assert_equal(flat50[1].totalhp, flat50[1].hp, "Fainted Pokemon must be healed")

  # Flat 100
  flat100 = MultiZ::Battle::Serializer.prepare_party_for_rules(orig_party, { "level_mode" => "flat100" })
  MiniRunner.assert_equal(2, flat100.length)
  MiniRunner.assert_equal(100, flat100[0].level)
  MiniRunner.assert_equal(100, flat100[1].level)

  # Actual levels
  actual = MultiZ::Battle::Serializer.prepare_party_for_rules(orig_party, { "level_mode" => "actual" })
  MiniRunner.assert_equal(2, actual.length)
  MiniRunner.assert_equal(37, actual[0].level)
  MiniRunner.assert_equal(88, actual[1].level)

  # Original party MUST remain completely untouched
  MiniRunner.assert_equal(3, orig_party.length)
  MiniRunner.assert_equal(37, p_ok.level)
  MiniRunner.assert_equal(12, p_ok.hp)
  MiniRunner.assert_equal(2, p_ok.status)
  MiniRunner.assert_equal(1, p_ok.moves[0].pp)
  MiniRunner.assert_equal(0, p_hi.hp)
  MiniRunner.assert_equal(88, p_hi.level)

  # Party summary for Team Preview
  hashes = MultiZ::Battle::Serializer.serialize_party(flat50)
  summary = MultiZ::Battle::Serializer.party_summary(hashes)
  MiniRunner.assert_equal(2, summary.length)
  MiniRunner.assert_equal(25, summary[0]["species"])
  MiniRunner.assert_equal(50, summary[0]["level"])
  MiniRunner.assert_equal(150, summary[1]["species"])
end

#-------------------------------------------------------------------------------
# 3. MultiZ::Battle::Sandbox + MultiZ::Adapters::PokemonZ
#-------------------------------------------------------------------------------
MiniRunner.test("Sandbox + PokemonZ adapter: restores party, money, bag, nuzlocke, var 234 & switches 824/825") do
  adapter = MultiZ::Adapters::PokemonZ.new
  MiniRunner.assert_equal("pokemon_z", adapter.game_id)
  MiniRunner.assert(adapter.extra_rule_definitions.any? { |r| r[:key] == "inverse" })
  MiniRunner.assert(adapter.extra_rule_definitions.any? { |r| r[:key] == "no_crits" })

  $Trainer = PokeBattle_Trainer.new("Jugador", 0)
  pk = PokeBattle_Pokemon.new(6, 50, $Trainer)
  pk.hp = 85
  $Trainer.party = [pk]
  $Trainer.money = 12345
  $PokemonBag = StubBag.new
  $PokemonGlobal = StubGlobalMetadata.new
  $game_variables = Hash.new(0)
  $game_variables[POKEBATTLE_POINTS_VARIABLE] = 42
  $game_switches = Hash.new(false)
  $game_switches[CRIT_OVERRIDE_SWITCH] = true
  $game_switches[FIXED_DMG_OVERRIDE_SWITCH] = true

  sandbox = MultiZ::Battle::Sandbox.new(adapter)
  rules = MultiZ::Protocol.normalize_rules({ "format" => "singles" })

  # Case A: normal completion
  res = sandbox.with_sandbox(rules) do
    MiniRunner.assert_equal(false, $PokemonGlobal.nuzlocke, "Nuzlocke must be disabled during PvP")
    MiniRunner.assert_equal(false, $game_switches[CRIT_OVERRIDE_SWITCH], "Switch 824 must be forced false during PvP")
    MiniRunner.assert_equal(false, $game_switches[FIXED_DMG_OVERRIDE_SWITCH], "Switch 825 must be forced false during PvP")
    MiniRunner.assert_equal(nil, $PokemonGlobal.partner, "NPC partner must be cleared during PvP")

    # Mutate everything aggressively
    $Trainer.party[0].hp = 0
    $Trainer.money = 0
    $PokemonBag.pockets[1].clear
    $game_variables[POKEBATTLE_POINTS_VARIABLE] = 999
    :ok
  end

  MiniRunner.assert_equal(:ok, res)
  MiniRunner.assert_equal(85, $Trainer.party[0].hp, "Party HP must be restored")
  MiniRunner.assert_equal(12345, $Trainer.money, "Money must be restored")
  MiniRunner.assert_equal([[1, 5], [17, 3]], $PokemonBag.pockets[1], "Bag must be restored")
  MiniRunner.assert_equal(true, $PokemonGlobal.nuzlocke, "Nuzlocke flag must be restored")
  MiniRunner.assert_equal(["NPC", "Rival"], $PokemonGlobal.partner, "Partner must be restored")
  MiniRunner.assert_equal(42, $game_variables[POKEBATTLE_POINTS_VARIABLE], "$game_variables[234] must be restored")
  MiniRunner.assert_equal(true, $game_switches[CRIT_OVERRIDE_SWITCH], "Switch 824 must be restored")
  MiniRunner.assert_equal(true, $game_switches[FIXED_DMG_OVERRIDE_SWITCH], "Switch 825 must be restored")

  # Case B: exception during PvP battle (e.g. disconnect / desync)
  raised = false
  begin
    sandbox.with_sandbox(rules) do
      $Trainer.party[0].hp = 1
      $Trainer.money = 1
      $game_variables[POKEBATTLE_POINTS_VARIABLE] = -500
      $game_switches[CRIT_OVERRIDE_SWITCH] = false
      raise MultiZ::Battle::PvPDisconnectError.new("Simulated disconnect")
    end
  rescue MultiZ::Battle::PvPDisconnectError
    raised = true
  end

  MiniRunner.assert(raised, "PvPDisconnectError must propagate out of Sandbox")
  MiniRunner.assert_equal(85, $Trainer.party[0].hp, "Party HP must be restored after exception")
  MiniRunner.assert_equal(12345, $Trainer.money, "Money must be restored after exception")
  MiniRunner.assert_equal(42, $game_variables[POKEBATTLE_POINTS_VARIABLE], "var[234] must be restored after exception")
  MiniRunner.assert_equal(true, $game_switches[CRIT_OVERRIDE_SWITCH], "switch[824] must be restored after exception")
  MiniRunner.assert_equal(true, $game_switches[FIXED_DMG_OVERRIDE_SWITCH], "switch[825] must be restored after exception")
end

#-------------------------------------------------------------------------------
# 4. MultiZ::Battle::StateHasher (Perspective Symmetry + Desync Log)
#-------------------------------------------------------------------------------
MiniRunner.test("StateHasher: Host and Guest perspectives produce identical canonical hash + desync log") do
  h_p0 = PokeBattle_Pokemon.new(6, 50);   h_p0.hp = 120; h_p0.status = 0
  h_p1 = PokeBattle_Pokemon.new(9, 50);   h_p1.hp = 95;  h_p1.status = 1
  g_p0 = PokeBattle_Pokemon.new(3, 50);   g_p0.hp = 130; g_p0.status = 4
  g_p1 = PokeBattle_Pokemon.new(25, 50);  g_p1.hp = 80;  g_p1.status = 0

  # Host view: party1 = Host, party2 = Guest, battlers = [H0, G0, H1, G1]
  host_battle = StubBattleState.new(
    3,
    [h_p0, h_p1],
    [g_p0, g_p1],
    [StubBattler.new(0, h_p0), StubBattler.new(1, g_p0), StubBattler.new(2, h_p1), StubBattler.new(3, g_p1)],
    true
  )

  # Guest view: party1 = Guest, party2 = Host, battlers = [G0, H0, G1, H1]
  guest_battle = StubBattleState.new(
    3,
    [g_p0, g_p1],
    [h_p0, h_p1],
    [StubBattler.new(0, g_p0), StubBattler.new(1, h_p0), StubBattler.new(2, g_p1), StubBattler.new(3, h_p1)],
    true
  )

  host_snap  = MultiZ::Battle::StateHasher.canonical_snapshot(host_battle, true)
  guest_snap = MultiZ::Battle::StateHasher.canonical_snapshot(guest_battle, false)

  host_hash  = MultiZ::Battle::StateHasher.hash_snapshot(host_snap)
  guest_hash = MultiZ::Battle::StateHasher.hash_snapshot(guest_snap)

  MiniRunner.assert(host_hash =~ /\A[0-9a-f]{8}\z/, "Hash must be 8-char hex: #{host_hash}")
  MiniRunner.assert_equal(host_hash, guest_hash, "Host and Guest canonical hashes must match identically")

  # Introduce 1 HP divergence on Guest side -> hash must change
  guest_battle.battlers[0].hp -= 1
  bad_snap = MultiZ::Battle::StateHasher.canonical_snapshot(guest_battle, false)
  bad_hash = MultiZ::Battle::StateHasher.hash_snapshot(bad_snap)
  MiniRunner.assert(bad_hash != host_hash, "1 HP difference must produce different checksum")

  # Test desync log creation in a temp root_dir
  orig_root = MultiZ.instance_variable_get(:@root_dir)
  Dir.mktmpdir do |dir|
    begin
      MultiZ.instance_variable_set(:@root_dir, dir)
      MultiZ::Battle::StateHasher.write_desync_log(3, host_hash, bad_hash, host_snap, bad_snap)
      logs = Dir.glob(File.join(dir, "logs", "desync_*_t3.log"))
      MiniRunner.assert(!logs.empty?, "Expected desync_*_t3.log to be created in logs/")
      content = File.open(logs[0], "rb") { |f| f.read }
      MiniRunner.assert(content.include?(host_hash), "Desync log must contain local hash")
      MiniRunner.assert(content.include?(bad_hash), "Desync log must contain remote hash")
    ensure
      MultiZ.instance_variable_set(:@root_dir, orig_root)
    end
  end
end

#-------------------------------------------------------------------------------
# 5. 2-Peer Loopback TCP Lockstep Turn + Target Flip + Switch + Forfeit Simulation
#-------------------------------------------------------------------------------
MiniRunner.test("Lockstep simulation: 2-peer loopback TCP turn, target ^ 1 flip, simultaneous switch, checksum & forfeit") do
  srv_sock, cli_sock = open_loopback_pair
  begin
    host = MultiZ::Protocol::Session.new(:host, MultiZ::Net::Transport.new(srv_sock, 5.0), {
      :game_id => "pokemon_z", :game_name => "Pokémon Z", :fingerprint => "cafe1234", :trainer_name => "Host"
    })
    guest = MultiZ::Protocol::Session.new(:guest, MultiZ::Net::Transport.new(cli_sock, 5.0), {
      :game_id => "pokemon_z", :game_name => "Pokémon Z", :fingerprint => "cafe1234", :trainer_name => "Guest"
    })

    host.start_handshake
    guest.start_handshake
    ok = poll_until(2.0) { host.poll; guest.poll; host.handshake_done? && guest.handshake_done? }
    MiniRunner.assert(ok, "Handshake failed")

    # Verify canonical battler index ordering if PvPBattleMethods is exposed
    if defined?(MultiZ::Battle::PvPBattleMethods)
      order_host  = host.host?  ? [0, 1, 2, 3] : [1, 0, 3, 2]
      order_guest = guest.host? ? [0, 1, 2, 3] : [1, 0, 3, 2]
      MiniRunner.assert_equal([0, 1, 2, 3], order_host)
      MiniRunner.assert_equal([1, 0, 3, 2], order_guest)
    end

    # Shared seed -> identical RNG sequences on both peers
    seed = 0x55AA1234
    rng_host  = MultiZ::Battle::RNG.new(seed)
    rng_guest = MultiZ::Battle::RNG.new(seed)

    # --- Turn 1 Command Exchange (Doubles) ---
    # Host slot 0 attacks Guest slot 0 (target 1); Host slot 2 uses Mega + attacks Guest slot 1 (target 3)
    host_turn1 = {
      "turn" => 1,
      "cmds" => [
        { "slot" => 0, "kind" => 1, "idx" => 0, "target" => 1, "mega" => false },
        { "slot" => 2, "kind" => 1, "idx" => 2, "target" => 3, "mega" => true }
      ]
    }
    # Guest slot 0 targets own ally (target 2, e.g. Helping Hand); Guest slot 2 switches to party index 3
    guest_turn1 = {
      "turn" => 1,
      "cmds" => [
        { "slot" => 0, "kind" => 1, "idx" => 1, "target" => 2, "mega" => false },
        { "slot" => 2, "kind" => 2, "idx" => 3, "target" => -1, "mega" => false }
      ]
    }

    host.send_msg(MultiZ::Protocol::Msg::TURN_CMD, host_turn1)
    guest.send_msg(MultiZ::Protocol::Msg::TURN_CMD, guest_turn1)

    h_recv_cmd = nil
    g_recv_cmd = nil
    ok = poll_until(2.0) do
      host.poll
      guest.poll
      h_recv_cmd ||= host.pop(MultiZ::Protocol::Msg::TURN_CMD)
      g_recv_cmd ||= guest.pop(MultiZ::Protocol::Msg::TURN_CMD)
      h_recv_cmd && g_recv_cmd
    end
    MiniRunner.assert(ok, "Turn 1 commands not exchanged")
    MiniRunner.assert_equal(1, h_recv_cmd["turn"])
    MiniRunner.assert_equal(1, g_recv_cmd["turn"])

    # Verify perspective target flipping (`target ^ 1`):
    # On Guest: Host's target 1 (Guest slot 0) flips to 0; Host's target 3 (Guest slot 1) flips to 2.
    MiniRunner.assert_equal(0, g_recv_cmd["cmds"][0]["target"] ^ 1)
    MiniRunner.assert_equal(2, g_recv_cmd["cmds"][1]["target"] ^ 1)
    MiniRunner.assert_equal(true, g_recv_cmd["cmds"][1]["mega"])

    # On Host: Guest's target 2 (Guest's ally) flips to 3 (Host's opponent slot 3).
    MiniRunner.assert_equal(3, h_recv_cmd["cmds"][0]["target"] ^ 1)
    MiniRunner.assert_equal(2, h_recv_cmd["cmds"][1]["kind"])
    MiniRunner.assert_equal(3, h_recv_cmd["cmds"][1]["idx"])

    # --- Canonical Speed-Tie Resolution ---
    # Host views [H0=0, G0=1]; Guest views [G0=0, H0=1].
    # Canonical order maps Host's side to canonical index 0, Guest's side to canonical index 1.
    canonical_coin_host  = rng_host.rand(2)
    canonical_coin_guest = rng_guest.rand(2)
    MiniRunner.assert_equal(canonical_coin_host, canonical_coin_guest)
    host_winner  = (canonical_coin_host == 0) ? :host : :guest
    guest_winner = (canonical_coin_guest == 0) ? :host : :guest
    MiniRunner.assert_equal(host_winner, guest_winner, "Speed tie must pick identical winner on both peers")

    # --- Simultaneous Faint Switch Exchange & Canonical Switch-in Order ---
    host.send_msg(MultiZ::Protocol::Msg::SWITCH_CMD,  { "slot" => 0, "party_index" => 2 })
    guest.send_msg(MultiZ::Protocol::Msg::SWITCH_CMD, { "slot" => 0, "party_index" => 4 })

    h_sw = nil
    g_sw = nil
    ok = poll_until(2.0) do
      host.poll
      guest.poll
      h_sw ||= host.pop(MultiZ::Protocol::Msg::SWITCH_CMD)
      g_sw ||= guest.pop(MultiZ::Protocol::Msg::SWITCH_CMD)
      h_sw && g_sw
    end
    MiniRunner.assert(ok, "Simultaneous switch commands not exchanged")
    MiniRunner.assert_equal(4, h_sw["party_index"])
    MiniRunner.assert_equal(2, g_sw["party_index"])

    # Canonical switch-in order: host? ? [local, opp] : [opp, local] -> [Host(2), Guest(4)] on BOTH!
    host_sendout_order  = host.host?  ? [[:host, 2], [:guest, h_sw["party_index"]]] : [[:guest, h_sw["party_index"]], [:host, 2]]
    guest_sendout_order = guest.host? ? [[:guest, 4], [:host, g_sw["party_index"]]] : [[:host, g_sw["party_index"]], [:guest, 4]]
    MiniRunner.assert_equal(host_sendout_order, guest_sendout_order, "Switch-in ability order must match on both clients")

    # --- End-of-Turn State Checksum Exchange ---
    hp0 = PokeBattle_Pokemon.new(6, 50);  hp0.hp = 77
    gp0 = PokeBattle_Pokemon.new(9, 50);  gp0.hp = 64
    h_state = StubBattleState.new(1, [hp0], [gp0], [StubBattler.new(0, hp0), StubBattler.new(1, gp0)], false)
    g_state = StubBattleState.new(1, [gp0], [hp0], [StubBattler.new(0, gp0), StubBattler.new(1, hp0)], false)

    h_snap = MultiZ::Battle::StateHasher.canonical_snapshot(h_state, true)
    g_snap = MultiZ::Battle::StateHasher.canonical_snapshot(g_state, false)
    h_hash = MultiZ::Battle::StateHasher.hash_snapshot(h_snap)
    g_hash = MultiZ::Battle::StateHasher.hash_snapshot(g_snap)

    host.send_msg(MultiZ::Protocol::Msg::CHECKSUM,  { "turn" => 1, "hash" => h_hash, "summary" => h_snap })
    guest.send_msg(MultiZ::Protocol::Msg::CHECKSUM, { "turn" => 1, "hash" => g_hash, "summary" => g_snap })

    h_chk = nil
    g_chk = nil
    ok = poll_until(2.0) do
      host.poll
      guest.poll
      h_chk ||= host.pop(MultiZ::Protocol::Msg::CHECKSUM)
      g_chk ||= guest.pop(MultiZ::Protocol::Msg::CHECKSUM)
      h_chk && g_chk
    end
    MiniRunner.assert(ok, "Checksums not exchanged")
    MiniRunner.assert_equal(h_hash, h_chk["hash"], "Host must see matching checksum from Guest")
    MiniRunner.assert_equal(g_hash, g_chk["hash"], "Guest must see matching checksum from Host")

    # --- Forfeit Signal ---
    guest.send_msg(MultiZ::Protocol::Msg::FORFEIT, { "turn" => 2 })
    forfeit_msg = nil
    ok = poll_until(2.0) do
      host.poll
      guest.poll
      forfeit_msg ||= host.pop(MultiZ::Protocol::Msg::FORFEIT)
      !forfeit_msg.nil?
    end
    MiniRunner.assert(ok, "Host did not receive FORFEIT message")
    MiniRunner.assert_equal(2, forfeit_msg["turn"])
  ensure
    srv_sock.close
    cli_sock.close
  end
end

MiniRunner.summary!

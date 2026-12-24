#===============================================================================
# MultiZ/loader.rb
# Dependency-ordered module loader, adapter auto-detection, and mod bootstrap.
# Idempotent: safe if loaded or booted more than once.
#===============================================================================

module MultiZ
  LOAD_ORDER = [
    "core/compat.rb",
    "core/version.rb",
    "core/i18n.rb",
    "core/config.rb",
    "core/net/winsock.rb",
    "core/net/lan_discovery.rb",
    "core/net/transport.rb",
    "core/protocol/messages.rb",
    "core/protocol/session.rb",
    "core/battle/rng.rb",
    "core/battle/serializer.rb",
    "core/battle/sandbox.rb",
    "core/battle/pvp_battle.rb",
    "adapters/base.rb",
    "adapters/essentials_v16.rb",
    "adapters/pokemon_z.rb",
    "core/ui/theme.rb",
    "core/ui/helpers.rb",
    "core/ui/team_preview.rb",
    "core/ui/lobby_scene.rb"
  ] unless const_defined?(:LOAD_ORDER)

  @booted  = false unless instance_variable_defined?(:@booted)
  @adapter = nil   unless instance_variable_defined?(:@adapter)
  @config  = nil   unless instance_variable_defined?(:@config)

  def self.load_file(rel_path)
    full_path = File.join(File.dirname(__FILE__), rel_path)
    load(full_path)
  end

  def self.adapter
    @adapter
  end

  def self.adapter=(inst)
    @adapter = inst
  end

  def self.config
    @config
  end

  def self.booted?
    !!@booted
  end

  def self.detect_adapter
    candidates = [
      MultiZ::Adapters::PokemonZ.new,
      MultiZ::Adapters::EssentialsV16.new
    ]
    candidates.each do |cand|
      return cand if cand.detect?
    end
    MultiZ::Adapters::EssentialsV16.new
  end

  def self.config_has_language_override?
    return false unless defined?(MultiZ::Config) && File.file?(MultiZ::Config.path)
    begin
      raw = File.open(MultiZ::Config.path, "rb") { |f| f.read }
      parsed = MultiZ::JSON.parse(raw)
      return parsed.is_a?(Hash) && parsed.key?("language") && !parsed["language"].to_s.strip.empty?
    rescue Exception
      return false
    end
  end

  def self.boot!
    return @adapter if @booted

    LOAD_ORDER.each do |rel_path|
      load_file(rel_path)
    end

    has_lang_override = config_has_language_override?
    @config = MultiZ::Config.load
    @adapter = detect_adapter

    if !has_lang_override && @adapter && @adapter.respond_to?(:default_language)
      MultiZ::I18n.lang = @adapter.default_language
      if @config && @config.respond_to?(:data) && @config.data.is_a?(Hash)
        @config.data["language"] = MultiZ::I18n.lang.to_s
      end
    end

    hooked = @adapter ? @adapter.install_pause_menu_hook! : false
    @booted = true

    MultiZ.log(
      "Multi-Z v#{MultiZ::Version::MOD_VERSION} booted " +
      "(adapter=#{@adapter.game_id}, game=#{@adapter.game_name}, " +
      "lang=#{MultiZ::I18n.lang}, pause_hook=#{hooked})"
    )
    @adapter
  end
end

MultiZ.boot!

#===============================================================================
# MultiZ/core/config.rb
# Persistent local settings (last IP, port, language, default rules).
#===============================================================================

module MultiZ
  class Config
    DEFAULTS = {
      "last_ip"       => "127.0.0.1",
      "last_port"     => Version::DEFAULT_PORT,
      "language"      => "es",
      "default_rules" => {
        "format"          => "singles",
        "series"          => "bo1",
        "level_mode"      => "actual",
        "bag_items"       => false,
        "team_preview"    => false,
        "team_size"       => 6,
        "turn_timer"      => 60,
        "adapter_options" => {}
      }
    }

    def self.path
      File.join(MultiZ.root_dir, "config.json")
    end

    def self.load
      data = deep_copy(DEFAULTS)
      if File.file?(path)
        begin
          raw = File.open(path, "rb") { |f| f.read }
          parsed = MultiZ::JSON.parse(raw)
          if parsed.is_a?(Hash)
            parsed.each do |k, v|
              if k == "default_rules" && v.is_a?(Hash)
                v.each { |rk, rv| data["default_rules"][rk] = rv }
              else
                data[k] = v
              end
            end
          end
        rescue Exception => e
          MultiZ.log("Config load error: #{e.class}: #{e.message}")
        end
      end
      MultiZ::I18n.lang = data["language"] if data["language"]
      new(data)
    end

    def self.deep_copy(obj)
      case obj
      when Hash
        h = {}
        obj.each { |k, v| h[k] = deep_copy(v) }
        h
      when Array
        obj.map { |v| deep_copy(v) }
      else
        obj
      end
    end

    attr_reader :data

    def initialize(data)
      @data = data
    end

    def last_ip
      @data["last_ip"] || "127.0.0.1"
    end

    def last_ip=(val)
      @data["last_ip"] = val.to_s.strip
    end

    def last_port
      (@data["last_port"] || Version::DEFAULT_PORT).to_i
    end

    def last_port=(val)
      @data["last_port"] = val.to_i
    end

    def language
      @data["language"] || "es"
    end

    def language=(val)
      @data["language"] = val.to_s
      MultiZ::I18n.lang = val
    end

    def default_rules
      @data["default_rules"]
    end

    def save
      begin
        MultiZ.mkdir_p(File.dirname(Config.path))
        File.open(Config.path, "wb") do |f|
          f.write(MultiZ::JSON.dump(@data))
        end
      rescue Exception => e
        MultiZ.log("Config save error: #{e.class}: #{e.message}")
      end
    end
  end
end

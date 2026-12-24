#===============================================================================
# MultiZ/core/protocol/messages.rb
# Wire protocol message constants and default rules helpers.
#===============================================================================

module MultiZ
  module Protocol
    module Msg
      HELLO          = "HELLO"
      HELLO_ACK      = "HELLO_ACK"
      RULES_PROPOSE  = "RULES_PROPOSE"
      RULES_RESPONSE = "RULES_RESPONSE"
      PARTY_OFFER    = "PARTY_OFFER"
      TEAM_SELECTED  = "TEAM_SELECTED"
      BATTLE_START   = "BATTLE_START"
      TURN_CMD       = "TURN_CMD"
      SWITCH_CMD     = "SWITCH_CMD"
      CHECKSUM       = "CHECKSUM"
      FORFEIT        = "FORFEIT"
      REMATCH_REQ    = "REMATCH_REQ"
      REMATCH_ACK    = "REMATCH_ACK"
    end

    def self.normalize_rules(raw)
      h = raw.is_a?(Hash) ? raw : {}
      format = (h["format"] == "doubles") ? "doubles" : "singles"
      series = (h["series"] == "bo3") ? "bo3" : "bo1"
      level_mode = %w[actual flat50 flat100].include?(h["level_mode"].to_s) ? h["level_mode"].to_s : "actual"
      bag_items = !!h["bag_items"]
      team_preview = !!h["team_preview"]
      team_size = (h["team_size"] || 6).to_i
      team_size = 6 unless [3, 4, 6].include?(team_size)
      team_size = 4 if format == "doubles" && team_size < 2
      turn_timer = (h["turn_timer"] || 0).to_i
      turn_timer = 0 unless [0, 30, 60, 90].include?(turn_timer)
      adapter_opts = h["adapter_options"].is_a?(Hash) ? h["adapter_options"].dup : {}

      {
        "format"          => format,
        "series"          => series,
        "level_mode"      => level_mode,
        "bag_items"       => bag_items,
        "team_preview"    => team_preview,
        "team_size"       => team_size,
        "turn_timer"      => turn_timer,
        "adapter_options" => adapter_opts
      }
    end
  end
end

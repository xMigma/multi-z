#===============================================================================
# MultiZ/core/ui/team_preview.rb
# Interactive Team Preview selector: displays opponent's species + levels and
# lets the local player choose `count` Pokemon in exact battle order.
# 100% compatible with Ruby 1.8.7 and Ruby 3.x.
#===============================================================================

module MultiZ
  module UI
    class TeamPreview
      # Resolve a human-readable species name from an Essentials species ID.
      def self.species_name(species_id, fallback_name = nil)
        sid = species_id.to_i
        if defined?(PBSpecies) && PBSpecies.respond_to?(:getName)
          begin
            n = PBSpecies.getName(sid)
            return n.to_s if n && n.to_s != ""
          rescue Exception
          end
        end
        return fallback_name.to_s if fallback_name && fallback_name.to_s != ""
        "##{sid}"
      end

      # Resolve item name when Essentials PBItems is available.
      def self.item_name(item_id)
        iid = item_id.to_i
        return nil if iid <= 0
        if defined?(PBItems) && PBItems.respond_to?(:getName)
          begin
            n = PBItems.getName(iid)
            return n.to_s if n && n.to_s != ""
          rescue Exception
          end
        end
        "##{iid}"
      end

      def self.level_prefix
        (MultiZ::I18n.lang == :es) ? "Nv." : "Lv."
      end

      # Compact label for a single Pokemon hash (used for local selection & summary).
      def self.pokemon_label(pkmn_hash, include_item = false)
        return "???" unless pkmn_hash.is_a?(Hash)
        sp = species_name(pkmn_hash["species"], pkmn_hash["name"])
        lv = pkmn_hash["level"].to_i
        nick = pkmn_hash["name"].to_s
        base = if include_item && nick != "" && nick != sp
                 "#{nick} (#{sp}) #{level_prefix}#{lv}"
               else
                 "#{sp} #{level_prefix}#{lv}"
               end
        if include_item
          itm = item_name(pkmn_hash["item"])
          base = "#{base} @#{itm}" if itm
        end
        base
      end

      # Build a compact multi-line summary of the opponent's species + levels.
      def self.format_remote_summary(remote_party_summary)
        return "" unless remote_party_summary.is_a?(Array) && !remote_party_summary.empty?
        entries = remote_party_summary.map { |p| pokemon_label(p, false) }
        lines = []
        i = 0
        while i < entries.length
          chunk = entries[i, 3]
          lines << chunk.join(" | ")
          i += 3
        end
        lines.join("\n")
      end

      # Lets player pick `count = [team_size, local_party_hashes.length].min`
      # Pokemon in exact battle order without duplicates.
      # Returns Array of selected indices (e.g. [2, 0, 4]), or nil on cancel/disconnect.
      def self.select_order(local_party_hashes, remote_party_summary, team_size, peer_name, session = nil)
        return nil unless local_party_hashes.is_a?(Array) && !local_party_hashes.empty?
        count = [team_size.to_i, local_party_hashes.length].min
        return nil if count <= 0

        if Helpers.can_use_custom_windows? && defined?(Window_UnformattedTextPokemon)
          select_order_rich(local_party_hashes, remote_party_summary, count, peer_name, session)
        else
          select_order_simple(local_party_hashes, remote_party_summary, count, peer_name, session)
        end
      end

      # Rich 3-pane layout: opponent team banner on top, local party picker in middle,
      # current selection progress on bottom. Pressing B undoes the previous pick
      # (or cancels Team Preview when nothing is picked yet).
      def self.select_order_rich(local_party_hashes, remote_party_summary, count, peer_name, session)
        viewport = nil
        opp_win = nil
        msg_win = nil
        cmd_win = nil
        selected = []

        begin
          viewport = Helpers.create_overlay_viewport(99998)

          opp_header = MultiZ::I18n.t(:team_preview_title, peer_name, count)
          opp_body = format_remote_summary(remote_party_summary)
          opp_text = (opp_body == "") ? opp_header : "#{opp_header}\n#{opp_body}"

          opp_win = Window_UnformattedTextPokemon.new("")
          opp_win.viewport = viewport if viewport
          opp_win.z = 99999
          opp_win.x = 0
          opp_win.y = 0
          opp_win.width = Graphics.width
          opp_win.height = [112, (Graphics.height * 0.34).to_i].min
          opp_win.text = opp_text

          msg_win = Helpers.create_instant_message_window("", viewport)
          msg_win.z = 99999 if msg_win

          while selected.length < count
            remaining = []
            0.upto(local_party_hashes.length - 1) do |idx|
              remaining << idx unless selected.include?(idx)
            end
            break if remaining.empty?

            chosen_str = if selected.empty?
                           "-"
                         else
                           selected.map { |i| species_name(local_party_hashes[i]["species"], local_party_hashes[i]["name"]) }.join(", ")
                         end
            msg_win.text = MultiZ::I18n.t(:team_preview_pick, selected.length + 1, chosen_str) if msg_win

            cmds = remaining.map do |idx|
              "#{idx + 1}. #{pokemon_label(local_party_hashes[idx], true)}"
            end

            Helpers.dispose_safe(cmd_win)
            cmd_win = Window_CommandPokemon.new(cmds)
            cmd_win.viewport = viewport if viewport
            cmd_win.z = 100000
            cmd_win.width = [cmd_win.width, Graphics.width].min
            cmd_win.x = Graphics.width - cmd_win.width
            top_y = opp_win.height
            bottom_y = msg_win ? msg_win.y : Graphics.height
            avail_h = bottom_y - top_y
            avail_h = 64 if avail_h < 64
            cmd_win.height = avail_h if cmd_win.height > avail_h
            cmd_win.y = top_y
            cmd_win.index = 0

            picked_idx = nil
            cancelled_step = false
            loop do
              Helpers.pump_frame(opp_win, msg_win, cmd_win)
              if session && !session.poll
                return nil
              end
              if Helpers.input_triggered?(:B)
                Helpers.play_cancel_se
                cancelled_step = true
                break
              elsif Helpers.input_triggered?(:C)
                Helpers.play_decision_se
                picked_idx = remaining[cmd_win.index]
                break
              end
              sleep(0.01) unless defined?(Graphics)
            end

            if cancelled_step
              if selected.empty?
                return nil
              else
                selected.pop
              end
            elsif !picked_idx.nil?
              selected << picked_idx
            end
          end

          return (selected.length == count && selected.uniq.length == count) ? selected : nil
        ensure
          Helpers.dispose_safe(cmd_win)
          Helpers.dispose_safe(opp_win)
          Helpers.dispose_message_window(msg_win)
          Helpers.dispose_safe(viewport)
        end
      end

      # Fallback layout using standard Helpers.show_message + Helpers.show_commands.
      def self.select_order_simple(local_party_hashes, remote_party_summary, count, peer_name, session)
        opp_header = MultiZ::I18n.t(:team_preview_title, peer_name, count)
        opp_body = format_remote_summary(remote_party_summary)
        opp_text = (opp_body == "") ? opp_header : "#{opp_header}\n#{opp_body}"
        Helpers.show_message(opp_text, session)
        return nil if session && !session.connected?

        selected = []
        while selected.length < count
          remaining = []
          0.upto(local_party_hashes.length - 1) do |idx|
            remaining << idx unless selected.include?(idx)
          end
          break if remaining.empty?

          chosen_str = if selected.empty?
                         "-"
                       else
                         selected.map { |i| species_name(local_party_hashes[i]["species"], local_party_hashes[i]["name"]) }.join(", ")
                       end
          prompt = MultiZ::I18n.t(:team_preview_pick, selected.length + 1, chosen_str)
          cmds = remaining.map { |idx| "#{idx + 1}. #{pokemon_label(local_party_hashes[idx], true)}" }
          choice = Helpers.show_commands(prompt, cmds, 0, session)
          return nil if session && !session.connected?

          if choice < 0
            if selected.empty?
              return nil
            else
              selected.pop
            end
          else
            selected << remaining[choice]
          end
        end

        (selected.length == count && selected.uniq.length == count) ? selected : nil
      end
    end
  end
end

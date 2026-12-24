#===============================================================================
# MultiZ/core/ui/team_preview.rb
# Classic side-by-side Team Preview selector with real Pokemon icon sprites,
# type badges (Graphics/Pictures/types), level badges, and live peer-cancel detection.
# 100% compatible with Ruby 1.8.7 and Ruby 3.x.
#===============================================================================

module MultiZ
  module UI
    class TeamPreview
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

      def self.resolve_types(entry)
        t1 = entry.key?("type1") ? entry["type1"].to_i : -1
        t2 = entry.key?("type2") ? entry["type2"].to_i : -1
        return [t1, t2] if t1 >= 0

        # Fallback: inspect Essentials dexdata / temporary Pokemon if type1 not in hash
        if defined?(PokeBattle_Pokemon) && entry["species"].to_i > 0
          begin
            tmp = PokeBattle_Pokemon.new(entry["species"].to_i, [entry["level"].to_i, 1].max, nil, false)
            if entry["form"].to_i > 0 && tmp.respond_to?(:form=)
              tmp.form = entry["form"].to_i
            end
            t1 = tmp.respond_to?(:type1) ? tmp.type1.to_i : -1
            t2 = tmp.respond_to?(:type2) ? tmp.type2.to_i : t1
          rescue Exception
          end
        end
        [t1, t2]
      end

      def self.select_order(local_party_hashes, remote_party_summary, team_size, peer_name, session = nil)
        return nil unless local_party_hashes.is_a?(Array) && !local_party_hashes.empty?
        count = [team_size.to_i, local_party_hashes.length].min
        return nil if count <= 0

        if Helpers.can_use_canvas_ui?
          select_order_canvas(local_party_hashes, remote_party_summary, count, peer_name, session)
        else
          select_order_simple(local_party_hashes, remote_party_summary, count, peer_name, session)
        end
      end

      # Side-by-side classic DS split screen with real Pokemon sprites & type badges.
      def self.select_order_canvas(local_party_hashes, remote_party_summary, count, peer_name, session)
        bd = Backdrop.current
        if bd && !bd.disposed?
          bd.set_footer(
            (MultiZ::I18n.lang == :en) ?
              "[Up/Down] Move    [Z/Enter] Pick (#{count})    [X/Esc] Undo / Cancel" :
              "[Arriba/Abajo] Mover    [Z/Enter] Elegir (#{count})    [X/Esc] Deshacer / Cancelar"
          )
        end

        vp = nil
        sp = nil
        selected = []
        cursor = 0
        opp_list = remote_party_summary.is_a?(Array) ? remote_party_summary : []

        # Pre-resolve types once so redraws are instant
        opp_types   = opp_list.map { |e| resolve_types(e) }
        local_types = local_party_hashes.map { |e| resolve_types(e) }

        begin
          w = Graphics.width
          h = Graphics.height
          vp = Helpers.create_overlay_viewport(99996)
          sp = Sprite.new(vp)
          sp.bitmap = Bitmap.new(w, h)

          redraw = proc do
            bmp = sp.bitmap
            bmp.clear
            c = Theme.colors
            top_y = Backdrop::HEADER_H + 8
            panel_h = h - Backdrop::HEADER_H - Backdrop::FOOTER_H - 16
            gap = 8
            col_w = ((w - 20 - gap) / 2).to_i
            left_x = 10
            right_x = left_x + col_w + gap
            hdr_h = 26

            # Left panel: Opponent team (Sprite + Name + Level + Type1/Type2)
            Theme.draw_panel(bmp, left_x, top_y, col_w, panel_h)
            bmp.fill_rect(left_x + 3, top_y + 3, col_w - 6, hdr_h, c[:panel_hdr_bg])
            bmp.fill_rect(left_x + 3, top_y + 3 + hdr_h, col_w - 6, 1, c[:panel_inner])
            Theme.apply_font(bmp, 17, true)
            opp_title = (MultiZ::I18n.lang == :en) ? "Opponent: #{peer_name}" : "Rival: #{peer_name}"
            Theme.draw_shadow_text(bmp, left_x + 10, top_y + 6, col_w - 20, 20, opp_title, 0, c[:text_main], c[:text_shadow])

            row_y0 = top_y + hdr_h + 7
            row_h = 43
            6.times do |i|
              ry = row_y0 + i * row_h
              break if ry + row_h > top_y + panel_h - 4
              entry = opp_list[i]
              if entry
                bg = (i % 2 == 0) ? c[:panel_bg] : c[:row_alt]
                bmp.fill_rect(left_x + 6, ry, col_w - 12, row_h - 3, bg)
                bmp.fill_rect(left_x + 6, ry + row_h - 4, col_w - 12, 1, c[:panel_inner])

                # Real Pokemon sprite (36x36)
                Theme.draw_pokemon_icon(bmp, left_x + 8, ry + 1, 36, entry)

                sp_name = species_name(entry["species"], entry["name"])
                lv_str  = "#{level_prefix}#{entry['level'].to_i}"
                Theme.apply_font(bmp, 17, false)
                Theme.draw_shadow_text(bmp, left_x + 48, ry + 1, col_w - 106, 20, sp_name, 0, c[:text_main], c[:text_shadow])
                Theme.apply_font(bmp, 16, true)
                Theme.draw_shadow_text(bmp, left_x + col_w - 58, ry + 2, 48, 20, lv_str, 2, c[:text_muted], nil)

                # Type badges (1 or 2)
                t1, t2 = opp_types[i]
                if t1 && t1 >= 0
                  Theme.draw_type_badge(bmp, left_x + 48, ry + 20, t1, 44, 18)
                  if t2 && t2 >= 0 && t2 != t1
                    Theme.draw_type_badge(bmp, left_x + 96, ry + 20, t2, 44, 18)
                  end
                end
              else
                Theme.apply_font(bmp, 16, false)
                Theme.draw_shadow_text(bmp, left_x + 16, ry + 10, col_w - 32, 20, "-", 0, c[:text_muted], nil)
              end
            end

            # Right panel: Local team picker (Order Badge + Sprite + Name + Level + Type1/Type2)
            Theme.draw_panel(bmp, right_x, top_y, col_w, panel_h)
            bmp.fill_rect(right_x + 3, top_y + 3, col_w - 6, hdr_h, c[:panel_hdr_bg])
            bmp.fill_rect(right_x + 3, top_y + 3 + hdr_h, col_w - 6, 1, c[:panel_inner])
            Theme.apply_font(bmp, 17, true)
            pick_title = (MultiZ::I18n.lang == :en) ?
              "Pick Order (#{selected.length}/#{count})" :
              "Elige Orden (#{selected.length}/#{count})"
            Theme.draw_shadow_text(bmp, right_x + 10, top_y + 6, col_w - 20, 20, pick_title, 0, c[:pill_blue], c[:text_shadow])

            local_party_hashes.each_with_index do |entry, i|
              ry = row_y0 + i * row_h
              break if ry + row_h > top_y + panel_h - 4
              sel_pos = selected.index(i)
              focused = (i == cursor)

              if focused
                Theme.draw_pill(bmp, right_x + 6, ry, col_w - 12, row_h - 3, c[:sel_bg], c[:sel_border])
                bmp.fill_rect(right_x + 7, ry + 1, 4, row_h - 5, c[:cursor_accent])
              elsif !sel_pos.nil?
                Theme.draw_pill(bmp, right_x + 6, ry, col_w - 12, row_h - 3, c[:pill_green_bg], c[:pill_green])
              else
                bg = (i % 2 == 0) ? c[:panel_bg] : c[:row_alt]
                bmp.fill_rect(right_x + 6, ry, col_w - 12, row_h - 3, bg)
                bmp.fill_rect(right_x + 6, ry + row_h - 4, col_w - 12, 1, c[:panel_inner])
              end

              # Order badge (#1, #2, #3...)
              badge_x = right_x + 13
              badge_y = ry + 9
              if !sel_pos.nil?
                Theme.draw_pill(bmp, badge_x, badge_y, 24, 22, c[:pill_blue])
                Theme.apply_font(bmp, 15, true)
                Theme.draw_shadow_text(bmp, badge_x, badge_y + 1, 24, 20, "##{sel_pos + 1}", 1, c[:text_white], c[:text_wshadow])
              else
                Theme.draw_pill(bmp, badge_x, badge_y, 24, 22, c[:pill_muted], c[:panel_inner])
                Theme.apply_font(bmp, 14, false)
                Theme.draw_shadow_text(bmp, badge_x, badge_y + 2, 24, 18, "-", 1, c[:text_muted], nil)
              end

              # Real Pokemon sprite (36x36)
              Theme.draw_pokemon_icon(bmp, right_x + 39, ry + 1, 36, entry)

              sp_name = species_name(entry["species"], entry["name"])
              lv_str  = "#{level_prefix}#{entry['level'].to_i}"
              Theme.apply_font(bmp, 17, focused)
              Theme.draw_shadow_text(bmp, right_x + 77, ry + 1, col_w - 134, 20, sp_name, 0, c[:text_main], c[:text_shadow])
              Theme.apply_font(bmp, 16, true)
              Theme.draw_shadow_text(bmp, right_x + col_w - 58, ry + 2, 48, 20, lv_str, 2, c[:pill_blue], nil)

              # Type badges (1 or 2) + held item mark
              t1, t2 = local_types[i]
              if t1 && t1 >= 0
                Theme.draw_type_badge(bmp, right_x + 77, ry + 20, t1, 44, 18)
                if t2 && t2 >= 0 && t2 != t1
                  Theme.draw_type_badge(bmp, right_x + 125, ry + 20, t2, 44, 18)
                end
              end
              if entry["item"].to_i > 0
                Theme.apply_font(bmp, 15, true)
                Theme.draw_shadow_text(bmp, right_x + col_w - 22, ry + 20, 16, 18, "+", 1, c[:pill_amber], nil)
              end
            end
          end

          redraw.call
          Helpers.pump_frame

          while selected.length < count
            Helpers.pump_frame
            if session
              return nil unless session.poll
              # If peer already cancelled Team Preview, abort immediately instead of leaving user stuck
              peek_sel = session.peek(MultiZ::Protocol::Msg::TEAM_SELECTED)
              if peek_sel && peek_sel["cancelled"] == true
                session.pop(MultiZ::Protocol::Msg::TEAM_SELECTED)
                return nil
              end
            end
            if Helpers.input_triggered?(:B)
              Helpers.play_cancel_se
              if selected.empty?
                return nil
              else
                selected.pop
                redraw.call
              end
            elsif Helpers.input_repeated?(:DOWN)
              Helpers.play_cursor_se
              cursor = (cursor + 1) % local_party_hashes.length
              redraw.call
            elsif Helpers.input_repeated?(:UP)
              Helpers.play_cursor_se
              cursor = (cursor - 1 + local_party_hashes.length) % local_party_hashes.length
              redraw.call
            elsif Helpers.input_triggered?(:C)
              if selected.include?(cursor)
                Helpers.play_cancel_se
              else
                Helpers.play_decision_se
                selected << cursor
                redraw.call
              end
            end
            sleep(0.01) unless defined?(Graphics)
          end

          (selected.length == count && selected.uniq.length == count) ? selected : nil
        ensure
          Helpers.dispose_sprite_with_bitmap(sp)
          Helpers.dispose_safe(vp)
        end
      end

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

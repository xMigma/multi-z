#===============================================================================
# MultiZ/core/ui/helpers.rb
# Non-blocking UI primitives (classic Pokemon Essentials DS-style cards),
# interactive Rules table, Main Lobby layout, and battle TimerHUD.
# 100% compatible with Ruby 1.8.7 and Ruby 3.x.
#===============================================================================

module MultiZ
  module UI
    module Helpers
      extend self

      # Prompt user for text input using Essentials' pbEnterText when available.
      # Temporarily hides the Lobby backdrop so pbEnterText displays cleanly.
      def enter_text(prompt, initial = "", max_len = 64)
        bd = Backdrop.current
        was_vis = bd ? bd.visible : false
        bd.visible = false if bd
        begin
          if defined?(pbEnterText)
            res = pbEnterText(prompt.to_s, 0, max_len.to_i, initial.to_s)
            return res.nil? ? nil : res.to_s
          elsif defined?(Kernel) && Kernel.respond_to?(:pbEnterText)
            res = Kernel.pbEnterText(prompt.to_s, 0, max_len.to_i, initial.to_s)
            return res.nil? ? nil : res.to_s
          end
          initial.to_s
        ensure
          bd.visible = was_vis if bd && !bd.disposed?
        end
      end

      # Show a message box. Renders as a clean classic DS modal card when Graphics
      # are available; polls session every frame when connected.
      def show_message(text, session = nil)
        msg = text.to_s
        if can_use_canvas_ui?
          return show_card_message(msg, session)
        end
        if defined?(Kernel) && Kernel.respond_to?(:pbMessage)
          Kernel.pbMessage(msg)
        elsif defined?(pbMessage)
          pbMessage(msg)
        else
          MultiZ.log("UI message: #{msg}")
        end
        nil
      end

      # Ask a Yes/No confirmation. Renders as a clean classic DS modal with
      # side-by-side Yes / No buttons; polls session every frame when connected.
      def confirm?(text, session = nil)
        msg = text.to_s
        if can_use_canvas_ui?
          return show_card_confirm(msg, session)
        end
        if defined?(Kernel) && Kernel.respond_to?(:pbConfirmMessage)
          return !!Kernel.pbConfirmMessage(msg)
        elsif defined?(pbConfirmMessage)
          return !!pbConfirmMessage(msg)
        end
        false
      end

      # Display a command list with an optional title.
      # Returns selected index (0...commands.length), or -1 on B/Cancel or disconnect.
      def show_commands(title, commands, default_idx = 0, session = nil)
        return -1 unless commands.is_a?(Array) && !commands.empty?
        idx_init = default_idx.to_i
        idx_init = 0 if idx_init < 0 || idx_init >= commands.length

        if can_use_canvas_ui?
          return show_card_commands(title, commands, idx_init, session)
        end

        if defined?(Kernel) && Kernel.respond_to?(:pbMessage)
          return Kernel.pbMessage(title.to_s, commands, -1, nil, idx_init)
        elsif defined?(pbMessage)
          return pbMessage(title.to_s, commands, -1, nil, idx_init)
        end
        -1
      end

      # Main 2-column Lobby menu: Left = big action cards (title + subtitle),
      # Right = Player's active party preview + last IP/port info.
      def show_main_lobby(items, party_summary, trainer_name, last_endpoint, default_idx = 0)
        return -1 unless items.is_a?(Array) && !items.empty?
        unless can_use_canvas_ui?
          labels = items.map { |it| it[:title].to_s }
          return show_commands(MultiZ::I18n.t(:title_main, MultiZ::Version::MOD_VERSION), labels, default_idx)
        end

        bd = Backdrop.current
        if bd && !bd.disposed?
          bd.set_footer(
            (MultiZ::I18n.lang == :en) ?
              "[Up/Down] Move    [Z/Enter] Confirm    [X/Esc] Exit" :
              "[Arriba/Abajo] Mover    [Z/Enter] Aceptar    [X/Esc] Salir"
          )
        end

        vp = nil
        sp = nil
        idx = default_idx.to_i
        idx = 0 if idx < 0 || idx >= items.length

        begin
          w = Graphics.width
          h = Graphics.height
          vp = create_overlay_viewport(99995)
          sp = Sprite.new(vp)
          sp.bitmap = Bitmap.new(w, h)

          draw_main_lobby = proc do
            bmp = sp.bitmap
            bmp.clear
            c = Theme.colors
            top_y = Backdrop::HEADER_H + 10
            panel_h = h - Backdrop::HEADER_H - Backdrop::FOOTER_H - 20
            left_w = (w * 0.56).to_i
            right_x = 12 + left_w + 10
            right_w = w - right_x - 12

            # Left panel: Action cards
            Theme.draw_panel(bmp, 12, top_y, left_w, panel_h)
            card_count = items.length
            inner_pad = 10
            gap = 8
            card_h = ((panel_h - inner_pad * 2 - gap * (card_count - 1)) / card_count).to_i
            card_h = 56 if card_h > 56

            items.each_with_index do |it, i|
              cy = top_y + inner_pad + i * (card_h + gap)
              cx = 12 + inner_pad
              cw = left_w - inner_pad * 2
              selected = (i == idx)

              if selected
                Theme.draw_pill(bmp, cx, cy, cw, card_h, c[:sel_bg], c[:sel_border])
                bmp.fill_rect(cx + 1, cy + 1, 5, card_h - 2, c[:cursor_accent])
              else
                Theme.draw_pill(bmp, cx, cy, cw, card_h, c[:row_alt], c[:panel_inner])
              end

              Theme.apply_font(bmp, 20, selected)
              Theme.draw_shadow_text(bmp, cx + 14, cy + 6, cw - 22, 24, it[:title].to_s, 0, c[:text_main], c[:text_shadow])
              if it[:subtitle] && it[:subtitle].to_s != ""
                Theme.apply_font(bmp, 16, false)
                Theme.draw_shadow_text(bmp, cx + 14, cy + 31, cw - 22, 20, it[:subtitle].to_s, 0, c[:text_muted], nil)
              end
            end

            # Right panel: Player's active party preview
            Theme.draw_panel(bmp, right_x, top_y, right_w, panel_h)
            bmp.fill_rect(right_x + 3, top_y + 3, right_w - 6, 28, c[:panel_hdr_bg])
            bmp.fill_rect(right_x + 3, top_y + 31, right_w - 6, 1, c[:panel_inner])
            Theme.apply_font(bmp, 17, true)
            team_hdr = (MultiZ::I18n.lang == :en) ? "Your Party" : "Tu Equipo"
            Theme.draw_shadow_text(bmp, right_x + 10, top_y + 6, right_w - 20, 22, "#{team_hdr} (#{trainer_name})", 0, c[:text_main], c[:text_shadow])

            row_y = top_y + 37
            row_h = 36
            6.times do |slot|
              entry = party_summary[slot]
              ry = row_y + slot * row_h
              break if ry + row_h > top_y + panel_h - 26
              if entry
                bg = (slot % 2 == 0) ? c[:panel_bg] : c[:row_alt]
                bmp.fill_rect(right_x + 8, ry, right_w - 16, row_h - 4, bg)
                bmp.fill_rect(right_x + 8, ry + row_h - 5, right_w - 16, 1, c[:panel_inner])

                # Real mini Pokemon sprite (28x28)
                Theme.draw_pokemon_icon(bmp, right_x + 10, ry + 1, 28, entry)

                sp_name = TeamPreview.species_name(entry["species"], entry["name"])
                lv_str  = "#{TeamPreview.level_prefix}#{entry['level'].to_i}"
                Theme.apply_font(bmp, 17, false)
                Theme.draw_shadow_text(bmp, right_x + 40, ry + 1, right_w - 102, 22, sp_name, 0, c[:text_main], c[:text_shadow])
                Theme.apply_font(bmp, 16, true)
                Theme.draw_shadow_text(bmp, right_x + right_w - 64, ry + 2, 50, 22, lv_str, 2, c[:pill_blue], nil)

                # Mini HP bar
                hp_pct = entry["hp_pct"] ? entry["hp_pct"].to_f : 1.0
                hp_pct = 0.0 if hp_pct < 0.0
                hp_pct = 1.0 if hp_pct > 1.0
                bar_x = right_x + 40
                bar_y = ry + 23
                bar_w = right_w - 70
                bmp.fill_rect(bar_x, bar_y, bar_w, 5, c[:hp_track])
                fill_w = (bar_w * hp_pct).to_i
                hp_col = hp_pct > 0.5 ? c[:hp_green] : (hp_pct > 0.2 ? c[:hp_yellow] : c[:hp_red])
                bmp.fill_rect(bar_x, bar_y, fill_w, 5, hp_col) if fill_w > 0
                if entry["item"].to_i > 0
                  Theme.apply_font(bmp, 15, true)
                  Theme.draw_shadow_text(bmp, bar_x + bar_w + 4, ry + 18, 18, 18, "+", 0, c[:pill_amber], nil)
                end
              else
                Theme.apply_font(bmp, 16, false)
                Theme.draw_shadow_text(bmp, right_x + 14, ry + 7, right_w - 28, 20, "-", 0, c[:text_muted], nil)
              end
            end

            # Last IP/port hint at bottom of right panel
            if last_endpoint && last_endpoint.to_s != ""
              Theme.apply_font(bmp, 16, false)
              ep_lbl = (MultiZ::I18n.lang == :en) ? "IP: #{last_endpoint}" : "IP: #{last_endpoint}"
              Theme.draw_shadow_text(bmp, right_x + 10, top_y + panel_h - 24, right_w - 20, 20, ep_lbl, 0, c[:text_muted], nil)
            end
          end

          draw_main_lobby.call
          pump_frame

          loop do
            pump_frame
            if input_triggered?(:B)
              play_cancel_se
              return -1
            elsif input_triggered?(:C)
              play_decision_se
              return idx
            elsif input_repeated?(:DOWN)
              play_cursor_se
              idx = (idx + 1) % items.length
              draw_main_lobby.call
            elsif input_repeated?(:UP)
              play_cursor_se
              idx = (idx - 1 + items.length) % items.length
              draw_main_lobby.call
            end
            sleep(0.01) unless defined?(Graphics)
          end
        ensure
          dispose_sprite_with_bitmap(sp)
          dispose_safe(vp)
        end
      end

      # Live LAN Room Browser for Guest: scans local Wi-Fi/LAN rooms in real time
      # (zero IP typing!), plus 1-click Last IP and Manual IP options.
      # Returns { :action => :connect, :ip => ..., :port => ... },
      #         { :action => :manual }, or nil on cancel.
      def show_join_browser(scanner, last_ip, last_port)
        es = (MultiZ::I18n.lang == :es)
        has_last = !last_ip.nil? && last_ip.to_s.strip != "" && last_port.to_i > 0

        unless can_use_canvas_ui?
          cmds = []
          cmds << (es ? "Conectar a última IP (#{last_ip}:#{last_port})" : "Connect to last IP (#{last_ip}:#{last_port})") if has_last
          cmds << (es ? "Escribir IP manualmente..." : "Enter IP manually...")
          ch = show_commands(es ? "Unirse a sala" : "Join Room", cmds, 0)
          return nil if ch < 0
          return { :action => :connect, :ip => last_ip.to_s, :port => last_port.to_i } if has_last && ch == 0
          return { :action => :manual }
        end

        bd = Backdrop.current
        if bd && !bd.disposed?
          bd.set_footer(
            es ?
              "[Arriba/Abajo] Mover    [Z/Enter] Conectar    [X/Esc] Volver" :
              "[Up/Down] Move    [Z/Enter] Connect    [X/Esc] Back"
          )
        end

        vp = nil
        sp = nil
        idx = 0
        last_phase = -1
        start_time = MultiZ.now

        build_entries = proc do
          list = []
          rooms = scanner ? scanner.rooms : []
          rooms.each do |r|
            list << {
              :kind    => :lan,
              :badge   => "LAN",
              :title   => "#{r[:trainer]}  -  #{r[:game_name]}",
              :sub     => "#{r[:ip]}:#{r[:port]}",
              :ip      => r[:ip],
              :port    => r[:port]
            }
          end
          if has_last
            list << {
              :kind  => :last,
              :badge => es ? "ULT" : "LAST",
              :title => es ? "Conectar a última IP" : "Connect to last IP",
              :sub   => "#{last_ip}:#{last_port}",
              :ip    => last_ip.to_s,
              :port  => last_port.to_i
            }
          end
          list << {
            :kind  => :manual,
            :badge => "IP",
            :title => es ? "Escribir IP manualmente..." : "Enter IP manually...",
            :sub   => es ? "Para Tailscale, Radmin o IP directa" : "For Tailscale, Radmin, or direct IP"
          }
          list
        end

        begin
          w = Graphics.width
          h = Graphics.height
          vp = create_overlay_viewport(99995)
          sp = Sprite.new(vp)
          sp.bitmap = Bitmap.new(w, h)

          entries = build_entries.call
          top_y = Backdrop::HEADER_H + 10
          panel_h = h - Backdrop::HEADER_H - Backdrop::FOOTER_H - 20
          panel_w = w - 24
          hdr_h = 30

          redraw = proc do |phase|
            idx = 0 if idx < 0
            idx = entries.length - 1 if idx >= entries.length
            bmp = sp.bitmap
            bmp.clear
            c = Theme.colors
            Theme.draw_panel(bmp, 12, top_y, panel_w, panel_h)

            # Header bar with live scanning dots
            bmp.fill_rect(15, top_y + 3, panel_w - 6, hdr_h, c[:panel_hdr_bg])
            bmp.fill_rect(15, top_y + 3 + hdr_h, panel_w - 6, 1, c[:panel_inner])
            Theme.apply_font(bmp, 18, true)
            hdr_txt = es ? "Unirse a sala (Red local LAN)" : "Join Room (Local LAN)"
            Theme.draw_shadow_text(bmp, 24, top_y + 6, 280, 24, hdr_txt, 0, c[:text_main], c[:text_shadow])

            dots = "." * ((phase % 3) + 1)
            scan_txt = if scanner && scanner.active?
                         es ? "Buscando#{dots}" : "Scanning#{dots}"
                       else
                         es ? "Solo IP manual" : "Manual IP only"
                       end
            Theme.apply_font(bmp, 16, false)
            Theme.draw_shadow_text(bmp, panel_w - 138, top_y + 8, 134, 20, scan_txt, 2, c[:pill_blue], nil)

            y0 = top_y + hdr_h + 10
            lan_count = entries.select { |e| e[:kind] == :lan }.length

            if lan_count == 0
              # Subtle info banner explaining LAN auto-discovery while still showing quick actions
              Theme.draw_pill(bmp, 22, y0, panel_w - 20, 34, c[:row_alt], c[:panel_inner])
              Theme.apply_font(bmp, 16, false)
              empty_txt = es ?
                "No se detectan salas en esta Wi-Fi aún. Si tu amigo crea sala aparecerá aquí." :
                "No LAN rooms found yet. When a friend hosts on this Wi-Fi it appears here."
              Theme.draw_shadow_text(bmp, 30, y0 + 7, panel_w - 36, 22, empty_txt, 1, c[:text_muted], nil)
              y0 += 42
            end

            row_h = 46
            entries.each_with_index do |entry, i|
              ry = y0 + i * (row_h + 6)
              break if ry + row_h > top_y + panel_h - 8
              rx = 22
              rw = panel_w - 20
              sel = (i == idx)

              if sel
                Theme.draw_pill(bmp, rx, ry, rw, row_h, c[:sel_bg], c[:sel_border])
                bmp.fill_rect(rx + 1, ry + 1, 5, row_h - 2, c[:cursor_accent])
              else
                Theme.draw_pill(bmp, rx, ry, rw, row_h, c[:row_alt], c[:panel_inner])
              end

              # Badge pill
              b_col = case entry[:kind]
                      when :lan  then c[:pill_green]
                      when :last then c[:pill_blue]
                      else c[:footer_bg]
                      end
              Theme.draw_pill(bmp, rx + 12, ry + 10, 48, 24, b_col)
              Theme.apply_font(bmp, 15, true)
              Theme.draw_shadow_text(bmp, rx + 12, ry + 12, 48, 20, entry[:badge], 1, c[:text_white], c[:text_wshadow])

              Theme.apply_font(bmp, 18, sel)
              Theme.draw_shadow_text(bmp, rx + 70, ry + 4, rw - 82, 22, entry[:title].to_s, 0, c[:text_main], c[:text_shadow])
              Theme.apply_font(bmp, 16, false)
              Theme.draw_shadow_text(bmp, rx + 70, ry + 24, rw - 82, 20, entry[:sub].to_s, 0, c[:text_muted], nil)
            end
          end

          redraw.call(0)
          pump_frame

          loop do
            pump_frame
            changed = scanner ? scanner.poll : false
            if changed
              had_lan = entries.any? { |e| e[:kind] == :lan }
              entries = build_entries.call
              now_has_lan = entries.any? { |e| e[:kind] == :lan }
              # Auto-focus the newly discovered LAN room so 1 press connects immediately!
              idx = 0 if !had_lan && now_has_lan
              redraw.call(last_phase < 0 ? 0 : last_phase)
            end

            phase = ((MultiZ.now - start_time) * 2.0).to_i % 3
            if phase != last_phase
              last_phase = phase
              redraw.call(phase)
            end

            if input_triggered?(:B)
              play_cancel_se
              return nil
            elsif input_repeated?(:DOWN)
              play_cursor_se
              idx = (idx + 1) % entries.length
              redraw.call(last_phase)
            elsif input_repeated?(:UP)
              play_cursor_se
              idx = (idx - 1 + entries.length) % entries.length
              redraw.call(last_phase)
            elsif input_triggered?(:C)
              play_decision_se
              chosen = entries[idx]
              return nil unless chosen
              if chosen[:kind] == :manual
                return { :action => :manual }
              else
                return { :action => :connect, :ip => chosen[:ip], :port => chosen[:port] }
              end
            end

            sleep(0.01) unless defined?(Graphics)
          end
        ensure
          dispose_sprite_with_bitmap(sp)
          dispose_safe(vp)
        end
      end

      # Classic Pokemon Options-style Rules Table for Host.
      # Rows: Array of { :label => String, :value => String, :kind => :toggle|:start|:disconnect, :on => true/false/nil, :prev => proc, :next => proc }
      # Returns :start, :disconnect, or nil on disconnect.
      def show_rules_table(rows, session = nil)
        unless can_use_canvas_ui?
          cmds = rows.map { |r| r[:kind] == :toggle ? "#{r[:label]}: #{r[:value]}" : r[:label] }
          return show_commands(MultiZ::I18n.t(:rules_title), cmds, 0, session)
        end

        bd = Backdrop.current
        if bd && !bd.disposed?
          bd.set_footer(
            (MultiZ::I18n.lang == :en) ?
              "[Up/Down] Move    [Left/Right/Z] Change    [X/Esc] Disconnect" :
              "[Arriba/Abajo] Mover    [Izq/Der/Z] Cambiar    [X/Esc] Desconectar"
          )
        end

        vp = nil
        sp = nil
        idx = 0
        top_row = 0

        begin
          w = Graphics.width
          h = Graphics.height
          vp = create_overlay_viewport(99995)
          sp = Sprite.new(vp)
          sp.bitmap = Bitmap.new(w, h)

          top_y = Backdrop::HEADER_H + 8
          panel_h = h - Backdrop::HEADER_H - Backdrop::FOOTER_H - 16
          panel_w = w - 24
          hdr_h = 26
          row_h = 26
          visible_rows = ((panel_h - hdr_h - 10) / row_h).to_i
          visible_rows = 1 if visible_rows < 1

          redraw = proc do
            if idx < top_row
              top_row = idx
            elsif idx >= top_row + visible_rows
              top_row = idx - visible_rows + 1
            end

            bmp = sp.bitmap
            bmp.clear
            c = Theme.colors
            Theme.draw_panel(bmp, 12, top_y, panel_w, panel_h)

            # Panel title bar
            bmp.fill_rect(15, top_y + 3, panel_w - 6, hdr_h, c[:panel_hdr_bg])
            bmp.fill_rect(15, top_y + 3 + hdr_h, panel_w - 6, 1, c[:panel_inner])
            Theme.apply_font(bmp, 17, true)
            Theme.draw_shadow_text(bmp, 24, top_y + 7, panel_w - 30, 22, MultiZ::I18n.t(:rules_title), 0, c[:text_main], c[:text_shadow])

            y0 = top_y + hdr_h + 9
            0.upto(visible_rows - 1) do |vi|
              ri = top_row + vi
              break if ri >= rows.length
              row = rows[ri]
              ry = y0 + vi * row_h
              rx = 20
              rw = panel_w - 16
              sel = (ri == idx)

              if row[:kind] == :start
                bg = sel ? c[:pill_green] : c[:pill_green_bg]
                fg = sel ? c[:text_white] : c[:pill_green]
                sh = sel ? c[:text_wshadow] : nil
                Theme.draw_pill(bmp, rx, ry + 1, rw, row_h - 2, bg, c[:pill_green])
                Theme.apply_font(bmp, 18, true)
                Theme.draw_shadow_text(bmp, rx, ry + 2, rw, 22, row[:label].to_s, 1, fg, sh)
              elsif row[:kind] == :disconnect
                bg = sel ? c[:sel_bg] : c[:panel_bg]
                bdr = sel ? c[:pill_red] : c[:panel_inner]
                Theme.draw_pill(bmp, rx, ry + 1, rw, row_h - 2, bg, bdr)
                Theme.apply_font(bmp, 17, sel)
                Theme.draw_shadow_text(bmp, rx, ry + 2, rw, 22, row[:label].to_s, 1, c[:pill_red], nil)
              else
                if sel
                  Theme.draw_pill(bmp, rx, ry + 1, rw, row_h - 2, c[:sel_bg], c[:sel_border])
                  bmp.fill_rect(rx + 1, ry + 2, 4, row_h - 4, c[:cursor_accent])
                elsif vi % 2 == 1
                  bmp.fill_rect(rx, ry + 1, rw, row_h - 2, c[:row_alt])
                end

                Theme.apply_font(bmp, 18, sel)
                Theme.draw_shadow_text(bmp, rx + 12, ry + 2, (rw * 0.52).to_i, 22, row[:label].to_s, 0, c[:text_main], c[:text_shadow])

                val_str = row[:value_fn] ? row[:value_fn].call.to_s : row[:value].to_s
                pill_w = 192
                pill_x = rx + rw - pill_w - 8
                val_on = row[:on_fn] ? row[:on_fn].call : row[:on]
                p_bg = if val_on == true
                         c[:pill_green_bg]
                       elsif val_on == false
                         c[:pill_muted]
                       else
                         c[:panel_bg]
                       end
                p_bdr = sel ? c[:sel_border] : c[:panel_inner]
                Theme.draw_pill(bmp, pill_x, ry + 2, pill_w, row_h - 4, p_bg, p_bdr)
                display_val = sel ? "< #{val_str} >" : val_str
                val_fg = (val_on == true) ? c[:pill_green] : c[:text_main]
                Theme.apply_font(bmp, 17, sel)
                Theme.draw_shadow_text(bmp, pill_x + 4, ry + 2, pill_w - 8, 22, display_val, 1, val_fg, nil)
              end
            end

            # Simple scroll indicators if more rows exist
            if top_row > 0
              Theme.apply_font(bmp, 14, true)
              Theme.draw_shadow_text(bmp, panel_w - 22, top_y + 7, 20, 18, "^", 1, c[:pill_blue], nil)
            end
            if top_row + visible_rows < rows.length
              Theme.apply_font(bmp, 14, true)
              Theme.draw_shadow_text(bmp, panel_w - 22, top_y + panel_h - 20, 20, 18, "v", 1, c[:pill_blue], nil)
            end
          end

          redraw.call
          pump_frame

          loop do
            pump_frame
            if session && !session.poll
              return :disconnected
            end
            if input_triggered?(:B)
              play_cancel_se
              return :disconnect
            elsif input_repeated?(:DOWN)
              play_cursor_se
              idx = (idx + 1) % rows.length
              redraw.call
            elsif input_repeated?(:UP)
              play_cursor_se
              idx = (idx - 1 + rows.length) % rows.length
              redraw.call
            elsif input_repeated?(:RIGHT)
              row = rows[idx]
              if row[:kind] == :toggle && row[:next]
                play_cursor_se
                row[:next].call
                redraw.call
              end
            elsif input_repeated?(:LEFT)
              row = rows[idx]
              if row[:kind] == :toggle
                play_cursor_se
                if row[:prev]
                  row[:prev].call
                elsif row[:next]
                  row[:next].call
                end
                redraw.call
              end
            elsif input_triggered?(:C)
              row = rows[idx]
              if row[:kind] == :start
                play_decision_se
                return :start
              elsif row[:kind] == :disconnect
                play_cancel_se
                return :disconnect
              elsif row[:next]
                play_cursor_se
                row[:next].call
                redraw.call
              end
            end
            sleep(0.01) unless defined?(Graphics)
          end
        ensure
          dispose_sprite_with_bitmap(sp)
          dispose_safe(vp)
        end
      end

      # Non-blocking wait screen with Graphics.update / Input.update every frame.
      # Yields elapsed seconds to the block; exits and returns the block's first
      # non-nil result, :cancelled on Input::B, or :timeout when timeout_sec elapses.
      def wait_loop(message, timeout_sec = nil, cancellable = true)
        start_time = MultiZ.now
        use_card = can_use_canvas_ui?
        vp = nil
        sp = nil
        msgwindow = nil
        last_phase = -1

        begin
          if use_card
            w = Graphics.width
            h = Graphics.height
            vp = create_overlay_viewport(99998)
            sp = Sprite.new(vp)
            sp.bitmap = Bitmap.new(w, h)
            draw_wait_card(sp.bitmap, message.to_s, 0, cancellable)
          elsif can_use_message_window?
            vp = create_overlay_viewport(99998)
            msgwindow = create_instant_message_window(message.to_s, vp)
          end

          loop do
            pump_frame(msgwindow)

            if cancellable && input_triggered?(:B)
              play_cancel_se
              return :cancelled
            end

            elapsed = MultiZ.now - start_time
            if use_card && sp && sp.bitmap
              phase = (elapsed * 3.0).to_i % 3
              if phase != last_phase
                last_phase = phase
                draw_wait_card(sp.bitmap, message.to_s, phase, cancellable)
              end
            end

            if timeout_sec && elapsed >= timeout_sec
              return :timeout
            end

            if block_given?
              res = yield(elapsed)
              return res unless res.nil?
            end

            sleep(0.01) unless defined?(Graphics)
          end
        ensure
          dispose_sprite_with_bitmap(sp)
          dispose_message_window(msgwindow)
          dispose_safe(vp)
        end
      end

      def play_decision_se
        if defined?(pbPlayDecisionSE)
          pbPlayDecisionSE
        elsif defined?(Kernel) && Kernel.respond_to?(:pbPlayDecisionSE)
          Kernel.pbPlayDecisionSE
        end
      rescue Exception
      end

      def play_cancel_se
        if defined?(pbPlayCancelSE)
          pbPlayCancelSE
        elsif defined?(Kernel) && Kernel.respond_to?(:pbPlayCancelSE)
          Kernel.pbPlayCancelSE
        end
      rescue Exception
      end

      def play_cursor_se
        if defined?(pbPlayCursorSE)
          pbPlayCursorSE
        elsif defined?(Kernel) && Kernel.respond_to?(:pbPlayCursorSE)
          Kernel.pbPlayCursorSE
        end
      rescue Exception
      end

      def can_use_canvas_ui?
        defined?(Graphics) && defined?(Input) && defined?(Viewport) &&
          defined?(Sprite) && defined?(Bitmap) && defined?(Color)
      end

      def can_use_message_window?
        defined?(Graphics) && defined?(Input) &&
          ((defined?(Kernel) && Kernel.respond_to?(:pbCreateMessageWindow)) || defined?(Window_AdvancedTextPokemon))
      end

      def can_use_custom_windows?
        can_use_message_window? && defined?(Window_CommandPokemon)
      end

      def create_overlay_viewport(z = 99998)
        return nil unless defined?(Viewport) && defined?(Graphics)
        vp = Viewport.new(0, 0, Graphics.width, Graphics.height)
        vp.z = z
        vp
      end

      def create_instant_message_window(text, viewport = nil)
        msgwindow = nil
        if defined?(Kernel) && Kernel.respond_to?(:pbCreateMessageWindow)
          msgwindow = Kernel.pbCreateMessageWindow(viewport)
        elsif defined?(Window_AdvancedTextPokemon)
          msgwindow = Window_AdvancedTextPokemon.new("")
          msgwindow.viewport = viewport if viewport
          msgwindow.x = 0
          msgwindow.width = Graphics.width
          msgwindow.height = 96
          msgwindow.y = Graphics.height - msgwindow.height
        end
        if msgwindow
          msgwindow.letterbyletter = false if msgwindow.respond_to?(:letterbyletter=)
          msgwindow.text = text.to_s
          if msgwindow.respond_to?(:resizeHeightToFit) && defined?(Graphics)
            msgwindow.resizeHeightToFit(text.to_s, Graphics.width)
            max_h = (Graphics.height / 2).to_i
            msgwindow.height = max_h if msgwindow.height > max_h
            msgwindow.height = 96 if msgwindow.height < 96
            msgwindow.y = Graphics.height - msgwindow.height
          end
        end
        msgwindow
      end

      def dispose_message_window(msgwindow)
        return unless msgwindow
        if defined?(Kernel) && Kernel.respond_to?(:pbDisposeMessageWindow)
          Kernel.pbDisposeMessageWindow(msgwindow)
        else
          dispose_safe(msgwindow)
        end
      rescue Exception
        dispose_safe(msgwindow)
      end

      def dispose_sprite_with_bitmap(sp)
        return unless sp
        begin
          sp.bitmap.dispose if sp.respond_to?(:bitmap) && sp.bitmap && !sp.bitmap.disposed?
        rescue Exception
        end
        dispose_safe(sp)
      end

      def dispose_safe(obj)
        return unless obj
        if obj.respond_to?(:disposed?)
          obj.dispose unless obj.disposed?
        elsif obj.respond_to?(:dispose)
          obj.dispose
        end
      rescue Exception
      end

      def pump_frame(*windows)
        Graphics.update if defined?(Graphics)
        Input.update if defined?(Input)
        windows.each do |w|
          next unless w
          next if w.respond_to?(:disposed?) && w.disposed?
          w.update if w.respond_to?(:update)
        end
      end

      def input_triggered?(key_sym)
        return false unless defined?(Input) && Input.const_defined?(key_sym)
        Input.trigger?(Input.const_get(key_sym))
      rescue Exception
        false
      end

      def input_repeated?(key_sym)
        return false unless defined?(Input) && Input.const_defined?(key_sym)
        if Input.respond_to?(:repeat?)
          Input.repeat?(Input.const_get(key_sym))
        else
          Input.trigger?(Input.const_get(key_sym))
        end
      rescue Exception
        false
      end

      private

      def draw_wait_card(bmp, message, phase, cancellable)
        bmp.clear
        c = Theme.colors
        w = bmp.width
        h = bmp.height
        bmp.fill_rect(0, 0, w, h, c[:dim_overlay]) unless Backdrop.active?

        Theme.apply_font(bmp, 18, false)
        card_w = [w - 56, 430].min
        lines = Theme.wrap_text(bmp, message, card_w - 40)
        line_h = 24
        card_h = 56 + lines.length * line_h + 26
        card_h = 128 if card_h < 128
        card_h = h - 80 if card_h > h - 80
        cx = ((w - card_w) / 2).to_i
        cy = ((h - card_h) / 2).to_i

        Theme.draw_panel(bmp, cx, cy, card_w, card_h)

        # Animated 3-dot indicator
        dot_y = cy + 20
        dot_cx = cx + (card_w / 2).to_i
        3.times do |i|
          dx = dot_cx - 22 + i * 18
          col = (i == phase) ? c[:pill_blue] : c[:panel_inner]
          bmp.fill_rect(dx, dot_y, 8, 8, col)
        end

        y = cy + 42
        lines.each do |ln|
          Theme.draw_shadow_text(bmp, cx + 20, y, card_w - 40, line_h, ln, 1, c[:text_main], c[:text_shadow])
          y += line_h
        end

        if cancellable
          hint = (MultiZ::I18n.lang == :en) ? "[X / Esc] Cancel" : "[X / Esc] Cancelar"
          Theme.apply_font(bmp, 15, false)
          Theme.draw_shadow_text(bmp, cx + 20, cy + card_h - 28, card_w - 40, 20, hint, 1, c[:text_muted], nil)
        end
      end

      def show_card_message(text, session)
        vp = nil
        sp = nil
        begin
          w = Graphics.width
          h = Graphics.height
          vp = create_overlay_viewport(99998)
          sp = Sprite.new(vp)
          sp.bitmap = Bitmap.new(w, h)
          bmp = sp.bitmap
          c = Theme.colors
          bmp.fill_rect(0, 0, w, h, c[:dim_overlay])

          Theme.apply_font(bmp, 18, false)
          card_w = [w - 56, 430].min
          lines = Theme.wrap_text(bmp, text, card_w - 40)
          line_h = 24
          card_h = 28 + lines.length * line_h + 46
          card_h = 120 if card_h < 120
          card_h = h - 76 if card_h > h - 76
          cx = ((w - card_w) / 2).to_i
          cy = ((h - card_h) / 2).to_i

          Theme.draw_panel(bmp, cx, cy, card_w, card_h)
          y = cy + 18
          lines.each do |ln|
            Theme.draw_shadow_text(bmp, cx + 20, y, card_w - 40, line_h, ln, 1, c[:text_main], c[:text_shadow])
            y += line_h
          end

          ok_lbl = (MultiZ::I18n.lang == :en) ? "OK" : "Aceptar"
          btn_w = 110
          btn_h = 28
          bx = cx + ((card_w - btn_w) / 2).to_i
          by = cy + card_h - btn_h - 14
          Theme.draw_pill(bmp, bx, by, btn_w, btn_h, c[:pill_blue], c[:header_lo])
          Theme.apply_font(bmp, 17, true)
          Theme.draw_shadow_text(bmp, bx, by + 3, btn_w, 22, ok_lbl, 1, c[:text_white], c[:text_wshadow])

          pump_frame
          loop do
            pump_frame
            if session && !session.poll
              break
            end
            if input_triggered?(:C) || input_triggered?(:B)
              play_decision_se
              break
            end
            sleep(0.01) unless defined?(Graphics)
          end
        ensure
          dispose_sprite_with_bitmap(sp)
          dispose_safe(vp)
        end
        nil
      end

      def show_card_confirm(text, session)
        vp = nil
        sp = nil
        sel = 0 # 0 = Yes, 1 = No
        begin
          w = Graphics.width
          h = Graphics.height
          vp = create_overlay_viewport(99998)
          sp = Sprite.new(vp)
          sp.bitmap = Bitmap.new(w, h)

          yes_lbl = MultiZ::I18n.t(:val_yes)
          no_lbl  = MultiZ::I18n.t(:val_no)

          redraw = proc do
            bmp = sp.bitmap
            bmp.clear
            c = Theme.colors
            bmp.fill_rect(0, 0, w, h, c[:dim_overlay])

            Theme.apply_font(bmp, 18, false)
            card_w = [w - 56, 440].min
            lines = Theme.wrap_text(bmp, text, card_w - 40)
            line_h = 23
            card_h = 26 + lines.length * line_h + 52
            card_h = 132 if card_h < 132
            card_h = h - 72 if card_h > h - 72
            cx = ((w - card_w) / 2).to_i
            cy = ((h - card_h) / 2).to_i

            Theme.draw_panel(bmp, cx, cy, card_w, card_h)
            y = cy + 16
            lines.each do |ln|
              Theme.draw_shadow_text(bmp, cx + 20, y, card_w - 40, line_h, ln, 1, c[:text_main], c[:text_shadow])
              y += line_h
            end

            btn_w = 118
            btn_h = 30
            gap = 18
            total_bw = btn_w * 2 + gap
            bx0 = cx + ((card_w - total_bw) / 2).to_i
            by  = cy + card_h - btn_h - 14

            [[yes_lbl, 0], [no_lbl, 1]].each do |lbl, bi|
              bx = bx0 + bi * (btn_w + gap)
              active = (sel == bi)
              if active
                bg = (bi == 0) ? c[:pill_blue] : c[:pill_red]
                Theme.draw_pill(bmp, bx, by, btn_w, btn_h, bg, c[:header_lo])
                Theme.apply_font(bmp, 17, true)
                Theme.draw_shadow_text(bmp, bx, by + 4, btn_w, 22, lbl, 1, c[:text_white], c[:text_wshadow])
              else
                Theme.draw_pill(bmp, bx, by, btn_w, btn_h, c[:row_alt], c[:panel_inner])
                Theme.apply_font(bmp, 17, false)
                Theme.draw_shadow_text(bmp, bx, by + 4, btn_w, 22, lbl, 1, c[:text_main], nil)
              end
            end
          end

          redraw.call
          pump_frame
          loop do
            pump_frame
            if session && !session.poll
              return false
            end
            if input_triggered?(:B)
              play_cancel_se
              return false
            elsif input_triggered?(:C)
              play_decision_se
              return (sel == 0)
            elsif input_repeated?(:LEFT) || input_repeated?(:RIGHT) || input_repeated?(:UP) || input_repeated?(:DOWN)
              play_cursor_se
              sel = (sel == 0) ? 1 : 0
              redraw.call
            end
            sleep(0.01) unless defined?(Graphics)
          end
        ensure
          dispose_sprite_with_bitmap(sp)
          dispose_safe(vp)
        end
      end

      def show_card_commands(title, commands, default_idx, session)
        vp = nil
        sp = nil
        idx = default_idx
        top_row = 0
        begin
          w = Graphics.width
          h = Graphics.height
          vp = create_overlay_viewport(99998)
          sp = Sprite.new(vp)
          sp.bitmap = Bitmap.new(w, h)

          redraw = proc do
            bmp = sp.bitmap
            bmp.clear
            c = Theme.colors
            bmp.fill_rect(0, 0, w, h, c[:dim_overlay]) unless Backdrop.active?

            card_w = [w - 64, 410].min
            row_h = 32
            max_vis = 7
            vis = [commands.length, max_vis].min
            if idx < top_row
              top_row = idx
            elsif idx >= top_row + vis
              top_row = idx - vis + 1
            end

            hdr_h = (title && title.to_s != "") ? 32 : 0
            card_h = hdr_h + 18 + vis * row_h
            cx = ((w - card_w) / 2).to_i
            cy = ((h - card_h) / 2).to_i

            Theme.draw_panel(bmp, cx, cy, card_w, card_h)
            if hdr_h > 0
              bmp.fill_rect(cx + 3, cy + 3, card_w - 6, hdr_h - 3, c[:panel_hdr_bg])
              bmp.fill_rect(cx + 3, cy + hdr_h, card_w - 6, 1, c[:panel_inner])
              Theme.apply_font(bmp, 17, true)
              Theme.draw_shadow_text(bmp, cx + 14, cy + 6, card_w - 28, 22, title.to_s, 0, c[:text_main], c[:text_shadow])
            end

            y0 = cy + hdr_h + 9
            0.upto(vis - 1) do |vi|
              ci = top_row + vi
              break if ci >= commands.length
              ry = y0 + vi * row_h
              sel = (ci == idx)
              if sel
                Theme.draw_pill(bmp, cx + 10, ry, card_w - 20, row_h - 4, c[:sel_bg], c[:sel_border])
                bmp.fill_rect(cx + 11, ry + 1, 4, row_h - 6, c[:cursor_accent])
              elsif vi % 2 == 1
                bmp.fill_rect(cx + 10, ry, card_w - 20, row_h - 4, c[:row_alt])
              end
              Theme.apply_font(bmp, 17, sel)
              Theme.draw_shadow_text(bmp, cx + 22, ry + 4, card_w - 38, 22, commands[ci].to_s, 0, c[:text_main], c[:text_shadow])
            end
          end

          redraw.call
          pump_frame
          loop do
            pump_frame
            if session && !session.poll
              return -1
            end
            if input_triggered?(:B)
              play_cancel_se
              return -1
            elsif input_triggered?(:C)
              play_decision_se
              return idx
            elsif input_repeated?(:DOWN)
              play_cursor_se
              idx = (idx + 1) % commands.length
              redraw.call
            elsif input_repeated?(:UP)
              play_cursor_se
              idx = (idx - 1 + commands.length) % commands.length
              redraw.call
            end
            sleep(0.01) unless defined?(Graphics)
          end
        ensure
          dispose_sprite_with_bitmap(sp)
          dispose_safe(vp)
        end
      end

      #-------------------------------------------------------------------------
      # Clean top-right countdown pill used during battle turns.
      # Turns amber at <= 15s and red at <= 5s.
      #-------------------------------------------------------------------------
      class TimerHUD
        attr_reader :last_seconds, :text

        def initialize(viewport = nil)
          @disposed = false
          @visible = true
          @last_seconds = nil
          @text = ""
          @owns_viewport = false
          @viewport = viewport
          @sprite = nil

          if defined?(Graphics) && defined?(Sprite) && defined?(Bitmap)
            if @viewport.nil? && defined?(Viewport)
              @viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
              @viewport.z = 999999
              @owns_viewport = true
            end
            @sprite = Sprite.new(@viewport)
            @sprite.z = 999999
            @sprite.bitmap = Bitmap.new(128, 30)
            @sprite.x = Graphics.width - 134
            @sprite.y = 6
            @sprite.visible = false
          end
        end

        def update(seconds_remaining = nil)
          return if @disposed
          if !seconds_remaining.nil?
            sec = seconds_remaining.to_f.ceil
            sec = 0 if sec < 0
            if sec != @last_seconds
              @last_seconds = sec
              @text = MultiZ::I18n.t(:timer_remaining, sec)
              redraw!
            end
          end
        end

        def set_seconds(sec)
          update(sec)
        end

        def seconds=(sec)
          update(sec)
        end

        def visible
          @visible
        end

        def visible=(val)
          @visible = !!val
          return if @disposed
          @sprite.visible = @visible && !@last_seconds.nil? if @sprite && !@sprite.disposed?
        end

        def disposed?
          @disposed
        end

        def dispose
          return if @disposed
          @disposed = true
          Helpers.dispose_sprite_with_bitmap(@sprite)
          Helpers.dispose_safe(@viewport) if @owns_viewport
          @sprite = nil
          @viewport = nil
        end

        private

        def redraw!
          return unless @sprite && !@sprite.disposed? && @sprite.bitmap
          bmp = @sprite.bitmap
          bmp.clear
          if defined?(Color)
            c = Theme.colors
            sec = @last_seconds.to_i
            bdr = sec <= 5 ? c[:pill_red] : (sec <= 15 ? c[:pill_amber] : c[:pill_blue])
            Theme.draw_pill(bmp, 0, 0, bmp.width, bmp.height, c[:panel_bg], bdr)
            bmp.fill_rect(1, 1, 5, bmp.height - 2, bdr)
            Theme.apply_font(bmp, 17, true)
            fg = sec <= 5 ? c[:pill_red] : c[:text_main]
            Theme.draw_shadow_text(bmp, 8, 4, bmp.width - 12, 22, @text, 1, fg, c[:text_shadow])
          else
            bmp.draw_text(4, 2, bmp.width - 8, bmp.height - 4, @text, 1)
          end
          @sprite.visible = @visible
        end
      end
    end

    TimerHUD = Helpers::TimerHUD
  end
end

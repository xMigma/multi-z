#===============================================================================
# MultiZ/core/ui/theme.rb
# Classic, game-agnostic Pokemon DS / Pokemon Essentials UI theme & backdrop.
# Pure Viewport + Sprite + Bitmap drawing (zero external image assets needed).
# 100% compatible with Ruby 1.8.7 and Ruby 3.x.
#===============================================================================

module MultiZ
  module UI
    module Theme
      def self.colors
        return @colors if @colors
        @colors = {
          :bg_top        => Color.new(232, 240, 248),
          :bg_bottom     => Color.new(208, 222, 238),
          :bg_stripe     => Color.new(238, 244, 251),
          :header_bg     => Color.new(52, 96, 158),
          :header_hi     => Color.new(86, 132, 198),
          :header_lo     => Color.new(33, 64, 110),
          :footer_bg     => Color.new(58, 78, 107),
          :footer_top    => Color.new(40, 56, 80),
          :panel_bg      => Color.new(248, 250, 253),
          :panel_border  => Color.new(74, 93, 117),
          :panel_inner   => Color.new(214, 224, 236),
          :panel_shadow  => Color.new(178, 194, 214),
          :panel_hdr_bg  => Color.new(232, 240, 249),
          :row_alt       => Color.new(240, 245, 251),
          :sel_bg        => Color.new(219, 234, 252),
          :sel_border    => Color.new(52, 96, 158),
          :cursor_accent => Color.new(214, 72, 72),
          :text_main     => Color.new(38, 50, 68),
          :text_shadow   => Color.new(208, 218, 230),
          :text_muted    => Color.new(100, 116, 139),
          :text_white    => Color.new(255, 255, 255),
          :text_wshadow  => Color.new(28, 44, 72),
          :pill_blue     => Color.new(52, 96, 158),
          :pill_green    => Color.new(46, 139, 87),
          :pill_green_bg => Color.new(224, 244, 232),
          :pill_amber    => Color.new(196, 120, 24),
          :pill_red      => Color.new(196, 62, 62),
          :pill_muted    => Color.new(224, 232, 242),
          :hp_green      => Color.new(56, 178, 96),
          :hp_yellow     => Color.new(224, 176, 40),
          :hp_red        => Color.new(214, 68, 68),
          :hp_track      => Color.new(210, 220, 232),
          :poke_red      => Color.new(220, 68, 68),
          :poke_white    => Color.new(250, 250, 250),
          :poke_dark     => Color.new(44, 52, 64),
          :dim_overlay   => Color.new(24, 38, 58, 110)
        }
      end

      def self.apply_font(bmp, size = 20, bold = false)
        return unless bmp && bmp.respond_to?(:font) && bmp.font
        if defined?(pbSetSystemFont)
          begin
            pbSetSystemFont(bmp)
          rescue Exception
          end
        end
        bmp.font.size = size if bmp.font.respond_to?(:size=)
        bmp.font.bold = bold if bmp.font.respond_to?(:bold=)
      end

      def self.draw_shadow_text(bmp, x, y, w, h, text, align = 0, color = nil, shadow = nil)
        return unless bmp
        c = colors
        fg = color || c[:text_main]
        sh = shadow || c[:text_shadow]
        str = text.to_s
        if sh
          bmp.font.color = sh
          bmp.draw_text(x + 1, y + 1, w, h, str, align)
        end
        bmp.font.color = fg
        bmp.draw_text(x, y, w, h, str, align)
      end

      def self.draw_panel(bmp, x, y, w, h, bg = nil, border = nil)
        c = colors
        fill = bg || c[:panel_bg]
        bdr  = border || c[:panel_border]
        # Drop shadow
        bmp.fill_rect(x + 2, y + 2, w, h, c[:panel_shadow])
        # Outer 2px border
        bmp.fill_rect(x, y, w, h, bdr)
        # Inner highlight frame
        bmp.fill_rect(x + 2, y + 2, w - 4, h - 4, c[:panel_inner])
        # Main background
        bmp.fill_rect(x + 3, y + 3, w - 6, h - 6, fill)
      end

      def self.draw_pill(bmp, x, y, w, h, bg, border = nil)
        if border
          bmp.fill_rect(x, y, w, h, border)
          bmp.fill_rect(x + 1, y + 1, w - 2, h - 2, bg)
        else
          bmp.fill_rect(x, y, w, h, bg)
        end
      end

      # Tiny crisp 16x16 classic Pokeball mark drawn purely with rects.
      def self.draw_pokeball_mark(bmp, x, y)
        c = colors
        # Outer border silhouette
        bmp.fill_rect(x + 4, y,     8, 16, c[:poke_dark])
        bmp.fill_rect(x + 2, y + 2, 12, 12, c[:poke_dark])
        bmp.fill_rect(x,     y + 4, 16, 8, c[:poke_dark])
        # Top red half
        bmp.fill_rect(x + 4, y + 2, 8, 5, c[:poke_red])
        bmp.fill_rect(x + 2, y + 4, 12, 3, c[:poke_red])
        # Bottom white half
        bmp.fill_rect(x + 4, y + 9, 8, 5, c[:poke_white])
        bmp.fill_rect(x + 2, y + 9, 12, 3, c[:poke_white])
        # Center button
        bmp.fill_rect(x + 6, y + 6, 4, 4, c[:poke_dark])
        bmp.fill_rect(x + 7, y + 7, 2, 2, c[:poke_white])
      end

      # Load & cache a Pokemon mini-icon bitmap (frame 0 of 128x64 or 64x32 sheet)
      # and blit it cleanly to dest_bmp at (x, y, size x size).
      def self.draw_pokemon_icon(dest_bmp, x, y, size, entry)
        return unless dest_bmp && entry.is_a?(Hash)
        src = load_pokemon_icon_bitmap(entry)
        if src && !src.disposed? && src.height > 0
          frame_h = src.height
          frame_w = (src.width >= frame_h * 2) ? frame_h : src.width
          begin
            dest_bmp.stretch_blt(
              Rect.new(x, y, size, size),
              src,
              Rect.new(0, 0, frame_w, frame_h)
            )
            return
          rescue Exception
          end
        end
        # Fallback: classic mini Pokeball mark centered in box
        draw_pokeball_mark(dest_bmp, x + ((size - 16) / 2).to_i, y + ((size - 16) / 2).to_i)
      end

      def self.load_pokemon_icon_bitmap(entry)
        @icon_cache ||= {}
        species = entry["species"].to_i
        return nil if species <= 0
        female  = !!entry["female"]
        shiny   = !!entry["shiny"]
        form    = entry["form"].to_i
        key = "#{species}_#{female ? 1 : 0}_#{shiny ? 1 : 0}_#{form}"
        if @icon_cache.key?(key)
          bmp = @icon_cache[key]
          return bmp if bmp.nil? || !bmp.disposed?
        end

        filename = nil
        if defined?(pbCheckPokemonIconFiles)
          begin
            filename = pbCheckPokemonIconFiles([species, female, shiny, form, false], false)
          rescue Exception
            filename = nil
          end
        end
        if (filename.nil? || filename == "") && defined?(pbResolveBitmap)
          begin
            base = sprintf("Graphics/Icons/icon%03d", species)
            filename = pbResolveBitmap(base)
          rescue Exception
            filename = nil
          end
        end

        bmp = nil
        if filename && filename != ""
          begin
            bmp = Bitmap.new(filename) if defined?(Bitmap)
          rescue Exception
            begin
              if defined?(AnimatedBitmap)
                ab = AnimatedBitmap.new(filename)
                bmp = ab.bitmap ? ab.bitmap.clone : nil
                ab.dispose if ab.respond_to?(:dispose)
              end
            rescue Exception
              bmp = nil
            end
          end
        end
        @icon_cache[key] = bmp
        bmp
      end

      # Draw an official Pokemon Essentials type badge (sliced from Graphics/Pictures/types)
      # or fall back to a clean text pill if the sheet is unavailable.
      def self.draw_type_badge(dest_bmp, x, y, type_id, w = 44, h = 18)
        tid = type_id.to_i
        return if tid < 0 || dest_bmp.nil?

        sheet = load_type_sheet_bitmap
        if sheet && !sheet.disposed? && (tid * 28 + 28) <= sheet.height
          begin
            src_w = [sheet.width, 64].min
            dest_bmp.stretch_blt(
              Rect.new(x, y, w, h),
              sheet,
              Rect.new(0, tid * 28, src_w, 28)
            )
            return
          rescue Exception
          end
        end

        # Clean text pill fallback (works in any fangame even without types.png)
        tname = nil
        if defined?(PBTypes) && PBTypes.respond_to?(:getName)
          begin
            tname = PBTypes.getName(tid).to_s
          rescue Exception
          end
        end
        tname = "T#{tid}" if tname.nil? || tname == ""
        c = colors
        draw_pill(dest_bmp, x, y, w, h, c[:pill_blue], c[:header_lo])
        apply_font(dest_bmp, 13, true)
        draw_shadow_text(dest_bmp, x + 2, y + 1, w - 4, h - 2, tname[0, 6], 1, c[:text_white], c[:text_wshadow])
      end

      def self.load_type_sheet_bitmap
        return @type_sheet if @type_sheet && !@type_sheet.disposed?
        return nil if @type_sheet_failed
        begin
          path = defined?(pbResolveBitmap) ? pbResolveBitmap("Graphics/Pictures/types") : "Graphics/Pictures/types"
          path = "Graphics/Pictures/types" if path.nil? || path == ""
          @type_sheet = Bitmap.new(path) if defined?(Bitmap)
        rescue Exception
          begin
            if defined?(AnimatedBitmap)
              ab = AnimatedBitmap.new("Graphics/Pictures/types")
              @type_sheet = ab.bitmap ? ab.bitmap.clone : nil
              ab.dispose if ab.respond_to?(:dispose)
            end
          rescue Exception
            @type_sheet = nil
            @type_sheet_failed = true
          end
        end
        @type_sheet
      end

      def self.dispose_cached_assets
        if @icon_cache
          @icon_cache.each_value do |bmp|
            begin
              bmp.dispose if bmp && !bmp.disposed?
            rescue Exception
            end
          end
          @icon_cache = {}
        end
        if @type_sheet
          begin
            @type_sheet.dispose unless @type_sheet.disposed?
          rescue Exception
          end
          @type_sheet = nil
        end
        @type_sheet_failed = false
      end

      # Word-wrap text into lines that fit within max_width pixels.
      def self.wrap_text(bmp, text, max_width)
        out = []
        text.to_s.split("\n").each do |para|
          if para.strip == ""
            out << ""
            next
          end
          words = para.split(" ")
          cur = ""
          words.each do |w|
            cand = (cur == "") ? w : "#{cur} #{w}"
            tw = (bmp && bmp.respond_to?(:text_size)) ? bmp.text_size(cand).width : (cand.length * 8)
            if tw <= max_width || cur == ""
              cur = cand
            else
              out << cur
              cur = w
            end
          end
          out << cur if cur != ""
        end
        out
      end
    end

    #---------------------------------------------------------------------------
    # Shared Fullscreen Backdrop (Header + Clean DS Gradient + Control Footer).
    # Opened once per LobbyScene session and hidden cleanly during battle/text.
    #---------------------------------------------------------------------------
    class Backdrop
      HEADER_H = 40
      FOOTER_H = 24

      def self.current
        @current
      end

      def self.current=(bd)
        @current = bd
      end

      def self.active?
        !@current.nil? && !@current.disposed? && @current.visible
      end

      def initialize
        @disposed = false
        @visible  = true
        @status_text = nil
        @status_connected = false
        @footer_text = default_footer_text
        @viewport = nil
        @bg_sprite = nil
        @bar_sprite = nil

        return unless defined?(Graphics) && defined?(Viewport) && defined?(Sprite) && defined?(Bitmap)

        @w = Graphics.width
        @h = Graphics.height
        @viewport = Viewport.new(0, 0, @w, @h)
        @viewport.z = 99990

        @bg_sprite = Sprite.new(@viewport)
        @bg_sprite.z = 1
        @bg_sprite.bitmap = Bitmap.new(@w, @h)
        draw_background!

        @bar_sprite = Sprite.new(@viewport)
        @bar_sprite.z = 2
        @bar_sprite.bitmap = Bitmap.new(@w, @h)
        redraw_bars!
      end

      def visible
        @visible
      end

      def visible=(val)
        @visible = !!val
        return if @disposed
        @bg_sprite.visible  = @visible if @bg_sprite && !@bg_sprite.disposed?
        @bar_sprite.visible = @visible if @bar_sprite && !@bar_sprite.disposed?
      end

      def set_status(text, connected = false)
        @status_text = text
        @status_connected = !!connected
        redraw_bars! unless @disposed
      end

      def set_footer(text)
        @footer_text = text.to_s
        redraw_bars! unless @disposed
      end

      def refresh!
        redraw_bars! unless @disposed
      end

      def disposed?
        @disposed
      end

      def dispose
        return if @disposed
        @disposed = true
        Backdrop.current = nil if Backdrop.current == self
        [@bg_sprite, @bar_sprite].each do |sp|
          next unless sp
          begin
            sp.bitmap.dispose if sp.bitmap && !sp.bitmap.disposed?
            sp.dispose unless sp.disposed?
          rescue Exception
          end
        end
        begin
          @viewport.dispose if @viewport && !@viewport.disposed?
        rescue Exception
        end
        @bg_sprite = nil
        @bar_sprite = nil
        @viewport = nil
        Theme.dispose_cached_assets
      end

      private

      def default_footer_text
        if MultiZ::I18n.lang == :en
          "[Up/Down] Move    [Z/Enter] Confirm    [X/Esc] Back"
        else
          "[Arriba/Abajo] Mover    [Z/Enter] Aceptar    [X/Esc] Volver"
        end
      end

      def draw_background!
        return unless @bg_sprite && @bg_sprite.bitmap
        bmp = @bg_sprite.bitmap
        c = Theme.colors
        top = c[:bg_top]
        bot = c[:bg_bottom]

        # Smooth vertical light DS gradient in 4px bands (fast in Ruby 1.8.7)
        step = 4
        y = 0
        while y < @h
          t = y.to_f / [@h - 1, 1].max
          r = (top.red   + (bot.red   - top.red)   * t).to_i
          g = (top.green + (bot.green - top.green) * t).to_i
          b = (top.blue  + (bot.blue  - top.blue)  * t).to_i
          bmp.fill_rect(0, y, @w, step, Color.new(r, g, b))
          y += step
        end

        # Subtle classic DS horizontal tint lines (opaque for RGSS1 fill_rect)
        y = HEADER_H + 4
        while y < @h - FOOTER_H
          t = y.to_f / [@h - 1, 1].max
          r = [((top.red   + (bot.red   - top.red)   * t) + 7).to_i, 255].min
          g = [((top.green + (bot.green - top.green) * t) + 7).to_i, 255].min
          b = [((top.blue  + (bot.blue  - top.blue)  * t) + 7).to_i, 255].min
          bmp.fill_rect(0, y, @w, 1, Color.new(r, g, b))
          y += 6
        end
      end

      def redraw_bars!
        return unless @bar_sprite && @bar_sprite.bitmap
        bmp = @bar_sprite.bitmap
        bmp.clear
        c = Theme.colors

        # Top header bar
        bmp.fill_rect(0, 0, @w, 1, c[:header_hi])
        bmp.fill_rect(0, 1, @w, HEADER_H - 3, c[:header_bg])
        bmp.fill_rect(0, HEADER_H - 2, @w, 2, c[:header_lo])

        Theme.draw_pokeball_mark(bmp, 12, 11)
        Theme.apply_font(bmp, 22, true)
        title = (MultiZ::I18n.lang == :en) ? "PvP Battle" : "Combate PvP"
        Theme.draw_shadow_text(bmp, 36, 7, 220, 26, title, 0, c[:text_white], c[:text_wshadow])

        # Right status pill
        game_lbl = (MultiZ.respond_to?(:adapter) && MultiZ.adapter) ? MultiZ.adapter.game_name : "Essentials"
        status_str = if @status_text && @status_text != ""
                       @status_text
                     else
                       "#{game_lbl} | v#{MultiZ::Version::MOD_VERSION}"
                     end
        Theme.apply_font(bmp, 18, false)
        pill_w = [bmp.text_size(status_str).width + 22, 236].min
        pill_w = 110 if pill_w < 110
        pill_x = @w - pill_w - 10
        pill_bg = @status_connected ? c[:pill_green] : c[:header_lo]
        Theme.draw_pill(bmp, pill_x, 7, pill_w, 25, pill_bg)
        Theme.draw_shadow_text(bmp, pill_x + 6, 8, pill_w - 12, 24, status_str, 1, c[:text_white], c[:text_wshadow])

        # Bottom footer bar
        fy = @h - FOOTER_H
        bmp.fill_rect(0, fy, @w, 1, c[:footer_top])
        bmp.fill_rect(0, fy + 1, @w, FOOTER_H - 1, c[:footer_bg])
        Theme.apply_font(bmp, 17, false)
        Theme.draw_shadow_text(bmp, 10, fy + 2, @w - 20, 20, @footer_text, 1, c[:text_white], c[:text_wshadow])
      end
    end
  end
end

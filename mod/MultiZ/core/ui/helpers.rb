#===============================================================================
# MultiZ/core/ui/helpers.rb
# Non-blocking UI primitives and battle TimerHUD for Essentials (v16-v17 / mkxp-z).
# 100% compatible with Ruby 1.8.7 and Ruby 3.x.
#===============================================================================

module MultiZ
  module UI
    module Helpers
      extend self

      # Prompt user for text input using Essentials' pbEnterText when available.
      def enter_text(prompt, initial = "", max_len = 64)
        if defined?(pbEnterText)
          res = pbEnterText(prompt.to_s, 0, max_len.to_i, initial.to_s)
          return res.nil? ? nil : res.to_s
        elsif defined?(Kernel) && Kernel.respond_to?(:pbEnterText)
          res = Kernel.pbEnterText(prompt.to_s, 0, max_len.to_i, initial.to_s)
          return res.nil? ? nil : res.to_s
        end
        initial.to_s
      end

      # Show a message box. When session is passed, polls session every frame so
      # TCP heartbeats stay alive while waiting for user dismissal.
      def show_message(text, session = nil)
        msg = text.to_s
        if session && can_use_custom_windows?
          return show_message_nonblock(msg, session)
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

      # Ask a Yes/No confirmation. When session is passed, polls session every frame.
      def confirm?(text, session = nil)
        msg = text.to_s
        if session && can_use_custom_windows?
          yes_lbl = MultiZ::I18n.t(:val_yes)
          no_lbl  = MultiZ::I18n.t(:val_no)
          idx = show_commands(msg, [yes_lbl, no_lbl], 0, session)
          return idx == 0
        end
        if defined?(Kernel) && Kernel.respond_to?(:pbConfirmMessage)
          return !!Kernel.pbConfirmMessage(msg)
        elsif defined?(pbConfirmMessage)
          return !!pbConfirmMessage(msg)
        end
        false
      end

      # Display a command list with an optional title message box.
      # Returns selected index (0...commands.length), or -1 on B/Cancel or disconnect.
      # When session is given, pumps session.poll every frame to prevent idle timeouts.
      def show_commands(title, commands, default_idx = 0, session = nil)
        return -1 unless commands.is_a?(Array) && !commands.empty?
        idx_init = default_idx.to_i
        idx_init = 0 if idx_init < 0 || idx_init >= commands.length

        if can_use_custom_windows?
          return show_commands_window(title, commands, idx_init, session)
        end

        if defined?(Kernel) && Kernel.respond_to?(:pbMessage)
          return Kernel.pbMessage(title.to_s, commands, -1, nil, idx_init)
        elsif defined?(pbMessage)
          return pbMessage(title.to_s, commands, -1, nil, idx_init)
        end
        -1
      end

      # Non-blocking wait screen with Graphics.update / Input.update every frame.
      # Yields elapsed seconds to the block; exits and returns the block's first
      # non-nil result, :cancelled on Input::B, or :timeout when timeout_sec elapses.
      def wait_loop(message, timeout_sec = nil, cancellable = true)
        viewport = nil
        msgwindow = nil
        start_time = MultiZ.now
        begin
          if can_use_message_window?
            viewport = create_overlay_viewport(99998)
            msgwindow = create_instant_message_window(message.to_s, viewport)
          end

          loop do
            pump_frame(msgwindow)

            if cancellable && input_triggered?(:B)
              play_cancel_se
              return :cancelled
            end

            elapsed = MultiZ.now - start_time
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
          dispose_message_window(msgwindow)
          dispose_safe(viewport)
        end
      end

      # Safe helper to play Essentials decision/cancel SE if defined.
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

      private

      def show_message_nonblock(text, session)
        viewport = nil
        msgwindow = nil
        begin
          viewport = create_overlay_viewport(99998)
          msgwindow = create_instant_message_window(text, viewport)
          # Drain one frame so the previous confirm press doesn't instantly skip
          pump_frame(msgwindow)
          loop do
            pump_frame(msgwindow)
            if session
              break unless session.poll
            end
            if input_triggered?(:C) || input_triggered?(:B)
              play_decision_se
              break
            end
            sleep(0.01) unless defined?(Graphics)
          end
        ensure
          dispose_message_window(msgwindow)
          dispose_safe(viewport)
        end
        nil
      end

      def show_commands_window(title, commands, default_idx, session)
        viewport = nil
        msgwindow = nil
        cmdwindow = nil
        begin
          viewport = create_overlay_viewport(99998)
          if title && title.to_s != ""
            msgwindow = create_instant_message_window(title.to_s, viewport)
          end

          cmdwindow = Window_CommandPokemon.new(commands)
          cmdwindow.viewport = viewport if viewport
          cmdwindow.z = (msgwindow ? msgwindow.z + 1 : 99999)
          max_w = Graphics.width
          cmdwindow.width = max_w if cmdwindow.width > max_w
          avail_h = msgwindow ? (Graphics.height - msgwindow.height) : Graphics.height
          avail_h = 64 if avail_h < 64
          cmdwindow.height = avail_h if cmdwindow.height > avail_h
          cmdwindow.x = Graphics.width - cmdwindow.width
          cmdwindow.y = avail_h - cmdwindow.height
          cmdwindow.index = default_idx

          loop do
            pump_frame(msgwindow, cmdwindow)
            if session
              return -1 unless session.poll
            end
            if input_triggered?(:B)
              play_cancel_se
              return -1
            elsif input_triggered?(:C)
              play_decision_se
              return cmdwindow.index
            end
            sleep(0.01) unless defined?(Graphics)
          end
        ensure
          dispose_safe(cmdwindow)
          dispose_message_window(msgwindow)
          dispose_safe(viewport)
        end
      end

      #-------------------------------------------------------------------------
      # Lightweight top-right countdown overlay used during battle turns.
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
          @window = nil
          @sprite = nil

          if defined?(Graphics)
            if @viewport.nil? && defined?(Viewport)
              @viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
              @viewport.z = 999999
              @owns_viewport = true
            end
            if defined?(Window_UnformattedTextPokemon)
              @window = Window_UnformattedTextPokemon.new("")
              @window.viewport = @viewport if @viewport
              @window.z = 999999
              @window.visible = false
            elsif defined?(Sprite) && defined?(Bitmap)
              @sprite = Sprite.new(@viewport)
              @sprite.z = 999999
              @sprite.bitmap = Bitmap.new(150, 32)
              @sprite.x = Graphics.width - 154
              @sprite.y = 4
              @sprite.visible = false
            end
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
          @window.update if @window && !@window.disposed?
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
          @window.visible = @visible && !@last_seconds.nil? if @window && !@window.disposed?
          @sprite.visible = @visible && !@last_seconds.nil? if @sprite && !@sprite.disposed?
        end

        def disposed?
          @disposed
        end

        def dispose
          return if @disposed
          @disposed = true
          Helpers.dispose_safe(@window)
          if @sprite
            Helpers.dispose_safe(@sprite.bitmap) if @sprite.respond_to?(:bitmap) && @sprite.bitmap
            Helpers.dispose_safe(@sprite)
          end
          Helpers.dispose_safe(@viewport) if @owns_viewport
          @window = nil
          @sprite = nil
          @viewport = nil
        end

        private

        def redraw!
          if @window && !@window.disposed?
            @window.text = @text
            if @window.respond_to?(:resizeToFit) && defined?(Graphics)
              @window.resizeToFit(@text, (Graphics.width / 2).to_i)
              @window.x = Graphics.width - @window.width - 4
              @window.y = 4
            end
            @window.visible = @visible
          elsif @sprite && !@sprite.disposed? && @sprite.bitmap
            bmp = @sprite.bitmap
            bmp.clear
            if defined?(Color)
              bmp.fill_rect(0, 0, bmp.width, bmp.height, Color.new(0, 0, 0, 180))
              bmp.font.color = Color.new(255, 255, 255) if bmp.respond_to?(:font) && bmp.font
            end
            bmp.draw_text(4, 2, bmp.width - 8, bmp.height - 4, @text, 1)
            @sprite.visible = @visible
          end
        end
      end
    end

    # Convenience alias so callers can use either MultiZ::UI::TimerHUD or
    # MultiZ::UI::Helpers::TimerHUD.
    TimerHUD = Helpers::TimerHUD
  end
end

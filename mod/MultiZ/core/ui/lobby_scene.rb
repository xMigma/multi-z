#===============================================================================
# MultiZ/core/ui/lobby_scene.rb
# Full PvP Lobby UI: Main menu, Host/Guest non-blocking connection, Handshake,
# Host rules setup (with dynamic adapter rule toggles), Team Sync & Preview,
# Battle launch via MultiZ::Battle::Runner, and Quick Rematch loop.
# 100% compatible with Ruby 1.8.7 and Ruby 3.x.
#===============================================================================

module MultiZ
  module UI
    class LobbyScene
      CONNECT_TIMEOUT_SEC   = 15.0
      HANDSHAKE_TIMEOUT_SEC = 12.0

      @active = false

      def self.start
        return if @active
        @active = true
        begin
          new.run
        rescue Exception => e
          MultiZ.log("LobbyScene unhandled error: #{e.class}: #{e.message}\n#{(e.backtrace || [])[0, 8].join("\n")}")
          Helpers.show_message("Multi-Z error: #{e.message}")
        ensure
          @active = false
        end
      end

      def initialize
        @config = (MultiZ.respond_to?(:config) && MultiZ.config) || MultiZ::Config.load
        @adapter = (MultiZ.respond_to?(:adapter) && MultiZ.adapter) || nil
        @cached_fingerprint = nil
      end

      def run
        unless has_usable_party?(1)
          Helpers.show_message(MultiZ::I18n.t(:err_no_pokemon))
          return
        end

        backdrop = Helpers.can_use_canvas_ui? ? Backdrop.new : nil
        Backdrop.current = backdrop
        last_choice = 0
        begin
          loop do
            backdrop.set_status(nil, false) if backdrop && !backdrop.disposed?
            backdrop.refresh! if backdrop && !backdrop.disposed?

            lang_label = (MultiZ::I18n.lang == :es) ? MultiZ::I18n.t(:lang_name_es) : MultiZ::I18n.t(:lang_name_en)
            es = (MultiZ::I18n.lang == :es)
            items = [
              {
                :title    => MultiZ::I18n.t(:cmd_host),
                :subtitle => es ? "Abre sala (visible en Wi-Fi/LAN) y elige reglas" : "Open room (LAN auto-visible) and pick rules"
              },
              {
                :title    => MultiZ::I18n.t(:cmd_join),
                :subtitle => es ? "Busca salas en Wi-Fi/LAN o conecta por IP" : "Browse LAN rooms or connect by IP"
              },
              {
                :title    => MultiZ::I18n.t(:cmd_language, lang_label),
                :subtitle => es ? "Cambiar el idioma de los menús" : "Switch menu language"
              },
              {
                :title    => MultiZ::I18n.t(:cmd_cancel),
                :subtitle => es ? "Volver a tu partida" : "Return to your game"
              }
            ]

            party_preview = build_local_party_preview
            tname = (defined?($Trainer) && $Trainer && $Trainer.respond_to?(:name)) ? $Trainer.name.to_s : "Player"
            last_ep = "#{@config.last_ip}:#{@config.last_port}"

            choice = Helpers.show_main_lobby(items, party_preview, tname, last_ep, last_choice)
            case choice
            when 0
              last_choice = 0
              run_host_flow
            when 1
              last_choice = 1
              run_join_flow
            when 2
              last_choice = 2
              new_lang = MultiZ::I18n.toggle_lang!
              @config.language = new_lang.to_s
              @config.save
            else
              break
            end
          end
        ensure
          backdrop.dispose if backdrop && !backdrop.disposed?
          Backdrop.current = nil
        end
      end

      private

      #-------------------------------------------------------------------------
      # Host connection flow
      #-------------------------------------------------------------------------
      def run_host_flow
        port = prompt_port
        return if port.nil?

        server = nil
        advertiser = nil
        client = nil
        session = nil
        begin
          begin
            server = MultiZ::Net::TCPServerSocket.open(port)
          rescue Exception => e
            MultiZ.log("Host bind failed on port #{port}: #{e.class}: #{e.message}")
            Helpers.show_message(MultiZ::I18n.t(:host_bind_failed, port, e.message))
            return
          end

          # Broadcast room on local Wi-Fi/LAN so nearby peers connect without typing IPs
          meta = build_local_meta
          if defined?(MultiZ::Net::LanAdvertiser)
            advertiser = MultiZ::Net::LanAdvertiser.new({
              :tcp_port     => port,
              :trainer_name => meta[:trainer_name],
              :game_id      => meta[:game_id],
              :game_name    => meta[:game_name]
            })
            advertiser.tick(true)
          end

          MultiZ.log("Host listening on TCP port #{port} (LAN broadcast=#{advertiser && advertiser.active?})")
          res = Helpers.wait_loop(MultiZ::I18n.t(:host_listening, port)) do |_elapsed|
            advertiser.tick if advertiser
            begin
              accepted = server.accept_nonblock
              accepted ? accepted : nil
            rescue Exception => e
              [:error, e.message]
            end
          end

          # Stop LAN broadcast and close listening socket immediately once accepted or cancelled
          advertiser.close if advertiser
          advertiser = nil
          server.close
          server = nil

          if res == :cancelled
            Helpers.show_message(MultiZ::I18n.t(:cancelled))
            return
          elsif res.is_a?(Array) && res[0] == :error
            Helpers.show_message(MultiZ::I18n.t(:host_bind_failed, port, res[1]))
            return
          end

          client = res
          transport = MultiZ::Net::Transport.new(client)
          session = MultiZ::Protocol::Session.new(:host, transport, meta)
          run_connected_session(session)
        ensure
          begin
            advertiser.close if advertiser
          rescue Exception
          end
          begin
            server.close if server && !server.closed?
          rescue Exception
          end
          begin
            if session
              session.close(true)
            elsif client && !client.closed?
              client.close
            end
          rescue Exception
          end
        end
      end

      #-------------------------------------------------------------------------
      # Guest connection flow (Live LAN room browser + 1-click Last IP + Manual IP)
      #-------------------------------------------------------------------------
      def run_join_flow
        scanner = nil
        selection = nil
        begin
          scanner = MultiZ::Net::LanScanner.new if defined?(MultiZ::Net::LanScanner)
          selection = Helpers.show_join_browser(scanner, @config.last_ip, @config.last_port)
        ensure
          scanner.close if scanner
        end
        return if selection.nil?

        ip = nil
        port = nil
        if selection[:action] == :manual
          ip = prompt_ip
          return if ip.nil?
          port = prompt_port
          return if port.nil?
        else
          ip = selection[:ip].to_s
          port = selection[:port].to_i
          @config.last_ip = ip
          @config.last_port = port
          @config.save
        end

        client = nil
        session = nil
        begin
          begin
            client = MultiZ::Net::TCPClientSocket.connect_nonblock(ip, port)
          rescue Exception => e
            MultiZ.log("Guest connect_nonblock failed (#{ip}:#{port}): #{e.class}: #{e.message}")
            Helpers.show_message(MultiZ::I18n.t(:connect_failed, e.message))
            return
          end

          MultiZ.log("Guest connecting to #{ip}:#{port}")
          res = Helpers.wait_loop(MultiZ::I18n.t(:guest_connecting, ip, port), CONNECT_TIMEOUT_SEC) do |_elapsed|
            begin
              st = client.check_connected
              if st == :connected
                :connected
              elsif st == :closed
                [:error, "Socket closed"]
              else
                nil
              end
            rescue Exception => e
              [:error, e.message]
            end
          end

          if res == :cancelled
            Helpers.show_message(MultiZ::I18n.t(:cancelled))
            return
          elsif res == :timeout
            Helpers.show_message(MultiZ::I18n.t(:connect_failed, "Timeout (#{CONNECT_TIMEOUT_SEC.to_i}s)"))
            return
          elsif res.is_a?(Array) && res[0] == :error
            Helpers.show_message(MultiZ::I18n.t(:connect_failed, res[1]))
            return
          end

          transport = MultiZ::Net::Transport.new(client)
          session = MultiZ::Protocol::Session.new(:guest, transport, build_local_meta)
          run_connected_session(session)
        ensure
          begin
            if session
              session.close(true)
            elsif client && !client.closed?
              client.close
            end
          rescue Exception
          end
        end
      end

      #-------------------------------------------------------------------------
      # Connected session lifecycle: Handshake -> Match Loop (with Quick Rematch)
      #-------------------------------------------------------------------------
      def run_connected_session(session)
        MultiZ::Net::HeartbeatPump.attach(session) if defined?(MultiZ::Net::HeartbeatPump)
        return unless run_handshake(session)

        bd = Backdrop.current
        if bd && !bd.disposed?
          lbl = (MultiZ::I18n.lang == :en) ? "Connected: #{session.peer_name}" : "Conectado: #{session.peer_name}"
          bd.set_status(lbl, true)
        end

        if session.host?
          Helpers.show_message(MultiZ::I18n.t(:connected_to, session.peer_name), session)
          return unless session.connected?
        end

        loop do
          break unless session.connected?
          session.clear_battle_queues!

          rules = session.host? ? host_negotiate_rules(session) : guest_negotiate_rules(session)
          break if rules.nil? || !session.connected?

          match_status = run_team_sync_and_battle(session, rules)
          break if match_status == :disconnect || !session.connected?

          # If Team Preview was cancelled cleanly, return to rules setup without disconnecting
          next if match_status == :retry_rules

          # Quick Rematch negotiation
          break unless negotiate_rematch(session)
        end
      ensure
        MultiZ::Net::HeartbeatPump.detach(session) if defined?(MultiZ::Net::HeartbeatPump)
        bd = Backdrop.current
        bd.set_status(nil, false) if bd && !bd.disposed?
      end

      #-------------------------------------------------------------------------
      # Handshake: protocol version validation + game/fingerprint mismatch warning
      #-------------------------------------------------------------------------
      def run_handshake(session)
        session.start_handshake
        res = Helpers.wait_loop(MultiZ::I18n.t(:handshaking), HANDSHAKE_TIMEOUT_SEC) do |_elapsed|
          next :disconnected unless session.poll
          next :done if session.handshake_done?
          nil
        end

        if res == :cancelled
          Helpers.show_message(MultiZ::I18n.t(:cancelled))
          return false
        elsif res == :timeout
          Helpers.show_message(MultiZ::I18n.t(:handshake_failed, "Timeout"))
          return false
        elsif res == :disconnected
          Helpers.show_message(MultiZ::I18n.t(:handshake_failed, session.disconnect_reason))
          return false
        end

        if session.handshake_error
          Helpers.show_message(session.handshake_error)
          return false
        end

        (session.warnings || []).each do |w|
          if w["type"] == "game_mismatch"
            warn_text = MultiZ::I18n.t(
              :game_mismatch_warn,
              w["local_game_name"],
              w["peer_game_name"],
              w["local_fp"],
              w["peer_fp"]
            )
            ok = Helpers.confirm?(warn_text, session)
            return false unless ok && session.connected?
          end
        end

        true
      end

      #-------------------------------------------------------------------------
      # Host rules configuration & proposal loop
      #-------------------------------------------------------------------------
      def host_negotiate_rules(session)
        rules = MultiZ::Protocol.normalize_rules(MultiZ::Config.deep_copy(@config.default_rules))
        extra_defs = adapter_extra_rules
        extra_defs.each do |defn|
          key = defn[:key].to_s
          unless rules["adapter_options"].key?(key)
            rules["adapter_options"][key] = !!defn[:default]
          end
        end

        loop do
          chosen = host_rules_menu(session, rules, extra_defs)
          return nil if chosen.nil? || !session.connected?

          rules = MultiZ::Protocol.normalize_rules(chosen)
          @config.data["default_rules"] = MultiZ::Config.deep_copy(rules)
          @config.save

          session.send_msg(MultiZ::Protocol::Msg::RULES_PROPOSE, { "rules" => rules })
          resp = wait_for_message(
            session,
            MultiZ::Protocol::Msg::RULES_RESPONSE,
            MultiZ::I18n.t(:waiting_peer_ready, session.peer_name)
          )
          return nil if resp.nil?

          if resp["accepted"] == true
            return rules
          else
            reason = resp["reason"].to_s
            if reason != "" && reason != "declined"
              Helpers.show_message(reason, session)
            end
            return nil unless session.connected?
          end
        end
      end

      def host_rules_menu(session, rules, extra_defs)
        es = (MultiZ::I18n.lang == :es)
        rows = [
          {
            :kind     => :toggle,
            :label    => es ? "Formato" : "Format",
            :value_fn => proc { (rules["format"] == "doubles") ? MultiZ::I18n.t(:val_doubles) : MultiZ::I18n.t(:val_singles) },
            :next     => proc { rules["format"] = (rules["format"] == "doubles") ? "singles" : "doubles" },
            :prev     => proc { rules["format"] = (rules["format"] == "doubles") ? "singles" : "doubles" }
          },
          {
            :kind     => :toggle,
            :label    => es ? "Serie" : "Series",
            :value_fn => proc { (rules["series"] == "bo3") ? MultiZ::I18n.t(:val_bo3) : MultiZ::I18n.t(:val_bo1) },
            :on_fn    => proc { rules["series"] == "bo3" },
            :next     => proc { rules["series"] = (rules["series"] == "bo3") ? "bo1" : "bo3" },
            :prev     => proc { rules["series"] = (rules["series"] == "bo3") ? "bo1" : "bo3" }
          },
          {
            :kind     => :toggle,
            :label    => es ? "Nivel" : "Level",
            :value_fn => proc { format_level_label(rules["level_mode"]) },
            :next     => proc {
              rules["level_mode"] = case rules["level_mode"]
                                    when "actual"  then "flat50"
                                    when "flat50"  then "flat100"
                                    else "actual"
                                    end
            },
            :prev     => proc {
              rules["level_mode"] = case rules["level_mode"]
                                    when "actual"  then "flat100"
                                    when "flat100" then "flat50"
                                    else "actual"
                                    end
            }
          },
          {
            :kind     => :toggle,
            :label    => es ? "Objetos de mochila" : "Bag Items",
            :value_fn => proc { yes_no_label(rules["bag_items"]) },
            :on_fn    => proc { !!rules["bag_items"] },
            :next     => proc { rules["bag_items"] = !rules["bag_items"] }
          },
          {
            :kind     => :toggle,
            :label    => "Team Preview",
            :value_fn => proc { yes_no_label(rules["team_preview"]) },
            :on_fn    => proc { !!rules["team_preview"] },
            :next     => proc { rules["team_preview"] = !rules["team_preview"] }
          },
          {
            :kind     => :toggle,
            :label    => es ? "Tamaño equipo" : "Team Size",
            :value_fn => proc { "#{rules['team_size']}v#{rules['team_size']}" },
            :next     => proc {
              rules["team_size"] = case rules["team_size"].to_i
                                   when 6 then 3
                                   when 3 then 4
                                   else 6
                                   end
            },
            :prev     => proc {
              rules["team_size"] = case rules["team_size"].to_i
                                   when 6 then 4
                                   when 4 then 3
                                   else 6
                                   end
            }
          },
          {
            :kind     => :toggle,
            :label    => es ? "Temporizador" : "Turn Timer",
            :value_fn => proc { format_timer_label(rules["turn_timer"]) },
            :on_fn    => proc { rules["turn_timer"].to_i > 0 },
            :next     => proc {
              rules["turn_timer"] = case rules["turn_timer"].to_i
                                    when 0  then 30
                                    when 30 then 60
                                    when 60 then 90
                                    else 0
                                    end
            },
            :prev     => proc {
              rules["turn_timer"] = case rules["turn_timer"].to_i
                                    when 0  then 90
                                    when 90 then 60
                                    when 60 then 30
                                    else 0
                                    end
            }
          }
        ]

        extra_defs.each do |defn|
          key = defn[:key].to_s
          raw_lbl = MultiZ::I18n.t(defn[:label_key], "").sub(/:\s*\z/, "")
          rows << {
            :kind     => :toggle,
            :label    => raw_lbl,
            :value_fn => proc { yes_no_label(rules["adapter_options"][key]) },
            :on_fn    => proc { !!rules["adapter_options"][key] },
            :next     => proc { rules["adapter_options"][key] = !rules["adapter_options"][key] }
          }
        end

        rows << { :kind => :start,      :label => MultiZ::I18n.t(:rules_start) }
        rows << { :kind => :disconnect, :label => MultiZ::I18n.t(:rules_disconnect) }

        loop do
          action = Helpers.show_rules_table(rows, session)
          unless session.connected?
            Helpers.show_message(MultiZ::I18n.t(:peer_disconnected, session.peer_name))
            return nil
          end

          if action == :start
            if rules["format"] == "doubles" && !has_usable_party?(2)
              Helpers.show_message(MultiZ::I18n.t(:err_need_two_doubles), session)
              return nil unless session.connected?
              next
            end
            return rules
          else
            return nil
          end
        end
      end

      def build_local_party_preview
        return [] unless defined?($Trainer) && $Trainer && $Trainer.respond_to?(:party) && $Trainer.party.is_a?(Array)
        out = []
        $Trainer.party.each do |pkmn|
          next unless pkmn
          next if MultiZ::Battle::Serializer.pokemon_egg?(pkmn)
          hp = pkmn.respond_to?(:hp) ? pkmn.hp.to_i : 1
          thp = pkmn.respond_to?(:totalhp) ? pkmn.totalhp.to_i : 1
          thp = 1 if thp <= 0
          out << {
            "species" => pkmn.respond_to?(:species) ? pkmn.species.to_i : 0,
            "name"    => pkmn.respond_to?(:name) ? pkmn.name.to_s : "",
            "level"   => pkmn.respond_to?(:level) ? pkmn.level.to_i : 1,
            "form"    => (pkmn.form.to_i rescue 0),
            "female"  => (pkmn.respond_to?(:isFemale?) ? !!pkmn.isFemale? : false),
            "shiny"   => (pkmn.respond_to?(:isShiny?) ? !!pkmn.isShiny? : false),
            "item"    => pkmn.respond_to?(:item) ? pkmn.item.to_i : 0,
            "hp_pct"  => hp.to_f / thp.to_f
          }
        end
        out
      end

      #-------------------------------------------------------------------------
      # Guest rules waiting & confirmation loop
      #-------------------------------------------------------------------------
      def guest_negotiate_rules(session)
        loop do
          msg = wait_for_message(
            session,
            MultiZ::Protocol::Msg::RULES_PROPOSE,
            MultiZ::I18n.t(:guest_waiting_rules, session.peer_name)
          )
          return nil if msg.nil?

          rules = MultiZ::Protocol.normalize_rules(msg["rules"])
          summary = format_rules_summary(rules)
          prompt = "#{summary}\n#{MultiZ::I18n.t(:guest_confirm_rules)}"

          accepted = Helpers.confirm?(prompt, session)
          unless session.connected?
            Helpers.show_message(MultiZ::I18n.t(:peer_disconnected, session.peer_name))
            return nil
          end

          if !accepted
            session.send_msg(MultiZ::Protocol::Msg::RULES_RESPONSE, {
              "accepted" => false,
              "reason"   => "declined"
            })
            next
          end

          if rules["format"] == "doubles" && !has_usable_party?(2)
            err = MultiZ::I18n.t(:err_need_two_doubles)
            Helpers.show_message(err, session)
            return nil unless session.connected?
            session.send_msg(MultiZ::Protocol::Msg::RULES_RESPONSE, {
              "accepted" => false,
              "reason"   => err
            })
            next
          end

          session.send_msg(MultiZ::Protocol::Msg::RULES_RESPONSE, { "accepted" => true })
          return rules
        end
      end

      #-------------------------------------------------------------------------
      # Party offer, optional Team Preview, BATTLE_START, Battle Runner & outcome
      #-------------------------------------------------------------------------
      def run_team_sync_and_battle(session, rules)
        prepared_party = MultiZ::Battle::Serializer.prepare_party_for_rules($Trainer.party, rules)
        local_party_dto = MultiZ::Battle::Serializer.serialize_party(prepared_party)
        local_trainer_dto = MultiZ::Battle::Serializer.serialize_trainer($Trainer)

        if local_party_dto.empty?
          Helpers.show_message(MultiZ::I18n.t(:err_no_pokemon), session)
          return :disconnect
        end

        session.send_msg(MultiZ::Protocol::Msg::PARTY_OFFER, {
          "trainer" => local_trainer_dto,
          "party"   => local_party_dto
        })

        peer_offer = wait_for_message(
          session,
          MultiZ::Protocol::Msg::PARTY_OFFER,
          MultiZ::I18n.t(:waiting_peer_ready, session.peer_name)
        )
        return :disconnect if peer_offer.nil?

        remote_trainer_dto = peer_offer["trainer"]
        remote_party_dto   = peer_offer["party"]
        unless remote_party_dto.is_a?(Array) && !remote_party_dto.empty?
          Helpers.show_message(MultiZ::I18n.t(:peer_disconnected, session.peer_name))
          return :disconnect
        end

        is_bo3 = (rules["series"] == "bo3")
        target_wins = is_bo3 ? 2 : 1
        local_wins = 0
        peer_wins  = 0
        game_num   = 1

        loop do
          session.clear_battle_queues!
          bd = Backdrop.current
          if bd && !bd.disposed?
            if is_bo3
              bd.set_status("#{session.peer_name} | Bo3 #{local_wins}-#{peer_wins}", true)
            else
              lbl = (MultiZ::I18n.lang == :en) ? "Connected: #{session.peer_name}" : "Conectado: #{session.peer_name}"
              bd.set_status(lbl, true)
            end
          end

          local_indices  = (0...local_party_dto.length).to_a
          remote_indices = (0...remote_party_dto.length).to_a

          if rules["team_preview"]
            remote_summary = MultiZ::Battle::Serializer.party_summary(remote_party_dto)
            picked = TeamPreview.select_order(
              local_party_dto,
              remote_summary,
              rules["team_size"],
              session.peer_name,
              session
            )

            if picked.nil?
              unless session.connected?
                Helpers.show_message(MultiZ::I18n.t(:peer_disconnected, session.peer_name))
                return :disconnect
              end
              session.send_msg(MultiZ::Protocol::Msg::TEAM_SELECTED, { "cancelled" => true })
              Helpers.show_message(MultiZ::I18n.t(:cancelled), session)
              return :retry_rules
            end

            local_indices = picked
            session.send_msg(MultiZ::Protocol::Msg::TEAM_SELECTED, { "indices" => local_indices })

            chosen_names = local_indices.map { |i| TeamPreview.pokemon_label(local_party_dto[i], false) }.join(", ")
            wait_txt = "#{MultiZ::I18n.t(:team_preview_done, chosen_names)}\n#{MultiZ::I18n.t(:waiting_peer_ready, session.peer_name)}"
            peer_sel = wait_for_message(session, MultiZ::Protocol::Msg::TEAM_SELECTED, wait_txt)
            return :disconnect if peer_sel.nil?

            if peer_sel["cancelled"] == true
              Helpers.show_message(MultiZ::I18n.t(:cancelled), session)
              return :retry_rules
            end

            if peer_sel["indices"].is_a?(Array) && !peer_sel["indices"].empty?
              remote_indices = peer_sel["indices"].map { |x| x.to_i }
            end
          end

          rng_seed = nil
          if session.host?
            rng_seed = generate_seed
            session.send_msg(MultiZ::Protocol::Msg::BATTLE_START, {
              "rng_seed"      => rng_seed,
              "rules"         => rules,
              "host_indices"  => local_indices,
              "guest_indices" => remote_indices,
              "game_num"      => game_num
            })
          else
            start_msg = wait_for_message(
              session,
              MultiZ::Protocol::Msg::BATTLE_START,
              MultiZ::I18n.t(:waiting_peer_ready, session.peer_name)
            )
            return :disconnect if start_msg.nil?

            rng_seed = start_msg["rng_seed"].to_i & 0xFFFFFFFF
            rng_seed = 0x12345678 if rng_seed == 0
            if start_msg["rules"].is_a?(Hash)
              rules = MultiZ::Protocol.normalize_rules(start_msg["rules"])
            end
            if start_msg["guest_indices"].is_a?(Array) && !start_msg["guest_indices"].empty?
              local_indices = start_msg["guest_indices"].map { |x| x.to_i }
            end
            if start_msg["host_indices"].is_a?(Array) && !start_msg["host_indices"].empty?
              remote_indices = start_msg["host_indices"].map { |x| x.to_i }
            end
          end

          final_local_party  = apply_indices(local_party_dto, local_indices)
          final_remote_party = apply_indices(remote_party_dto, remote_indices)

          # Hide Lobby backdrop during battle and restore right after for outcome/rematch
          bd = Backdrop.current
          bd.visible = false if bd && !bd.disposed?
          result = nil
          begin
            result = MultiZ::Battle::Runner.run(
              session,
              rules,
              final_local_party,
              final_remote_party,
              remote_trainer_dto,
              rng_seed,
              @adapter
            )
          ensure
            bd.visible = true if bd && !bd.disposed?
          end

          outcome = show_battle_outcome(session, result)
          return :disconnect if outcome == :disconnect || !session.connected?

          status = result.is_a?(Hash) ? result[:status] : nil
          if status == :win || status == :forfeit_peer
            local_wins += 1
          elsif status == :lose || status == :forfeit_local
            peer_wins += 1
          elsif status == :draw && is_bo3
            Helpers.show_message(MultiZ::I18n.t(:series_draw_replay, local_wins, peer_wins, session.peer_name), session)
            return :disconnect unless session.connected?
            next
          end

          if !is_bo3
            return :finished
          end

          # Update header with new Bo3 score
          if bd && !bd.disposed?
            bd.set_status("#{session.peer_name} | Bo3 #{local_wins}-#{peer_wins}", true)
          end

          if local_wins >= target_wins
            Helpers.show_message(MultiZ::I18n.t(:series_win, local_wins, peer_wins, session.peer_name), session)
            return session.connected? ? :finished : :disconnect
          elsif peer_wins >= target_wins
            Helpers.show_message(MultiZ::I18n.t(:series_lose, local_wins, peer_wins, session.peer_name), session)
            return session.connected? ? :finished : :disconnect
          else
            game_num += 1
            Helpers.show_message(MultiZ::I18n.t(:series_next_game, local_wins, peer_wins, session.peer_name, game_num), session)
            return :disconnect unless session.connected?
          end
        end
      end

      def show_battle_outcome(session, result)
        res = result.is_a?(Hash) ? result : {}
        status = res[:status]
        peer = session.peer_name

        case status
        when :win
          Helpers.show_message(MultiZ::I18n.t(:battle_win, peer), session)
        when :lose
          Helpers.show_message(MultiZ::I18n.t(:battle_lose, peer), session)
        when :draw
          Helpers.show_message(MultiZ::I18n.t(:battle_draw, peer), session)
        when :forfeit_local
          Helpers.show_message(MultiZ::I18n.t(:you_forfeited), session)
        when :forfeit_peer
          Helpers.show_message(MultiZ::I18n.t(:peer_forfeited, peer), session)
        when :desync
          Helpers.show_message(MultiZ::I18n.t(:desync_detected, res[:turn] || 0))
          return :disconnect
        when :disconnected
          Helpers.show_message(MultiZ::I18n.t(:peer_disconnected, peer))
          return :disconnect
        else
          err = res[:error] ? " (#{res[:error]})" : ""
          Helpers.show_message("#{MultiZ::I18n.t(:sandbox_restored)}#{err}")
          return :disconnect unless session.connected?
        end

        session.connected? ? :finished : :disconnect
      end

      #-------------------------------------------------------------------------
      # Deadlock-free Quick Rematch negotiation without disconnecting
      # Host sends REMATCH_REQ and waits for REMATCH_ACK;
      # Guest sends REMATCH_ACK and waits for REMATCH_REQ.
      #-------------------------------------------------------------------------
      def negotiate_rematch(session)
        return false unless session.connected?

        send_type = session.host? ? MultiZ::Protocol::Msg::REMATCH_REQ : MultiZ::Protocol::Msg::REMATCH_ACK
        recv_type = session.host? ? MultiZ::Protocol::Msg::REMATCH_ACK : MultiZ::Protocol::Msg::REMATCH_REQ

        want = Helpers.confirm?(MultiZ::I18n.t(:rematch_prompt), session)
        unless session.connected?
          Helpers.show_message(MultiZ::I18n.t(:rematch_declined, session.peer_name))
          return false
        end

        session.send_msg(send_type, { "accept" => !!want })
        return false unless want

        res = Helpers.wait_loop(MultiZ::I18n.t(:rematch_waiting, session.peer_name)) do |_elapsed|
          incoming = session.pop(recv_type)
          next [:ok, incoming] if incoming
          next :disconnected unless session.poll
          incoming = session.pop(recv_type)
          incoming ? [:ok, incoming] : nil
        end

        if res.is_a?(Array) && res[0] == :ok && res[1]["accept"] == true
          return true
        elsif res == :cancelled
          Helpers.show_message(MultiZ::I18n.t(:cancelled))
          return false
        else
          Helpers.show_message(MultiZ::I18n.t(:rematch_declined, session.peer_name))
          return false
        end
      end

      #-------------------------------------------------------------------------
      # Utility helpers
      #-------------------------------------------------------------------------
      def wait_for_message(session, msg_type, message_text, timeout_sec = nil)
        res = Helpers.wait_loop(message_text, timeout_sec) do |_elapsed|
          incoming = session.pop(msg_type)
          next [:ok, incoming] if incoming
          next :disconnected unless session.poll
          incoming = session.pop(msg_type)
          incoming ? [:ok, incoming] : nil
        end

        if res.is_a?(Array) && res[0] == :ok
          return res[1]
        elsif res == :cancelled
          Helpers.show_message(MultiZ::I18n.t(:cancelled))
          return nil
        elsif res == :timeout
          Helpers.show_message(MultiZ::I18n.t(:peer_disconnected, session.peer_name))
          return nil
        else
          Helpers.show_message(MultiZ::I18n.t(:peer_disconnected, session.peer_name))
          return nil
        end
      end

      def prompt_ip
        raw = Helpers.enter_text(MultiZ::I18n.t(:prompt_ip), @config.last_ip.to_s, 64)
        return nil if raw.nil?
        ip = raw.strip
        return nil if ip == ""
        unless ip =~ /\A[A-Za-z0-9.\-]+\z/
          Helpers.show_message(MultiZ::I18n.t(:invalid_ip))
          return nil
        end
        @config.last_ip = ip
        @config.save
        ip
      end

      def prompt_port
        raw = Helpers.enter_text(MultiZ::I18n.t(:prompt_port), @config.last_port.to_s, 6)
        return nil if raw.nil?
        s = raw.strip
        return nil if s == ""
        unless s =~ /\A\d+\z/
          Helpers.show_message(MultiZ::I18n.t(:invalid_port))
          return nil
        end
        port = s.to_i
        if port < 1024 || port > 65535
          Helpers.show_message(MultiZ::I18n.t(:invalid_port))
          return nil
        end
        @config.last_port = port
        @config.save
        port
      end

      def build_local_meta
        @cached_fingerprint ||= MultiZ::Version.compute_fingerprint(".")
        {
          :game_id      => (@adapter ? @adapter.game_id : "essentials_v16"),
          :game_name    => (@adapter ? @adapter.game_name : "Pokemon Essentials"),
          :fingerprint  => @cached_fingerprint,
          :trainer_name => ($Trainer && $Trainer.respond_to?(:name) ? $Trainer.name.to_s : "Player")
        }
      end

      def adapter_extra_rules
        if @adapter && @adapter.respond_to?(:extra_rule_definitions)
          defs = @adapter.extra_rule_definitions
          return defs if defs.is_a?(Array)
        end
        []
      end

      def has_usable_party?(min_count)
        return false unless defined?($Trainer) && $Trainer && $Trainer.respond_to?(:party)
        party = $Trainer.party
        return false unless party.is_a?(Array)
        usable = 0
        party.each do |pkmn|
          next if pkmn.nil?
          is_egg = if pkmn.respond_to?(:egg?)
                     pkmn.egg?
                   elsif pkmn.respond_to?(:isEgg?)
                     pkmn.isEgg?
                   else
                     false
                   end
          usable += 1 unless is_egg
        end
        usable >= min_count
      end

      def yes_no_label(flag)
        flag ? MultiZ::I18n.t(:val_yes) : MultiZ::I18n.t(:val_no)
      end

      def format_level_label(mode)
        case mode.to_s
        when "flat50"  then MultiZ::I18n.t(:val_level_50)
        when "flat100" then MultiZ::I18n.t(:val_level_100)
        else MultiZ::I18n.t(:val_level_actual)
        end
      end

      def format_timer_label(sec)
        s = sec.to_i
        (s <= 0) ? MultiZ::I18n.t(:val_timer_off) : MultiZ::I18n.t(:val_timer_sec, s)
      end

      def format_rules_summary(rules)
        fmt_s   = (rules["format"] == "doubles") ? MultiZ::I18n.t(:val_doubles) : MultiZ::I18n.t(:val_singles)
        ser_s   = (rules["series"] == "bo3") ? "Bo3" : "Bo1"
        fmt_s   = "#{fmt_s} (#{ser_s})"
        lvl_s   = format_level_label(rules["level_mode"])
        bag_s   = yes_no_label(rules["bag_items"])
        prev_s  = if rules["team_preview"]
                    "#{yes_no_label(true)} (#{rules['team_size']}v#{rules['team_size']})"
                  else
                    yes_no_label(false)
                  end
        timer_s = format_timer_label(rules["turn_timer"])

        extra_parts = []
        opts = rules["adapter_options"].is_a?(Hash) ? rules["adapter_options"] : {}
        known_keys = {}
        adapter_extra_rules.each do |defn|
          key = defn[:key].to_s
          known_keys[key] = true
          if opts[key]
            extra_parts << MultiZ::I18n.t(defn[:label_key], yes_no_label(true))
          end
        end
        opts.each do |k, v|
          next if known_keys[k.to_s] || !v
          extra_parts << "#{k}: #{yes_no_label(true)}"
        end
        extra_s = extra_parts.empty? ? "" : "\n#{extra_parts.join(' | ')}"

        MultiZ::I18n.t(:rules_summary, fmt_s, lvl_s, bag_s, prev_s, timer_s, extra_s)
      end

      def apply_indices(party_arr, indices)
        return party_arr unless indices.is_a?(Array) && !indices.empty?
        out = []
        seen = {}
        indices.each do |raw_i|
          i = raw_i.to_i
          next if i < 0 || i >= party_arr.length || seen[i]
          seen[i] = true
          out << party_arr[i]
        end
        out.empty? ? party_arr : out
      end

      def generate_seed
        t = Time.now
        seed = ((t.to_i ^ (t.usec << 10) ^ rand(0x7FFFFFFF)) & 0xFFFFFFFF)
        seed == 0 ? 0x5A17C3D9 : seed
      end
    end
  end
end

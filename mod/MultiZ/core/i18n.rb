#===============================================================================
# MultiZ/core/i18n.rb
# Decoupled ES / EN localization table for MultiZ (reusable across fangames).
#===============================================================================

module MultiZ
  module I18n
    STRINGS = {
      :es => {
        :menu_pvp              => "Combate PvP",
        :menu_pvp_short        => "PvP",
        :title_main            => "Modo PvP Online (Multi-Z v{1})",
        :cmd_host              => "Crear sala (Host)",
        :cmd_join              => "Unirse a sala (Invitado)",
        :cmd_language          => "Idioma: {1}",
        :cmd_cancel            => "Volver",
        :lang_name_es          => "Español",
        :lang_name_en          => "English",
        :err_no_pokemon        => "Necesitas al menos 1 Pokémon en tu equipo para combatir en PvP.",
        :err_need_two_doubles  => "Necesitas al menos 2 Pokémon sanos para un combate Doble.",
        :prompt_port           => "Puerto TCP (ej. 18765):",
        :prompt_ip             => "IP del Host (LAN / Tailscale / Radmin):",
        :invalid_port          => "Puerto inválido (usa un número entre 1024 y 65535).",
        :invalid_ip            => "Dirección IP o host inválido.",
        :host_listening        => "Sala abierta en puerto {1} (anunciada en red local LAN).\nEsperando a tu rival...\n(En Wi-Fi local tu rival te verá sin escribir IP)",
        :guest_connecting      => "Conectando con {1}:{2}...\n(Pulsa B / Esc para cancelar)",
        :connect_failed        => "No se pudo conectar: {1}",
        :host_bind_failed      => "No se pudo abrir el puerto {1}: {2}",
        :cancelled             => "Conexión cancelada.",
        :handshaking           => "Conectado. Verificando versión del juego...",
        :handshake_failed      => "Error en la verificación inicial: {1}",
        :protocol_mismatch     => "Versión del mod incompatible (tú: v{1}, rival: v{2}). Actualizad Multi-Z.",
        :game_mismatch_warn    => "Aviso: distinto juego o versión detectada ({1} vs {2}, hash {3} vs {4}).\nPuede haber desincronizaciones. ¿Continuar igualmente?",
        :connected_to          => "Conectado con {1}.",
        :rules_title           => "Configuración del Combate (Host)",
        :rules_format          => "Formato: {1}",
        :rules_series          => "Serie: {1}",
        :rules_level           => "Nivel: {1}",
        :rules_bag             => "Objetos de mochila: {1}",
        :rules_preview         => "Team Preview: {1}",
        :rules_team_size       => "Tamaño equipo: {1}v{1}",
        :rules_timer           => "Temporizador turno: {1}",
        :rules_inverse         => "Combate Inverso: {1}",
        :rules_no_crits        => "Anticríticos: {1}",
        :rules_start           => ">>> Empezar Combate <<<",
        :rules_disconnect      => "Desconectar",
        :val_singles           => "Individual (1v1)",
        :val_doubles           => "Dobles (2v2)",
        :val_bo1               => "1 combate (Bo1)",
        :val_bo3               => "Al mejor de 3 (Bo3)",
        :val_level_actual      => "Niveles reales",
        :val_level_50          => "Igualado Nv. 50",
        :val_level_100         => "Igualado Nv. 100",
        :val_yes               => "Sí",
        :val_no                => "No",
        :val_timer_off         => "Sin límite",
        :val_timer_sec         => "{1} s",
        :guest_waiting_rules   => "Conectado con {1}.\nEsperando a que el Host configure las reglas...\n(Pulsa B / Esc para salir)",
        :rules_summary         => "Reglas del Host:\n{1} | {2} | Mochila: {3}\nPreview: {4} | Timer: {5}{6}",
        :guest_confirm_rules   => "¿Aceptas estas reglas para empezar?",
        :waiting_peer_ready    => "Esperando a {1}...",
        :team_preview_title    => "Team Preview — Rival: {1}\nElige {2} Pokémon en orden:",
        :team_preview_pick     => "Elige Pokémon #{1} (actual: {2}):",
        :team_preview_done     => "Equipo listo: {1}",
        :waiting_peer_cmd      => "Esperando la decisión de {1}...",
        :waiting_peer_switch   => "Esperando a que {1} elija Pokémon...",
        :timer_remaining       => "Tiempo: {1}s",
        :timer_expired         => "¡Se acabó el tiempo! Se elige una acción automática.",
        :forfeit_confirm       => "¿Seguro que quieres rendirte en este combate PvP?",
        :you_forfeited         => "Te has rendido en el combate PvP.",
        :peer_forfeited        => "¡{1} se ha rendido! Has ganado el combate.",
        :peer_disconnected     => "Se perdió la conexión con {1}. Tu equipo ha sido restaurado sin cambios.",
        :desync_detected       => "¡Desincronización detectada en el turno {1}!\nSe guardó un log en MultiZ/logs/.\nEl combate terminará de forma segura y tu partida queda intacta.",
        :battle_win            => "¡Victoria contra {1}!",
        :battle_lose           => "Derrota contra {1}.",
        :battle_draw           => "El combate contra {1} terminó en empate.",
        :series_next_game      => "Marcador Bo3: Tú {1} - {2} {3}\nSiguiente combate (#{4})...",
        :series_win            => "¡Ganaste la serie Bo3 ({1} - {2}) contra {3}!",
        :series_lose           => "Perdiste la serie Bo3 ({1} - {2}) contra {3}.",
        :series_draw_replay    => "Empate en el combate. Marcador Bo3: Tú {1} - {2} {3}. ¡Se repite!",
        :rematch_prompt        => "¿Quieres jugar una revancha sin desconectar?",
        :rematch_waiting       => "Esperando respuesta de revancha de {1}...",
        :rematch_declined      => "{1} ha cerrado la sala. Volviendo al mapa.",
        :sandbox_restored      => "Tu equipo y tu partida han vuelto exactamente a su estado anterior."
      },
      :en => {
        :menu_pvp              => "PvP Battle",
        :menu_pvp_short        => "PvP",
        :title_main            => "Online PvP Mode (Multi-Z v{1})",
        :cmd_host              => "Host Room",
        :cmd_join              => "Join Room (Guest)",
        :cmd_language          => "Language: {1}",
        :cmd_cancel            => "Back",
        :lang_name_es          => "Español",
        :lang_name_en          => "English",
        :err_no_pokemon        => "You need at least 1 Pokémon in your party to play PvP.",
        :err_need_two_doubles  => "You need at least 2 healthy Pokémon for a Double Battle.",
        :prompt_port           => "TCP Port (e.g. 18765):",
        :prompt_ip             => "Host IP (LAN / Tailscale / Radmin):",
        :invalid_port          => "Invalid port (use a number between 1024 and 65535).",
        :invalid_ip            => "Invalid IP address or hostname.",
        :host_listening        => "Room open on port {1} (broadcasting on local LAN).\nWaiting for your opponent...\n(On local Wi-Fi your peer will see you automatically)",
        :guest_connecting      => "Connecting to {1}:{2}...\n(Press B / Esc to cancel)",
        :connect_failed        => "Could not connect: {1}",
        :host_bind_failed      => "Could not open port {1}: {2}",
        :cancelled             => "Connection cancelled.",
        :handshaking           => "Connected. Checking game version...",
        :handshake_failed      => "Handshake failed: {1}",
        :protocol_mismatch     => "Incompatible mod version (you: v{1}, peer: v{2}). Please update Multi-Z.",
        :game_mismatch_warn    => "Warning: different game or version detected ({1} vs {2}, hash {3} vs {4}).\nDesyncs may occur. Continue anyway?",
        :connected_to          => "Connected with {1}.",
        :rules_title           => "Battle Rules Setup (Host)",
        :rules_format          => "Format: {1}",
        :rules_series          => "Series: {1}",
        :rules_level           => "Level: {1}",
        :rules_bag             => "Bag Items: {1}",
        :rules_preview         => "Team Preview: {1}",
        :rules_team_size       => "Team Size: {1}v{1}",
        :rules_timer           => "Turn Timer: {1}",
        :rules_inverse         => "Inverse Battle: {1}",
        :rules_no_crits        => "No Crits: {1}",
        :rules_start           => ">>> Start Battle <<<",
        :rules_disconnect      => "Disconnect",
        :val_singles           => "Singles (1v1)",
        :val_doubles           => "Doubles (2v2)",
        :val_bo1               => "Single Game (Bo1)",
        :val_bo3               => "Best of 3 (Bo3)",
        :val_level_actual      => "Actual Levels",
        :val_level_50          => "Flat Lv. 50",
        :val_level_100         => "Flat Lv. 100",
        :val_yes               => "Yes",
        :val_no                => "No",
        :val_timer_off         => "Off",
        :val_timer_sec         => "{1}s",
        :guest_waiting_rules   => "Connected with {1}.\nWaiting for Host to configure battle rules...\n(Press B / Esc to leave)",
        :rules_summary         => "Host Rules:\n{1} | {2} | Bag: {3}\nPreview: {4} | Timer: {5}{6}",
        :guest_confirm_rules   => "Accept these rules and start?",
        :waiting_peer_ready    => "Waiting for {1}...",
        :team_preview_title    => "Team Preview — Opponent: {1}\nPick {2} Pokémon in order:",
        :team_preview_pick     => "Pick Pokémon #{1} (current: {2}):",
        :team_preview_done     => "Team ready: {1}",
        :waiting_peer_cmd      => "Waiting for {1}'s move...",
        :waiting_peer_switch   => "Waiting for {1} to switch...",
        :timer_remaining       => "Time: {1}s",
        :timer_expired         => "Time expired! Choosing an automatic action.",
        :forfeit_confirm       => "Are you sure you want to forfeit this PvP battle?",
        :you_forfeited         => "You forfeited the PvP battle.",
        :peer_forfeited        => "{1} forfeited! You win the battle.",
        :peer_disconnected     => "Lost connection to {1}. Your party was restored untouched.",
        :desync_detected       => "Desync detected on turn {1}!\nDiagnostic log saved in MultiZ/logs/.\nEnding safely with both saves intact.",
        :battle_win            => "Victory against {1}!",
        :battle_lose           => "Defeat against {1}.",
        :battle_draw           => "The battle against {1} ended in a draw.",
        :series_next_game      => "Bo3 Score: You {1} - {2} {3}\nStarting Game #{4}...",
        :series_win            => "You won the Bo3 series ({1} - {2}) against {3}!",
        :series_lose           => "You lost the Bo3 series ({1} - {2}) against {3}.",
        :series_draw_replay    => "Game ended in a draw. Bo3 Score: You {1} - {2} {3}. Replaying!",
        :rematch_prompt        => "Play a rematch without disconnecting?",
        :rematch_waiting       => "Waiting for {1}'s rematch response...",
        :rematch_declined      => "{1} closed the room. Returning to map.",
        :sandbox_restored      => "Your party and save state were restored untouched."
      }
    }

    @lang = :es

    def self.lang
      @lang
    end

    def self.lang=(code)
      sym = code.to_s.downcase.to_sym
      @lang = STRINGS.key?(sym) ? sym : :es
    end

    def self.toggle_lang!
      @lang = (@lang == :es) ? :en : :es
    end

    def self.t(key, *args)
      table = STRINGS[@lang] || STRINGS[:es]
      str = table[key] || STRINGS[:es][key] || key.to_s
      out = str.dup
      args.each_with_index do |val, idx|
        out.gsub!("{#{idx + 1}}", val.to_s)
      end
      out
    end
  end
end

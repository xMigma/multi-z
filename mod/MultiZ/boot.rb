#===============================================================================
# MultiZ/boot.rb
# Non-invasive customScript entrypoint for mkxp / mkxp-z.
# Loads the game's unmodified Data/Scripts.rxdata, injects MultiZ/loader.rb
# right before the final "Main" script, and then executes Main.
# Compatible with Ruby 1.8.7 (mkxp-z) and Ruby 2.x/3.x.
#===============================================================================

module MultiZBoot
  def self.read_scripts_path
    default_path = "Data/Scripts.rxdata"
    return default_path unless File.exist?("Game.ini")
    begin
      File.open("Game.ini", "r") do |f|
        f.each_line do |line|
          if line =~ /^\s*Scripts\s*=\s*(.+?)\s*$/i
            path = $1.gsub("\\", "/")
            return path if File.exist?(path)
          end
        end
      end
    rescue Exception
      # Fall back to default
    end
    default_path
  end

  def self.log_boot_error(context, err)
    begin
      Dir.mkdir("MultiZ") unless File.directory?("MultiZ")
      Dir.mkdir("MultiZ/logs") unless File.directory?("MultiZ/logs")
      File.open("MultiZ/logs/boot_error.log", "a") do |f|
        f.puts "[#{Time.now}] #{context}: #{err.class}: #{err.message}"
        if err.backtrace
          err.backtrace.each { |line| f.puts "  #{line}" }
        end
        f.puts ""
      end
    rescue Exception
      # Ignore logging failures
    end
  end

  def self.run
    scripts_path = read_scripts_path
    scripts = load_data(scripts_path)

    # Populate $RGSS_SCRIPTS in standard RGSS format: [id, name, zlib_code, source]
    $RGSS_SCRIPTS = scripts
    last_idx = scripts.length - 1

    # Evaluate every game script except the final Main script
    i = 0
    while i < last_idx
      entry = scripts[i]
      src = Zlib::Inflate.inflate(entry[2])
      entry[3] = src
      section_name = sprintf("Section%03d", i)
      eval(src, TOPLEVEL_BINDING, section_name, 1)
      i += 1
    end

    # Inject MultiZ mod before Main launches the title loop
    loader_path = File.join(File.dirname(__FILE__), "loader.rb")
    if File.exist?(loader_path)
      begin
        load(loader_path)
      rescue Exception => e
        log_boot_error("MultiZ loader", e)
        if defined?(Kernel) && Kernel.respond_to?(:pbMessage)
          begin
            Kernel.pbMessage("MultiZ failed to load: #{e.message}. Check MultiZ/logs/boot_error.log")
          rescue Exception
          end
        end
      end
    end

    # Execute the game's original Main script
    if last_idx >= 0
      main_entry = scripts[last_idx]
      main_src = Zlib::Inflate.inflate(main_entry[2])
      main_entry[3] = main_src
      eval(main_src, TOPLEVEL_BINDING, sprintf("Section%03d", last_idx), 1)
    end
  end
end

MultiZBoot.run

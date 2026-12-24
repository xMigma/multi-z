#===============================================================================
# MultiZ/preload.rb
# Non-invasive preloadScript hook for mkxp / mkxp-z.
# Lets mkxp-z run its 100% native Data/Scripts.rxdata boot (preserving $MKXP,
# exact screen resolution / scaling, VWrap super-tilemap, and $RGSS_SCRIPTS),
# then injects MultiZ/loader.rb once all game scripts have finished loading.
# Compatible with Ruby 1.8.7 (mkxp-z) and Ruby 2.x/3.x.
#===============================================================================

module MultiZPreload
  @loaded = false

  def self.try_load!
    return if @loaded
    return unless defined?(Scene_Map) || defined?(PokeBattle_Battle) || defined?(DP_PauseMenu)
    @loaded = true
    begin
      loader_path = File.join(File.dirname(__FILE__), "loader.rb")
      load(loader_path) if File.exist?(loader_path)
    rescue Exception => e
      begin
        Dir.mkdir("MultiZ") unless File.directory?("MultiZ")
        Dir.mkdir("MultiZ/logs") unless File.directory?("MultiZ/logs")
        File.open("MultiZ/logs/boot_error.log", "a") do |f|
          f.puts "[#{Time.now}] MultiZ preload/loader error: #{e.class}: #{e.message}"
          if e.backtrace
            e.backtrace.each { |line| f.puts "  #{line}" }
          end
          f.puts ""
        end
      rescue Exception
      end
    end
  end
end

if defined?(Graphics)
  module Graphics
    class << self
      unless method_defined?(:multiz_orig_transition)
        alias multiz_orig_transition transition
        def transition(*args)
          MultiZPreload.try_load!
          multiz_orig_transition(*args)
        end
      end

      unless method_defined?(:multiz_orig_freeze)
        alias multiz_orig_freeze freeze
        def freeze(*args)
          MultiZPreload.try_load!
          multiz_orig_freeze(*args)
        end
      end
    end
  end
end

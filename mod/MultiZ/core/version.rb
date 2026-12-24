#===============================================================================
# MultiZ/core/version.rb
# Protocol constants and lightweight game data fingerprinting for handshake.
#===============================================================================

require 'zlib' unless defined?(Zlib)

module MultiZ
  module Version
    MOD_VERSION      = "0.1.0"
    PROTOCOL_VERSION = 1
    DEFAULT_PORT     = 18765

    # Files hashed to detect game/patch mismatches between Host and Guest.
    FINGERPRINT_CANDIDATES = [
      "Data/Scripts.rxdata",
      "Data/attacksRS.dat",
      "Data/dexdata.dat",
      "Data/items.dat",
      "Data/types.dat",
      "Data/evolutions.dat",
      "Data/moves.dat",
      "Data/species.dat"
    ]

    def self.compute_fingerprint(base_dir = ".")
      crc = 0
      matched = []
      FINGERPRINT_CANDIDATES.each do |rel|
        full = File.join(base_dir, rel)
        next unless File.file?(full)
        size = File.size(full)
        matched << "#{rel}:#{size}"
        crc = Zlib.crc32("#{rel}:#{size}", crc)
        begin
          File.open(full, "rb") do |f|
            # Hash head + mid + tail chunks (fast even on large files, catches script/data patches)
            chunk = f.read(16384)
            crc = Zlib.crc32(chunk, crc) if chunk
            if size > 32768
              f.seek(size / 2)
              mid = f.read(16384)
              crc = Zlib.crc32(mid, crc) if mid
            end
            if size > 16384
              f.seek([size - 16384, 0].max)
              tail = f.read(16384)
              crc = Zlib.crc32(tail, crc) if tail
            end
          end
        rescue Exception
          # Ignore unreadable files
        end
      end
      sprintf("%08x", crc & 0xFFFFFFFF)
    end
  end
end

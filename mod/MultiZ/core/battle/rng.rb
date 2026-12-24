#===============================================================================
# MultiZ/core/battle/rng.rb
# Deterministic 32-bit Xorshift PRNG synchronized by Host seed, plus temporary
# Kernel#rand interception so stray rand() calls cannot desync PvP battles.
#===============================================================================

module MultiZ
  module Battle
    class RNG
      DEFAULT_SEED = 0x9E3779B9
      UINT32_MASK  = 0xFFFFFFFF
      UINT32_DIV   = 4294967296.0

      attr_reader :seed, :state, :calls

      def initialize(seed)
        s = seed.to_i & UINT32_MASK
        s = DEFAULT_SEED if s == 0
        @seed  = s
        @state = s
        @calls = 0
      end

      def next_uint32
        x = @state
        x ^= (x << 13) & UINT32_MASK
        x ^= (x >> 17)
        x ^= (x << 5) & UINT32_MASK
        x = DEFAULT_SEED if x == 0
        @state = x
        @calls += 1
        x
      end

      def rand(max = nil)
        if max.nil? || max == 0
          return next_uint32 / UINT32_DIV
        elsif max.is_a?(Integer) && max > 0
          return next_uint32 % max
        else
          n = max.to_i
          return 0 if n <= 0
          return next_uint32 % n
        end
      end

      # Generate a fresh non-zero 32-bit seed (used by Host before battle start).
      def self.generate_seed
        t = (Time.now.to_f * 1000000.0).to_i
        r = Kernel.rand(0x7FFFFFFF)
        s = ((t ^ (r << 1) ^ (r >> 3)) & UINT32_MASK)
        s == 0 ? DEFAULT_SEED : s
      end

      @active_rng = nil
      @rand_depth = 0

      def self.active_rng
        @active_rng
      end

      # Temporarily routes Kernel#rand and Kernel.rand to rng.rand(max) so
      # any stray rand(...) calls inside Essentials or fangame scripts stay
      # deterministic across Host and Guest. Supports nesting and always
      # restores original rand in ensure.
      def self.with_deterministic_kernel_rand(rng)
        prev_rng = @active_rng
        @active_rng = rng
        install_kernel_rand_hook! if @rand_depth == 0
        @rand_depth += 1
        begin
          yield
        ensure
          @rand_depth -= 1
          @active_rng = prev_rng
          uninstall_kernel_rand_hook! if @rand_depth <= 0
        end
      end

      def self.install_kernel_rand_hook!
        ::Kernel.module_eval do
          unless method_defined?(:multiz_orig_rand) || private_method_defined?(:multiz_orig_rand)
            alias_method :multiz_orig_rand, :rand
            define_method(:rand) do |*args|
              active = MultiZ::Battle::RNG.active_rng
              if active
                active.rand(args.empty? ? nil : args[0])
              else
                multiz_orig_rand(*args)
              end
            end
            private :rand
          end
        end

        class << ::Kernel
          unless method_defined?(:multiz_orig_rand)
            alias_method :multiz_orig_rand, :rand
            define_method(:rand) do |*args|
              active = MultiZ::Battle::RNG.active_rng
              if active
                active.rand(args.empty? ? nil : args[0])
              else
                multiz_orig_rand(*args)
              end
            end
          end
        end
      end

      def self.uninstall_kernel_rand_hook!
        @rand_depth = 0
        @active_rng = nil

        ::Kernel.module_eval do
          if method_defined?(:multiz_orig_rand) || private_method_defined?(:multiz_orig_rand)
            alias_method :rand, :multiz_orig_rand
            private :rand
            remove_method :multiz_orig_rand
          end
        end

        class << ::Kernel
          if method_defined?(:multiz_orig_rand)
            alias_method :rand, :multiz_orig_rand
            remove_method :multiz_orig_rand
          end
        end
      end
    end
  end
end

#===============================================================================
# MultiZ/core/compat.rb
# Ruby 1.8.7 & Ruby 3.x compatibility utilities + pure-Ruby JSON codec.
#===============================================================================

module MultiZ
  def self.root_dir
    @root_dir ||= File.expand_path("..", File.dirname(__FILE__))
  end

  def self.bytesize(str)
    str.respond_to?(:bytesize) ? str.bytesize : str.length
  end

  def self.byteslice(str, start, len)
    if str.respond_to?(:byteslice)
      str.byteslice(start, len)
    else
      str[start, len]
    end
  end

  def self.binary_string(str = "")
    s = str.to_s.dup
    s.force_encoding("ASCII-8BIT") if s.respond_to?(:force_encoding)
    s
  end

  def self.utf8_string(str)
    s = str.to_s.dup
    s.force_encoding("UTF-8") if s.respond_to?(:force_encoding)
    s
  end

  def self.now
    Time.now.to_f
  end

  def self.mkdir_p(path)
    parts = path.gsub("\\", "/").split("/")
    cur = path.start_with?("/") ? "/" : ""
    parts.each do |part|
      next if part.nil? || part == ""
      cur = (cur == "" || cur == "/") ? "#{cur}#{part}" : "#{cur}/#{part}"
      Dir.mkdir(cur) unless File.directory?(cur)
    end
  end

  def self.log_dir
    dir = File.join(root_dir, "logs")
    mkdir_p(dir)
    dir
  end

  def self.log(message, filename = "multiz.log")
    begin
      path = File.join(log_dir, filename)
      File.open(path, "a") do |f|
        f.puts "[#{Time.now.strftime('%Y-%m-%d %H:%M:%S')}] #{message}"
      end
    rescue Exception
      # Never crash gameplay because of logging
    end
  end

  # Pure-Ruby JSON encoder/decoder compatible with Ruby 1.8.7 and Ruby 3.x.
  # Supports Hash (string/symbol keys -> string keys on decode), Array, String,
  # Integer, Float, TrueClass, FalseClass, NilClass.
  module JSON
    class ParseError < StandardError; end

    ESCAPE_MAP = {
      '"'  => '\\"',
      '\\' => '\\\\',
      "\b" => '\\b',
      "\f" => '\\f',
      "\n" => '\\n',
      "\r" => '\\r',
      "\t" => '\\t'
    }

    def self.dump(obj)
      case obj
      when nil
        "null"
      when true
        "true"
      when false
        "false"
      when Integer
        obj.to_s
      when Float
        if obj.nan? || obj.infinite?
          "null"
        else
          obj.to_s
        end
      when Symbol
        dump_string(obj.to_s)
      when String
        dump_string(obj)
      when Array
        "[" + obj.map { |v| dump(v) }.join(",") + "]"
      when Hash
        pairs = []
        obj.each do |k, v|
          pairs << "#{dump_string(k.to_s)}:#{dump(v)}"
        end
        "{" + pairs.join(",") + "}"
      else
        dump_string(obj.to_s)
      end
    end

    def self.dump_string(str)
      s = str.to_s
      out = '"'
      i = 0
      len = MultiZ.bytesize(s)
      while i < len
        byte = s.respond_to?(:getbyte) ? s.getbyte(i) : s[i]
        ch = MultiZ.byteslice(s, i, 1)
        if ESCAPE_MAP.key?(ch)
          out << ESCAPE_MAP[ch]
        elsif byte < 0x20
          out << sprintf("\\u%04x", byte)
        else
          out << ch
        end
        i += 1
      end
      out << '"'
      out
    end

    def self.parse(str)
      raise ParseError.new("Input is nil") if str.nil?
      parser = Parser.new(str.to_s)
      val = parser.parse_value
      parser.skip_ws
      raise ParseError.new("Trailing characters at pos #{parser.pos}") unless parser.eof?
      val
    end

    class Parser
      attr_reader :pos

      def initialize(str)
        @str = str
        @len = MultiZ.bytesize(str)
        @pos = 0
      end

      def eof?
        @pos >= @len
      end

      def peek_byte
        return nil if @pos >= @len
        @str.respond_to?(:getbyte) ? @str.getbyte(@pos) : @str[@pos]
      end

      def skip_ws
        while @pos < @len
          b = peek_byte
          if b == 32 || b == 9 || b == 10 || b == 13
            @pos += 1
          else
            break
          end
        end
      end

      def parse_value
        skip_ws
        b = peek_byte
        raise ParseError.new("Unexpected EOF") if b.nil?
        case b
        when 123 # '{'
          parse_object
        when 91  # '['
          parse_array
        when 34  # '"'
          parse_string
        when 116 # 't'
          expect_literal("true", true)
        when 102 # 'f'
          expect_literal("false", false)
        when 110 # 'n'
          expect_literal("null", nil)
        when 45, 48..57 # '-', '0'..'9'
          parse_number
        else
          raise ParseError.new("Unexpected byte #{b} at pos #{@pos}")
        end
      end

      def expect_literal(lit, val)
        slice = MultiZ.byteslice(@str, @pos, lit.length)
        if slice == lit
          @pos += lit.length
          return val
        end
        raise ParseError.new("Expected #{lit} at pos #{@pos}")
      end

      def parse_object
        @pos += 1 # '{'
        obj = {}
        skip_ws
        if peek_byte == 125 # '}'
          @pos += 1
          return obj
        end
        loop do
          skip_ws
          raise ParseError.new("Expected string key at pos #{@pos}") unless peek_byte == 34
          key = parse_string
          skip_ws
          raise ParseError.new("Expected ':' at pos #{@pos}") unless peek_byte == 58
          @pos += 1
          obj[key] = parse_value
          skip_ws
          b = peek_byte
          if b == 44 # ','
            @pos += 1
          elsif b == 125 # '}'
            @pos += 1
            return obj
          else
            raise ParseError.new("Expected ',' or '}' at pos #{@pos}")
          end
        end
      end

      def parse_array
        @pos += 1 # '['
        arr = []
        skip_ws
        if peek_byte == 93 # ']'
          @pos += 1
          return arr
        end
        loop do
          arr << parse_value
          skip_ws
          b = peek_byte
          if b == 44 # ','
            @pos += 1
          elsif b == 93 # ']'
            @pos += 1
            return arr
          else
            raise ParseError.new("Expected ',' or ']' at pos #{@pos}")
          end
        end
      end

      def parse_string
        @pos += 1 # '"'
        out = ""
        while @pos < @len
          b = peek_byte
          if b == 34 # '"'
            @pos += 1
            return MultiZ.utf8_string(out)
          elsif b == 92 # '\\'
            @pos += 1
            esc = peek_byte
            raise ParseError.new("Unterminated escape at pos #{@pos}") if esc.nil?
            @pos += 1
            case esc
            when 34  then out << '"'
            when 92  then out << '\\'
            when 47  then out << '/'
            when 98  then out << "\b"
            when 102 then out << "\f"
            when 110 then out << "\n"
            when 114 then out << "\r"
            when 116 then out << "\t"
            when 117 # 'u'
              hex = MultiZ.byteslice(@str, @pos, 4)
              raise ParseError.new("Invalid unicode escape at pos #{@pos}") unless hex && hex =~ /\A[0-9a-fA-F]{4}\z/
              @pos += 4
              code = hex.to_i(16)
              out << encode_utf8(code)
            else
              raise ParseError.new("Unknown escape byte #{esc} at pos #{@pos}")
            end
          else
            out << MultiZ.byteslice(@str, @pos, 1)
            @pos += 1
          end
        end
        raise ParseError.new("Unterminated string")
      end

      def encode_utf8(code)
        if code < 0x80
          [code].pack("C")
        elsif code < 0x800
          [0xC0 | (code >> 6), 0x80 | (code & 0x3F)].pack("CC")
        else
          [0xE0 | (code >> 12), 0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F)].pack("CCC")
        end
      end

      def parse_number
        start = @pos
        @pos += 1 if peek_byte == 45 # '-'
        raise ParseError.new("Invalid number at pos #{@pos}") unless digit?(peek_byte)
        if peek_byte == 48 # '0'
          @pos += 1
        else
          @pos += 1 while digit?(peek_byte)
        end
        is_float = false
        if peek_byte == 46 # '.'
          is_float = true
          @pos += 1
          raise ParseError.new("Invalid fraction at pos #{@pos}") unless digit?(peek_byte)
          @pos += 1 while digit?(peek_byte)
        end
        b = peek_byte
        if b == 101 || b == 69 # 'e' / 'E'
          is_float = true
          @pos += 1
          @pos += 1 if peek_byte == 43 || peek_byte == 45
          raise ParseError.new("Invalid exponent at pos #{@pos}") unless digit?(peek_byte)
          @pos += 1 while digit?(peek_byte)
        end
        raw = MultiZ.byteslice(@str, start, @pos - start)
        is_float ? raw.to_f : raw.to_i
      end

      def digit?(b)
        !b.nil? && b >= 48 && b <= 57
      end
    end
  end
end

#!/usr/bin/env ruby
#===============================================================================
# tests/check_ruby18_syntax.rb
# Lints all mod/MultiZ/**/*.rb files for:
#   1. Valid Ruby syntax (`ruby -c`)
#   2. Forbidden Ruby 1.9+ constructs outside strings/comments/regexes:
#      - New hash / keyword arg syntax (`foo: bar`)
#      - Stabby lambdas (`->`)
#      - Safe navigation operator (`&.`)
#      - `require_relative`
#      - Symbol array literals (`%i[...]`, `%I[...]`)
# Zero external dependencies. Works on Ruby 1.8.7 and Ruby 3.x.
#===============================================================================

require 'rbconfig'

REPO_ROOT = File.expand_path("..", File.dirname(__FILE__))
MOD_GLOB  = File.join(REPO_ROOT, "mod", "MultiZ", "**", "*.rb")
RUBY_BIN  = File.join(RbConfig::CONFIG["bindir"], RbConfig::CONFIG["ruby_install_name"])

# Replaces string literals, regex literals, comments, and heredoc bodies with
# spaces while preserving newlines (so line numbers remain exact) and keeping
# code inside `#{...}` string interpolations intact.
def strip_literals_and_comments(src)
  out = ""
  i = 0
  n = src.length
  heredoc_queue = [] # array of [end_delim, allow_indent]

  # Track previous significant token to disambiguate regex `/` vs division `/`
  regex_allowed = true
  last_word = ""

  regex_keywords = {
    "if" => true, "unless" => true, "while" => true, "until" => true,
    "when" => true, "and" => true, "or" => true, "not" => true,
    "return" => true, "then" => true, "else" => true, "elsif" => true,
    "do" => true, "in" => true, "case" => true, "begin" => true,
    "rescue" => true, "ensure" => true
  }

  # Stack of interpolation brace depths (when inside "#{...}")
  interp_stack = []

  while i < n
    ch = src[i, 1]

    # End of line: consume any queued heredocs
    if ch == "\n"
      out << "\n"
      i += 1
      unless heredoc_queue.empty?
        heredoc_queue.each do |delim, allow_indent|
          while i < n
            nl = src.index("\n", i)
            line_end = nl ? nl : n
            line = src[i, line_end - i].sub(/\r\z/, "")
            i = nl ? (nl + 1) : n
            out << "\n" if nl
            matched = allow_indent ? (line.strip == delim) : (line == delim)
            break if matched
          end
        end
        heredoc_queue.clear
      end
      next
    end

    # Closing brace of `#{...}` interpolation resumes double-quoted string
    if ch == "}" && !interp_stack.empty? && interp_stack.last == 0
      interp_stack.pop
      out << " "
      i += 1
      # Continue scanning enclosing double-quoted string
      while i < n
        c2 = src[i, 1]
        if c2 == "\\" && i + 1 < n
          out << (src[i + 1, 1] == "\n" ? "\n" : "  ")
          i += 2
        elsif c2 == "#" && src[i + 1, 1] == "{"
          interp_stack.push(0)
          out << "  "
          i += 2
          regex_allowed = true
          break
        elsif c2 == '"'
          out << " "
          i += 1
          regex_allowed = false
          break
        elsif c2 == "\n"
          out << "\n"
          i += 1
        else
          out << " "
          i += 1
        end
      end
      next
    end

    # Line comment
    if ch == "#"
      while i < n && src[i, 1] != "\n"
        out << " "
        i += 1
      end
      next
    end

    # Single-quoted string
    if ch == "'"
      out << " "
      i += 1
      while i < n
        c2 = src[i, 1]
        if c2 == "\\" && i + 1 < n
          out << (src[i + 1, 1] == "\n" ? "\n" : "  ")
          i += 2
        elsif c2 == "'"
          out << " "
          i += 1
          break
        elsif c2 == "\n"
          out << "\n"
          i += 1
        else
          out << " "
          i += 1
        end
      end
      regex_allowed = false
      last_word = ""
      next
    end

    # Double-quoted string
    if ch == '"'
      out << " "
      i += 1
      while i < n
        c2 = src[i, 1]
        if c2 == "\\" && i + 1 < n
          out << (src[i + 1, 1] == "\n" ? "\n" : "  ")
          i += 2
        elsif c2 == "#" && src[i + 1, 1] == "{"
          interp_stack.push(0)
          out << "  "
          i += 2
          regex_allowed = true
          break
        elsif c2 == '"'
          out << " "
          i += 1
          regex_allowed = false
          break
        elsif c2 == "\n"
          out << "\n"
          i += 1
        else
          out << " "
          i += 1
        end
      end
      last_word = ""
      next
    end

    # Percent literals: %w[...], %q(...), %r{...}, %Q[...], etc.
    # NOTE: Keep %i / %I untouched so the linter rule catches them!
    if ch == "%" && i + 2 < n && src[i + 1, 1] =~ /[qQwWrxs]/ && src[i + 2, 1] =~ /[\[\(\{\<\|\/!~]/
      open_d = src[i + 2, 1]
      close_d = { "[" => "]", "(" => ")", "{" => "}", "<" => ">" }[open_d] || open_d
      nested = (open_d != close_d)
      depth = 1
      out << "   "
      i += 3
      while i < n && depth > 0
        c2 = src[i, 1]
        if c2 == "\\" && i + 1 < n
          out << (src[i + 1, 1] == "\n" ? "\n" : "  ")
          i += 2
        elsif nested && c2 == open_d
          depth += 1
          out << " "
          i += 1
        elsif c2 == close_d
          depth -= 1
          out << " "
          i += 1
        elsif c2 == "\n"
          out << "\n"
          i += 1
        else
          out << " "
          i += 1
        end
      end
      regex_allowed = false
      last_word = ""
      next
    end

    # Heredoc start: <<EOF, <<-EOF, <<~EOF, <<'EOF', <<"EOF"
    if ch == "<" && src[i + 1, 1] == "<" && regex_allowed
      rest = src[i, 64]
      if rest =~ /\A<<([-~])?(['"]?)([A-Za-z_][A-Za-z0-9_]*)\2/
        allow_indent = !$1.nil?
        delim = $3
        matched_len = $&.length
        heredoc_queue << [delim, allow_indent]
        out << (" " * matched_len)
        i += matched_len
        regex_allowed = false
        last_word = ""
        next
      end
    end

    # Regex literal `/.../`
    if ch == "/" && regex_allowed
      out << " "
      i += 1
      in_class = false
      while i < n
        c2 = src[i, 1]
        if c2 == "\\" && i + 1 < n
          out << (src[i + 1, 1] == "\n" ? "\n" : "  ")
          i += 2
        elsif c2 == "[" && !in_class
          in_class = true
          out << " "
          i += 1
        elsif c2 == "]" && in_class
          in_class = false
          out << " "
          i += 1
        elsif c2 == "/" && !in_class
          out << " "
          i += 1
          while i < n && src[i, 1] =~ /[imxouesn]/
            out << " "
            i += 1
          end
          break
        elsif c2 == "\n"
          out << "\n"
          i += 1
        else
          out << " "
          i += 1
        end
      end
      regex_allowed = false
      last_word = ""
      next
    end

    # Track nested `{` / `}` inside `#{...}` interpolations
    if ch == "{" && !interp_stack.empty?
      interp_stack[-1] += 1
    elsif ch == "}" && !interp_stack.empty?
      interp_stack[-1] -= 1
    end

    # Track identifiers / punctuation for regex_allowed
    if ch =~ /[A-Za-z0-9_]/
      word = ""
      while i < n && src[i, 1] =~ /[A-Za-z0-9_]/
        word << src[i, 1]
        out << src[i, 1]
        i += 1
      end
      last_word = word
      regex_allowed = !!regex_keywords[word]
      next
    elsif ch =~ /[ \t\r]/
      out << ch
      i += 1
      next
    else
      out << ch
      if ch =~ /[\(\[\{,;=~!\?:&\|\+\-\*<>\^]/
        regex_allowed = true
      elsif ch =~ /[\)\]\}\.]/
        regex_allowed = false
      end
      last_word = ""
      i += 1
    end
  end

  out
end

def check_file(path)
  errors = []

  # 1. Syntax check with ruby -c
  cmd = "\"#{RUBY_BIN}\" -c \"#{path}\" 2>&1"
  output = `#{cmd}`
  if !$?.success?
    errors << "ruby -c syntax error: #{output.strip}"
  end

  # 2. Ruby 1.9+ construct check outside strings/comments/regexes
  raw = File.open(path, "rb") { |f| f.read }
  stripped = strip_literals_and_comments(raw)
  raw_lines = raw.split(/\r?\n/, -1)
  stripped_lines = stripped.split(/\r?\n/, -1)

  stripped_lines.each_with_index do |line, idx|
    lineno = idx + 1
    orig = (raw_lines[idx] || "").strip

    # New hash / keyword arg syntax: `key: val` (avoid `::`, `:=`, `:sym`, ternary `? a : b`)
    scan_pos = 0
    while (m = line.match(/(?:^|[\s,(\[{])([a-zA-Z_][a-zA-Z0-9_]*):(?![:=])/, scan_pos))
      prefix = line[0, m.begin(0)]
      # Skip if preceded by an unmatched ternary `?` on the same line
      ternary_qs = prefix.scan(/\s\?(?:\s|$)/).length
      ternary_cs = prefix.scan(/\s:(?:\s|$)/).length
      if ternary_qs <= ternary_cs
        errors << "Line #{lineno}: Ruby 1.9+ hash/kwarg syntax `#{m[1]}:` -> #{orig}"
      end
      scan_pos = m.end(0)
    end

    # Stabby lambda `->`
    if line =~ /->/
      errors << "Line #{lineno}: Ruby 1.9+ stabby lambda `->` -> #{orig}"
    end

    # Safe navigation `&.`
    if line =~ /&\./
      errors << "Line #{lineno}: Ruby 2.3+ safe navigation `&.` -> #{orig}"
    end

    # require_relative
    if line =~ /\brequire_relative\b/
      errors << "Line #{lineno}: Ruby 1.9+ `require_relative` -> #{orig}"
    end

    # %i[...] / %I[...] symbol array literals
    if line =~ /%[iI][\[\(\{\<\|\/!~]/
      errors << "Line #{lineno}: Ruby 2.0+ symbol array literal `%i`/`%I` -> #{orig}"
    end
  end

  errors
end

files = Dir.glob(MOD_GLOB).sort
if files.empty?
  $stderr.puts "FAIL: No .rb files found under #{MOD_GLOB}"
  exit 1
end

passed = 0
failed = 0

puts "=== Multi-Z Ruby 1.8.7 Syntax & Compatibility Check ==="
files.each do |file|
  rel = file.sub(/\A#{Regexp.escape(REPO_ROOT)}\/?/, "")
  errs = check_file(file)
  if errs.empty?
    passed += 1
    puts "  [PASS] #{rel}"
  else
    failed += 1
    puts "  [FAIL] #{rel}"
    errs.each { |e| puts "         - #{e}" }
  end
end

puts ""
puts "Summary: PASS=#{passed} FAIL=#{failed} TOTAL=#{files.length}"
exit(failed == 0 ? 0 : 1)

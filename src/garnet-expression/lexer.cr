module Garnet::Expression
  # One token of source text.
  struct Token
    enum Kind
      Int
      Float
      String
      Color
      Ident
      LParen
      RParen
      LBracket
      RBracket
      Comma
      Dot
      Question
      QuestionQuestion
      Colon
      ColonColon
      Plus
      Minus
      Star
      Slash
      SlashSlash
      Percent
      Caret
      EqEq
      NotEq
      Less
      LessEq
      Greater
      GreaterEq
      AndAnd
      OrOr
      Bang
      EOF
    end

    getter kind : Kind
    # The token's source text (for strings and quoted names, the decoded contents).
    getter text : String
    getter span : Span
    # Whether an identifier was written with backticks (so it's never a keyword).
    getter? quoted : Bool

    def initialize(@kind : Kind, @text : String, @span : Span, @quoted : Bool = false)
    end

    # Whether this is the unquoted keyword *word*.
    def keyword?(word : String) : Bool
      kind.ident? && !quoted? && text == word
    end
  end

  # Splits source text into `Token`s.
  class Lexer
    SYMBOLS = {
      "??" => Token::Kind::QuestionQuestion, "::" => Token::Kind::ColonColon,
      "//" => Token::Kind::SlashSlash, "==" => Token::Kind::EqEq, "!=" => Token::Kind::NotEq,
      "<=" => Token::Kind::LessEq, ">=" => Token::Kind::GreaterEq, "&&" => Token::Kind::AndAnd,
      "||" => Token::Kind::OrOr,
      "(" => Token::Kind::LParen, ")" => Token::Kind::RParen, "[" => Token::Kind::LBracket,
      "]" => Token::Kind::RBracket, "," => Token::Kind::Comma, "." => Token::Kind::Dot,
      "?" => Token::Kind::Question, ":" => Token::Kind::Colon, "+" => Token::Kind::Plus,
      "-" => Token::Kind::Minus, "*" => Token::Kind::Star, "/" => Token::Kind::Slash,
      "%" => Token::Kind::Percent, "^" => Token::Kind::Caret, "<" => Token::Kind::Less,
      ">" => Token::Kind::Greater, "!" => Token::Kind::Bang,
    }

    # Tokenizes *source*, ending with an `EOF` token.
    def self.tokenize(source : String) : Array(Token)
      new(source).tokenize
    end

    def initialize(@source : String)
      @reader = Char::Reader.new(@source)
      @line = 1
      @column = 1
    end

    def tokenize : Array(Token)
      tokens = [] of Token
      loop do
        skip_space
        start, line, column = @reader.pos, @line, @column
        unless @reader.has_next?
          tokens << Token.new(Token::Kind::EOF, "", Span.new(start, 0, line, column))
          return tokens
        end
        tokens << next_token(start, line, column)
      end
    end

    private def next_token(start : Int32, line : Int32, column : Int32) : Token
      char = current
      if char.ascii_number?
        number(start, line, column)
      elsif char.ascii_letter? || char == '_'
        while current.ascii_alphanumeric? || current == '_'
          advance
        end
        Token.new(Token::Kind::Ident, slice(start), span(start, line, column))
      elsif char == '`'
        quoted_name(start, line, column)
      elsif char == '"' || char == '\''
        string(start, line, column)
      elsif char == '#'
        color(start, line, column)
      else
        symbol(start, line, column)
      end
    end

    private def symbol(start : Int32, line : Int32, column : Int32) : Token
      two = String.build { |io| io << current << peek }
      if kind = SYMBOLS[two]?
        advance
        advance
        return Token.new(kind, two, span(start, line, column))
      end
      if kind = SYMBOLS[current.to_s]?
        text = current.to_s
        advance
        return Token.new(kind, text, span(start, line, column))
      end
      char = current
      advance
      raise Error.new("Unexpected character #{char.inspect}", code: "unexpected_character",
        span: span(start, line, column), actual: char.to_s)
    end

    private def number(start : Int32, line : Int32, column : Int32) : Token
      digits
      float = false
      if current == '.' && peek.ascii_number?
        float = true
        advance
        digits
      end
      if current == 'e' || current == 'E'
        float = true
        advance
        advance if current == '+' || current == '-'
        unless current.ascii_number?
          raise Error.new("Malformed exponent in number #{slice(start)}", code: "invalid_number",
            span: span(start, line, column), actual: slice(start))
        end
        digits
      end
      if current.ascii_letter? || current == '_'
        while current.ascii_alphanumeric? || current == '_'
          advance
        end
        raise Error.new("Malformed number #{slice(start)}", code: "invalid_number",
          span: span(start, line, column), actual: slice(start))
      end
      text = slice(start)
      clean = text.delete('_')
      where = span(start, line, column)
      if float
        clean.to_f64? || raise Error.new("Malformed number #{text}", code: "invalid_number", span: where, actual: text)
        Token.new(Token::Kind::Float, clean, where)
      else
        clean.to_i64? || raise Error.new("Integer #{text} is outside the 64-bit range", code: "invalid_number",
          span: where, expected: "-9223372036854775808..9223372036854775807", actual: text)
        Token.new(Token::Kind::Int, clean, where)
      end
    end

    private def digits : Nil
      while current.ascii_number? || (current == '_' && peek.ascii_number?)
        advance
      end
    end

    private def quoted_name(start : Int32, line : Int32, column : Int32) : Token
      advance
      content_start = @reader.pos
      while @reader.has_next? && current != '`' && current != '\n'
        advance
      end
      unless current == '`'
        raise Error.new("Quoted name has no closing backtick", code: "unterminated_string", span: span(start, line, column))
      end
      text = @source.byte_slice(content_start, @reader.pos - content_start)
      advance
      raise Error.new("Quoted name is empty", code: "unexpected_token", span: span(start, line, column)) if text.empty?
      Token.new(Token::Kind::Ident, text, span(start, line, column), quoted: true)
    end

    private def string(start : Int32, line : Int32, column : Int32) : Token
      quote = current
      advance
      text = String.build do |io|
        loop do
          unless @reader.has_next?
            raise Error.new("String has no closing quote", code: "unterminated_string", span: span(start, line, column))
          end
          char = current
          break if char == quote
          if char == '\\'
            escape(io)
          else
            io << char
            advance
          end
        end
      end
      advance
      Token.new(Token::Kind::String, text, span(start, line, column))
    end

    private def escape(io : IO) : Nil
      start, line, column = @reader.pos, @line, @column
      advance
      char = current
      case char
      when 'n'  then io << '\n'
      when 't'  then io << '\t'
      when 'r'  then io << '\r'
      when '0'  then io << '\0'
      when '\\' then io << '\\'
      when '"'  then io << '"'
      when '\'' then io << '\''
      when 'u'
        advance
        unless current == '{'
          raise Error.new("Expected `{` after \\u", code: "invalid_escape", span: span(start, line, column))
        end
        advance
        hex_start = @reader.pos
        while current.hex?
          advance
        end
        hex = @source.byte_slice(hex_start, @reader.pos - hex_start)
        code = hex.to_i32?(16)
        if current != '}' || code.nil? || !(0..0x10FFFF).includes?(code) || (0xD800..0xDFFF).includes?(code)
          raise Error.new("Invalid unicode escape", code: "invalid_escape", span: span(start, line, column))
        end
        io << code.chr
      else
        raise Error.new("Unknown escape \\#{char}", code: "invalid_escape", span: span(start, line, column),
          expected: "\\n, \\t, \\r, \\0, \\\\, \\\", \\' or \\u{...}", actual: "\\#{char}")
      end
      advance
    end

    private def color(start : Int32, line : Int32, column : Int32) : Token
      advance
      while current.ascii_alphanumeric?
        advance
      end
      hex = @source.byte_slice(start + 1, @reader.pos - start - 1)
      unless {3, 4, 6, 8}.includes?(hex.size) && hex.each_char.all?(&.hex?)
        raise Error.new("Malformed color #{slice(start)}", code: "invalid_number", span: span(start, line, column),
          expected: "#rgb, #rgba, #rrggbb or #rrggbbaa", actual: slice(start))
      end
      hex = hex.chars.map { |char| "#{char}#{char}" }.join if hex.size <= 4
      Token.new(Token::Kind::Color, hex.downcase, span(start, line, column))
    end

    private def skip_space : Nil
      while @reader.has_next? && current.whitespace?
        advance
      end
    end

    private def current : Char
      @reader.current_char
    end

    private def peek : Char
      @reader.has_next? ? @reader.peek_next_char : '\0'
    end

    private def advance : Nil
      return unless @reader.has_next?
      if current == '\n'
        @line += 1
        @column = 1
      else
        @column += 1
      end
      @reader.next_char
    end

    private def slice(start : Int32) : String
      @source.byte_slice(start, @reader.pos - start)
    end

    private def span(start : Int32, line : Int32, column : Int32) : Span
      Span.new(start, @reader.pos - start, line, column)
    end
  end
end

module Garnet::Expression
  # Parses source text into an `AST`. See the README for the grammar.
  #
  # Raises `Error` on the first syntax error, with the span of the token
  # that caused it.
  class Parser
    MAX_DEPTH = 200

    COMPARISONS = {
      Token::Kind::EqEq => "==", Token::Kind::NotEq => "!=", Token::Kind::Less => "<",
      Token::Kind::LessEq => "<=", Token::Kind::Greater => ">", Token::Kind::GreaterEq => ">=",
    }
    ADDITIVE       = {Token::Kind::Plus => "+", Token::Kind::Minus => "-"}
    MULTIPLICATIVE = {Token::Kind::Star => "*", Token::Kind::Slash => "/", Token::Kind::SlashSlash => "//", Token::Kind::Percent => "%"}

    def self.parse(source : String) : AST::Node
      new(source).parse
    end

    def initialize(source : String)
      @tokens = Lexer.tokenize(source)
      @pos = 0
      @depth = 0
    end

    def parse : AST::Node
      if current.kind.eof?
        raise Error.new("Expected an expression", code: "unexpected_end", span: current.span)
      end
      node = ternary
      unless current.kind.eof?
        raise unexpected("Expected the end of the expression")
      end
      node
    end

    private def ternary : AST::Node
      nested do
        condition = coalesce
        if accept(Token::Kind::Question)
          then_branch = ternary
          expect(Token::Kind::Colon, "Expected `:` in a conditional expression")
          else_branch = ternary
          AST::Ternary.new(condition, then_branch, else_branch, condition.span.to(else_branch.span))
        else
          condition
        end
      end
    end

    private def coalesce : AST::Node
      left = logical_or
      if accept(Token::Kind::QuestionQuestion)
        right = nested { coalesce }
        AST::Binary.new("??", left, right, left.span.to(right.span))
      else
        left
      end
    end

    private def logical_or : AST::Node
      left = logical_and
      while current.keyword?("or") || current.kind.or_or?
        advance
        right = logical_and
        left = AST::Binary.new("or", left, right, left.span.to(right.span))
      end
      left
    end

    private def logical_and : AST::Node
      left = logical_not
      while current.keyword?("and") || current.kind.and_and?
        advance
        right = logical_not
        left = AST::Binary.new("and", left, right, left.span.to(right.span))
      end
      left
    end

    private def logical_not : AST::Node
      if current.keyword?("not") || current.kind.bang?
        start = advance.span
        operand = nested { logical_not }
        AST::Unary.new("not", operand, start.to(operand.span))
      else
        comparison
      end
    end

    private def comparison : AST::Node
      left = additive
      if op = COMPARISONS[current.kind]?
        advance
        right = additive
        if COMPARISONS.has_key?(current.kind)
          raise unexpected("Comparisons can't be chained; combine them with `and`")
        end
        AST::Binary.new(op, left, right, left.span.to(right.span))
      else
        left
      end
    end

    private def additive : AST::Node
      left = multiplicative
      while op = ADDITIVE[current.kind]?
        advance
        right = multiplicative
        left = AST::Binary.new(op, left, right, left.span.to(right.span))
      end
      left
    end

    private def multiplicative : AST::Node
      left = unary
      while op = MULTIPLICATIVE[current.kind]?
        advance
        right = unary
        left = AST::Binary.new(op, left, right, left.span.to(right.span))
      end
      left
    end

    private def unary : AST::Node
      if current.kind.minus?
        start = advance.span
        operand = nested { unary }
        AST::Unary.new("-", operand, start.to(operand.span))
      else
        power
      end
    end

    private def power : AST::Node
      base = postfix
      if accept(Token::Kind::Caret)
        exponent = nested { unary }
        AST::Binary.new("^", base, exponent, base.span.to(exponent.span))
      else
        base
      end
    end

    private def postfix : AST::Node
      node = primary
      loop do
        if accept(Token::Kind::Dot)
          name = expect_name("Expected a member name after `.`")
          node = AST::Member.new(node, name.text, node.span.to(name.span))
        elsif accept(Token::Kind::LBracket)
          index = nested { ternary }
          close = expect(Token::Kind::RBracket, "Expected `]` after an index")
          node = AST::Index.new(node, index, node.span.to(close.span))
        elsif current.kind.l_paren?
          segments = AST.chain(node) || raise unexpected("Only named functions can be called")
          advance
          args = [] of AST::Node
          unless current.kind.r_paren?
            loop do
              args << nested { ternary }
              break unless accept(Token::Kind::Comma)
            end
          end
          close = expect(Token::Kind::RParen, "Expected `)` or `,` in an argument list")
          node = AST::Call.new(Path.new(segments), args, node.span.to(close.span))
        else
          return node
        end
      end
    end

    private def primary : AST::Node
      token = current
      case token.kind
      when .int?
        advance
        AST::IntLiteral.new(token.text.to_i64, token.span)
      when .float?
        advance
        AST::FloatLiteral.new(token.text.to_f64, token.span)
      when .string?
        advance
        AST::StringLiteral.new(token.text, token.span)
      when .color?
        advance
        AST::ColorLiteral.new(token.text, token.span)
      when .l_paren?
        advance
        node = nested { ternary }
        expect(Token::Kind::RParen, "Expected `)`")
        node
      when .l_bracket?
        list
      when .ident?
        identifier
      when .eof?
        raise Error.new("The expression ends too early", code: "unexpected_end", span: token.span)
      else
        raise unexpected("Expected a value")
      end
    end

    private def identifier : AST::Node
      token = advance
      unless token.quoted?
        case token.text
        when "true"  then return AST::BoolLiteral.new(true, token.span)
        when "false" then return AST::BoolLiteral.new(false, token.span)
        when "null"  then return AST::NullLiteral.new(token.span)
        when "and", "or", "not"
          @pos -= 1
          raise unexpected("Expected a value")
        end
      end
      if accept(Token::Kind::ColonColon)
        option = expect_name("Expected an enum option after `::`")
        return AST::EnumLiteral.new(token.text, option.text, token.span.to(option.span))
      end
      AST::Ident.new(token.text, token.span)
    end

    private def list : AST::Node
      start = advance.span
      items = [] of AST::Node
      unless current.kind.r_bracket?
        loop do
          items << nested { ternary }
          break unless accept(Token::Kind::Comma)
          break if current.kind.r_bracket?
        end
      end
      close = expect(Token::Kind::RBracket, "Expected `]` or `,` in a list")
      AST::ListLiteral.new(items, start.to(close.span))
    end

    private def nested(&)
      @depth += 1
      if @depth > MAX_DEPTH
        raise Error.new("The expression nests more than #{MAX_DEPTH} levels deep", code: "too_complex", span: current.span)
      end
      yield
    ensure
      @depth -= 1
    end

    private def current : Token
      @tokens[@pos]
    end

    private def advance : Token
      token = @tokens[@pos]
      @pos += 1 unless token.kind.eof?
      token
    end

    private def accept(kind : Token::Kind) : Bool
      return false unless current.kind == kind
      advance
      true
    end

    private def expect(kind : Token::Kind, message : String) : Token
      raise unexpected(message) unless current.kind == kind
      advance
    end

    private def expect_name(message : String) : Token
      token = current
      if token.kind.ident? && (token.quoted? || !Path::KEYWORDS.includes?(token.text))
        advance
      else
        raise unexpected(message)
      end
    end

    private def unexpected(message : String) : Error
      token = current
      if token.kind.eof?
        Error.new(message, code: "unexpected_end", span: token.span)
      else
        Error.new("#{message}, found `#{token.text}`", code: "unexpected_token", span: token.span, actual: token.text)
      end
    end
  end
end

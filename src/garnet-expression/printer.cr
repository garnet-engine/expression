module Garnet::Expression
  # Prints an `AST` as canonical source: single spaces around binary
  # operators, `and`/`or`/`not` rather than `&&`/`||`/`!`, double-quoted
  # strings, lowercase `#rrggbb` colors, and parentheses only where
  # precedence needs them.
  module Printer
    TERNARY    =  1
    COALESCE   =  2
    OR         =  3
    AND        =  4
    NOT        =  5
    COMPARISON =  6
    ADDITIVE   =  7
    MULTIPLY   =  8
    UNARY      =  9
    POWER      = 10
    POSTFIX    = 11
    PRIMARY    = 12

    BINARY = {
      "??" => COALESCE, "or" => OR, "and" => AND,
      "==" => COMPARISON, "!=" => COMPARISON, "<" => COMPARISON, "<=" => COMPARISON, ">" => COMPARISON, ">=" => COMPARISON,
      "+" => ADDITIVE, "-" => ADDITIVE, "*" => MULTIPLY, "/" => MULTIPLY, "//" => MULTIPLY, "%" => MULTIPLY, "^" => POWER,
    }

    def self.print(node : AST::Node) : String
      String.build { |io| write(io, node, TERNARY) }
    end

    # Canonical text for a string literal.
    def self.string(value : String) : String
      String.build do |io|
        io << '"'
        value.each_char do |char|
          case char
          when '"'  then io << "\\\""
          when '\\' then io << "\\\\"
          when '\n' then io << "\\n"
          when '\t' then io << "\\t"
          when '\r' then io << "\\r"
          when '\0' then io << "\\0"
          else
            if char.control?
              io << "\\u{" << char.ord.to_s(16) << '}'
            else
              io << char
            end
          end
        end
        io << '"'
      end
    end

    # Canonical text for a float literal. Always has a `.` or an exponent.
    def self.float(value : Float64) : String
      return "(1.0 / 0.0)" if value.infinite? && value > 0
      return "(-1.0 / 0.0)" if value.infinite?
      return "(0.0 / 0.0)" if value.nan?
      value.to_s
    end

    def self.precedence(node : AST::Node) : Int32
      case node
      when AST::Ternary      then TERNARY
      when AST::Binary       then BINARY[node.op]
      when AST::Unary        then node.op == "not" ? NOT : UNARY
      when AST::IntLiteral   then node.value < 0 ? UNARY : PRIMARY
      when AST::FloatLiteral then node.value < 0 || !node.value.finite? ? UNARY : PRIMARY
      when AST::Member, AST::Index, AST::Call
        POSTFIX
      else
        PRIMARY
      end
    end

    private def self.write(io : IO, node : AST::Node, minimum : Int32) : Nil
      parenthesize = precedence(node) < minimum
      io << '(' if parenthesize
      write_node(io, node)
      io << ')' if parenthesize
    end

    private def self.write_node(io : IO, node : AST::Node) : Nil
      case node
      when AST::BoolLiteral   then io << node.value?
      when AST::IntLiteral    then io << node.value
      when AST::FloatLiteral  then io << float(node.value)
      when AST::StringLiteral then io << string(node.value)
      when AST::ColorLiteral  then io << '#' << node.hex
      when AST::NullLiteral   then io << "null"
      when AST::EnumLiteral   then io << Path.quote(node.enum_name) << "::" << Path.quote(node.option)
      when AST::Ident         then io << Path.quote(node.name)
      when AST::Member
        write(io, node.target, POSTFIX)
        io << '.' << Path.quote(node.name)
      when AST::Index
        write(io, node.target, POSTFIX)
        io << '['
        write(io, node.index, TERNARY)
        io << ']'
      when AST::Call
        io << node.callee.key << '('
        node.args.each_with_index do |arg, i|
          io << ", " if i > 0
          write(io, arg, TERNARY)
        end
        io << ')'
      when AST::ListLiteral
        io << '['
        node.items.each_with_index do |item, i|
          io << ", " if i > 0
          write(io, item, TERNARY)
        end
        io << ']'
      when AST::Unary
        write_unary(io, node)
      when AST::Binary
        write_binary(io, node)
      when AST::Ternary
        write(io, node.condition, COALESCE)
        io << " ? "
        write(io, node.then_branch, TERNARY)
        io << " : "
        write(io, node.else_branch, TERNARY)
      end
    end

    private def self.write_unary(io : IO, node : AST::Unary) : Nil
      if node.op == "not"
        io << "not "
        write(io, node.operand, NOT)
      else
        io << '-'
        # `--x` and `-(-1)` read badly, so a negated negation keeps its parentheses.
        write(io, node.operand, precedence(node.operand) == UNARY ? PRIMARY : UNARY)
      end
    end

    private def self.write_binary(io : IO, node : AST::Binary) : Nil
      level = BINARY[node.op]
      left, right = case level
                    when COALESCE   then {OR, COALESCE}
                    when COMPARISON then {ADDITIVE, ADDITIVE}
                    when POWER      then {POSTFIX, UNARY}
                    else                 {level, level + 1}
                    end
      write(io, node.left, left)
      io << ' ' << node.op << ' '
      write(io, node.right, right)
    end
  end
end

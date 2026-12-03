module Garnet::Expression
  # The typed tree the `Checker` produces from an `AST`.
  #
  # Every node knows its `Type`, conversions are explicit (`ToFloat`), names
  # are resolved to variable `Ref`s or registered `Function`s, and each
  # operator is specialized for its operand types (`Arith::Op::AddInt`
  # versus `AddFloat`). The `Folder` simplifies it, the `Compiler` turns it
  # into closures, and the `CrystalEmitter` lowers it to Crystal source.
  module IR
    abstract class Node
      property type : Type
      getter span : Span

      def initialize(@type : Type, @span : Span)
      end

      abstract def children : Array(Node)

      # Source text for this tree (implicit conversions omitted), for showing
      # what folding left.
      def to_source : String
        to_ast.to_source
      end

      def to_s(io : IO) : Nil
        io << to_source
      end

      # :nodoc:
      abstract def to_ast : AST::Node

      # Every `Ref` in the tree, in order of first appearance.
      def refs : Array(Ref)
        found = [] of Ref
        each_node { |node| found << node if node.is_a?(Ref) }
        found
      end

      # Every `Call` in the tree.
      def calls : Array(Call)
        found = [] of Call
        each_node { |node| found << node if node.is_a?(Call) }
        found
      end

      # Visits this node and its descendants, parents first.
      def each_node(&block : Node ->) : Nil
        block.call(self)
        children.each(&.each_node(&block))
      end

      # The number of nodes in the tree.
      def node_count : Int32
        count = 0
        each_node { count += 1 }
        count
      end
    end

    class Const < Node
      getter value : Value

      def initialize(@value : Value, type : Type, span : Span)
        super(type, span)
      end

      def children : Array(Node)
        [] of Node
      end

      def to_ast : AST::Node
        IR.literal(value, span)
      end
    end

    # A variable read from the environment. *unwrap* is set where the
    # checker proved the value isn't null (after `x != null and ...`).
    class Ref < Node
      getter path : Path
      getter? unwrap : Bool

      def initialize(@path : Path, type : Type, span : Span, @unwrap : Bool = false)
        super(type, span)
      end

      # The type the environment's value must have.
      def declared : Type
        unwrap? ? type.or_null : type
      end

      def children : Array(Node)
        [] of Node
      end

      def to_ast : AST::Node
        segments = path.segments
        node = AST::Ident.new(segments[0], span).as(AST::Node)
        segments[1..].each { |segment| node = AST::Member.new(node, segment, span) }
        node
      end
    end

    # Converts an `Int` (or `Int?`) to `Float`.
    class ToFloat < Node
      getter operand : Node

      def initialize(@operand : Node, span : Span)
        super(operand.type.optional? ? Type::FLOAT.or_null : Type::FLOAT, span)
      end

      def children : Array(Node)
        [operand] of Node
      end

      def to_ast : AST::Node
        operand.to_ast
      end
    end

    class Unary < Node
      enum Op
        NegInt
        NegFloat
        NegVec2
        NegVec3
        Not
      end

      getter op : Op
      getter operand : Node

      def initialize(@op : Op, @operand : Node, type : Type, span : Span)
        super(type, span)
      end

      def children : Array(Node)
        [operand] of Node
      end

      def to_ast : AST::Node
        AST::Unary.new(op.not? ? "not" : "-", operand.to_ast, span)
      end
    end

    # Arithmetic, specialized by operand types. Scaling and dividing a
    # vector always has the vector on the left.
    class Arith < Node
      enum Op
        AddInt
        AddFloat
        AddString
        AddVec2
        AddVec3
        SubInt
        SubFloat
        SubVec2
        SubVec3
        MulInt
        MulFloat
        ScaleVec2
        ScaleVec3
        DivFloat
        DivVec2
        DivVec3
        FloorDivInt
        FloorDivFloat
        ModInt
        ModFloat
        Pow

        def symbol : String
          case self
          when .add_int?, .add_float?, .add_string?, .add_vec2?, .add_vec3? then "+"
          when .sub_int?, .sub_float?, .sub_vec2?, .sub_vec3?               then "-"
          when .mul_int?, .mul_float?, .scale_vec2?, .scale_vec3?           then "*"
          when .div_float?, .div_vec2?, .div_vec3?                          then "/"
          when .floor_div_int?, .floor_div_float?                           then "//"
          when .mod_int?, .mod_float?                                       then "%"
          else                                                                   "^"
          end
        end
      end

      getter op : Op
      getter left : Node
      getter right : Node

      def initialize(@op : Op, @left : Node, @right : Node, type : Type, span : Span)
        super(type, span)
      end

      def children : Array(Node)
        [left, right] of Node
      end

      def to_ast : AST::Node
        AST::Binary.new(op.symbol, left.to_ast, right.to_ast, span)
      end
    end

    class Compare < Node
      enum Op
        Eq
        Ne
        Lt
        Le
        Gt
        Ge

        def symbol : String
          {"==", "!=", "<", "<=", ">", ">="}[value]
        end
      end

      # How operands compare: `Exact` is `Runtime.equal?` over any values
      # (including null and lists); the others are typed fast paths.
      enum Mode
        Int
        Float
        String
        Exact
      end

      getter op : Op
      getter mode : Mode
      getter left : Node
      getter right : Node

      def initialize(@op : Op, @mode : Mode, @left : Node, @right : Node, span : Span)
        super(Type::BOOL, span)
      end

      def children : Array(Node)
        [left, right] of Node
      end

      def to_ast : AST::Node
        AST::Binary.new(op.symbol, left.to_ast, right.to_ast, span)
      end
    end

    # `and` (when *conjunction*) or `or`, short-circuiting.
    class Logic < Node
      getter? conjunction : Bool
      getter left : Node
      getter right : Node

      def initialize(@conjunction : Bool, @left : Node, @right : Node, span : Span)
        super(Type::BOOL, span)
      end

      def children : Array(Node)
        [left, right] of Node
      end

      def to_ast : AST::Node
        AST::Binary.new(conjunction? ? "and" : "or", left.to_ast, right.to_ast, span)
      end
    end

    # `operand == null`, or `operand != null` when *negate*.
    class IsNull < Node
      getter operand : Node
      getter? negate : Bool

      def initialize(@operand : Node, @negate : Bool, span : Span)
        super(Type::BOOL, span)
      end

      def children : Array(Node)
        [operand] of Node
      end

      def to_ast : AST::Node
        AST::Binary.new(negate? ? "!=" : "==", operand.to_ast, AST::NullLiteral.new(span), span)
      end
    end

    # `left ?? right`.
    class Coalesce < Node
      getter left : Node
      getter right : Node

      def initialize(@left : Node, @right : Node, type : Type, span : Span)
        super(type, span)
      end

      def children : Array(Node)
        [left, right] of Node
      end

      def to_ast : AST::Node
        AST::Binary.new("??", left.to_ast, right.to_ast, span)
      end
    end

    class Ternary < Node
      getter condition : Node
      getter then_branch : Node
      getter else_branch : Node

      def initialize(@condition : Node, @then_branch : Node, @else_branch : Node, type : Type, span : Span)
        super(type, span)
      end

      def children : Array(Node)
        [condition, then_branch, else_branch] of Node
      end

      def to_ast : AST::Node
        AST::Ternary.new(condition.to_ast, then_branch.to_ast, else_branch.to_ast, span)
      end
    end

    class ListNode < Node
      getter items : Array(Node)

      def initialize(@items : Array(Node), type : Type, span : Span)
        super(type, span)
      end

      def children : Array(Node)
        items.map(&.as(Node))
      end

      def to_ast : AST::Node
        AST::ListLiteral.new(items.map(&.to_ast.as(AST::Node)), span)
      end
    end

    class Index < Node
      getter target : Node
      getter index : Node

      def initialize(@target : Node, @index : Node, type : Type, span : Span)
        super(type, span)
      end

      def children : Array(Node)
        [target, index] of Node
      end

      def to_ast : AST::Node
        AST::Index.new(target.to_ast, index.to_ast, span)
      end
    end

    # A component of a vector (`.x`, `.y`, `.z`) or color (`.r`, `.g`, `.b`, `.a`), as a `Float`.
    class Component < Node
      getter target : Node
      getter name : String

      def initialize(@target : Node, @name : String, span : Span)
        super(Type::FLOAT, span)
      end

      def children : Array(Node)
        [target] of Node
      end

      def to_ast : AST::Node
        AST::Member.new(target.to_ast, name, span)
      end
    end

    class Call < Node
      getter function : Function
      getter args : Array(Node)

      def initialize(@function : Function, @args : Array(Node), type : Type, span : Span)
        super(type, span)
      end

      def children : Array(Node)
        args.map(&.as(Node))
      end

      def to_ast : AST::Node
        AST::Call.new(Path.parse(function.name), args.map(&.to_ast.as(AST::Node)), span)
      end
    end

    # An AST literal for a constant value.
    def self.literal(value : Value, span : Span) : AST::Node
      case value
      when Nil     then AST::NullLiteral.new(span)
      when Bool    then AST::BoolLiteral.new(value, span)
      when Int64   then AST::IntLiteral.new(value, span)
      when Float64 then AST::FloatLiteral.new(value, span)
      when String  then AST::StringLiteral.new(value, span)
      when EnumValue
        AST::EnumLiteral.new(value.enum_name, value.option, span)
      when Garnet::Math::Vec2
        call("vec2", [value.x, value.y], span)
      when Garnet::Math::Vec3
        call("vec3", [value.x, value.y, value.z], span)
      when Garnet::Color
        call("rgba", [Garnet::Color.linear_to_srgb(value.red), Garnet::Color.linear_to_srgb(value.green), Garnet::Color.linear_to_srgb(value.blue), value.alpha], span)
      else
        AST::ListLiteral.new(value.map { |item| literal(item, span).as(AST::Node) }, span)
      end
    end

    private def self.call(name : String, components : Array(Float32), span : Span) : AST::Node
      AST::Call.new(Path.new([name]), components.map { |component| AST::FloatLiteral.new(component.to_f64, span).as(AST::Node) }, span)
    end
  end
end

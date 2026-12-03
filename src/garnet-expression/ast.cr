module Garnet::Expression
  # The syntax tree a `Parser` builds. Every node has the `Span` of the
  # source text it came from.
  #
  # Equality is structural and ignores spans, so
  # `Expression.parse(node.to_source) == node` holds for every tree the
  # parser produces.
  module AST
    abstract class Node
      getter span : Span

      def initialize(@span : Span)
      end

      # The node's direct children.
      abstract def children : Array(Node)

      # Canonical source text for this tree.
      def to_source : String
        Printer.print(self)
      end

      def to_s(io : IO) : Nil
        io << to_source
      end

      # Every dotted reference the tree reads, without consulting a schema:
      # each maximal `a.b.c` chain of names, in order of first appearance.
      # A checked `Program#dependencies` is more precise (it stops at the
      # declared variable and drops folded-away branches).
      def references : Array(Path)
        found = [] of Path
        collect_references(found)
        found.uniq
      end

      # :nodoc:
      def collect_references(found : Array(Path)) : Nil
        if segments = AST.chain(self)
          found << Path.new(segments)
        else
          children.each(&.collect_references(found))
        end
      end
    end

    # The segments of an `a.b.c` chain of names, or `nil` if *node* isn't one.
    def self.chain(node : Node) : Array(String)?
      case node
      when Ident
        [node.name]
      when Member
        chain(node.target).try { |segments| segments + [node.name] }
      end
    end

    abstract class Leaf < Node
      def children : Array(Node)
        [] of Node
      end
    end

    class BoolLiteral < Leaf
      getter? value : Bool

      def initialize(@value : Bool, span : Span)
        super(span)
      end

      def_equals value?
    end

    class IntLiteral < Leaf
      getter value : Int64

      def initialize(@value : Int64, span : Span)
        super(span)
      end

      def_equals value
    end

    class FloatLiteral < Leaf
      getter value : Float64

      def initialize(@value : Float64, span : Span)
        super(span)
      end

      def_equals value
    end

    class StringLiteral < Leaf
      getter value : String

      def initialize(@value : String, span : Span)
        super(span)
      end

      def_equals value
    end

    # A color literal; *hex* is 6 or 8 lowercase hex digits without `#`.
    class ColorLiteral < Leaf
      getter hex : String

      def initialize(@hex : String, span : Span)
        super(span)
      end

      def_equals hex
    end

    class NullLiteral < Leaf
      def ==(other : self) : Bool
        true
      end
    end

    # An enum option written `enum_name::option`.
    class EnumLiteral < Leaf
      getter enum_name : String
      getter option : String

      def initialize(@enum_name : String, @option : String, span : Span)
        super(span)
      end

      def_equals enum_name, option
    end

    class Ident < Leaf
      getter name : String

      def initialize(@name : String, span : Span)
        super(span)
      end

      def_equals name
    end

    # `target.name`.
    class Member < Node
      getter target : Node
      getter name : String

      def initialize(@target : Node, @name : String, span : Span)
        super(span)
      end

      def children : Array(Node)
        [target] of Node
      end

      def_equals target, name
    end

    # `target[index]`.
    class Index < Node
      getter target : Node
      getter index : Node

      def initialize(@target : Node, @index : Node, span : Span)
        super(span)
      end

      def children : Array(Node)
        [target, index] of Node
      end

      def_equals target, index
    end

    # `callee(args...)`, where *callee* is a function name (possibly dotted).
    class Call < Node
      getter callee : Path
      getter args : Array(Node)

      def initialize(@callee : Path, @args : Array(Node), span : Span)
        super(span)
      end

      def children : Array(Node)
        args.map(&.as(Node))
      end

      def_equals callee, args
    end

    # `-operand` or `not operand`.
    class Unary < Node
      getter op : String
      getter operand : Node

      def initialize(@op : String, @operand : Node, span : Span)
        super(span)
      end

      def children : Array(Node)
        [operand] of Node
      end

      def_equals op, operand
    end

    # A binary operator: arithmetic, comparison, `and`, `or` or `??`.
    class Binary < Node
      getter op : String
      getter left : Node
      getter right : Node

      def initialize(@op : String, @left : Node, @right : Node, span : Span)
        super(span)
      end

      def children : Array(Node)
        [left, right] of Node
      end

      def_equals op, left, right
    end

    # `condition ? then_branch : else_branch`.
    class Ternary < Node
      getter condition : Node
      getter then_branch : Node
      getter else_branch : Node

      def initialize(@condition : Node, @then_branch : Node, @else_branch : Node, span : Span)
        super(span)
      end

      def children : Array(Node)
        [condition, then_branch, else_branch] of Node
      end

      def_equals condition, then_branch, else_branch
    end

    # `[items...]`.
    class ListLiteral < Node
      getter items : Array(Node)

      def initialize(@items : Array(Node), span : Span)
        super(span)
      end

      def children : Array(Node)
        items.map(&.as(Node))
      end

      def_equals items
    end
  end
end

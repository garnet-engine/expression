module Garnet::Expression
  # Constant folding over typed `IR`.
  #
  # Any operator or pure function call whose operands are all constant is
  # evaluated once, at compile time. Short-circuit forms fold too:
  # `false and x` is `false`, `true ? a : b` is `a`, `null ?? x` is `x`, and
  # a branch that folding proves dead is dropped without being checked for
  # evaluation errors. An evaluation error in live constant code (such as
  # `1 // 0`) is reported in `#errors`, since it would fail every time.
  class Folder
    getter errors = [] of Error

    def fold(node : IR::Node) : IR::Node
      case node
      when IR::Const, IR::Ref then node
      when IR::Logic          then fold_logic(node)
      when IR::Ternary        then fold_ternary(node)
      when IR::Coalesce       then fold_coalesce(node)
      when IR::IsNull         then fold_is_null(node)
      else
        rebuilt = rebuild(node, node.children.map { |child| fold(child) })
        foldable?(rebuilt) ? evaluate(rebuilt) : rebuilt
      end
    end

    private def foldable?(node : IR::Node) : Bool
      return false if node.is_a?(IR::Call) && !node.function.pure?
      node.children.all?(IR::Const)
    end

    private def evaluate(node : IR::Node) : IR::Node
      value = Compiler.compile(node).call(EmptyEnvironment.new)
      IR::Const.new(value, node.type, node.span)
    rescue error : Error
      @errors << error.at(node.span)
      node
    end

    private def fold_logic(node : IR::Logic) : IR::Node
      left = fold(node.left)
      if left.is_a?(IR::Const)
        value = left.value.as(Bool)
        # `false and x` and `true or x` decide without the right side.
        return IR::Const.new(value, Type::BOOL, node.span) if value != node.conjunction?
        return fold(node.right)
      end
      right = fold(node.right)
      # `x and true` and `x or false` are just `x`.
      return left if right.is_a?(IR::Const) && right.value == node.conjunction?
      IR::Logic.new(node.conjunction?, left, right, node.span)
    end

    private def fold_ternary(node : IR::Ternary) : IR::Node
      condition = fold(node.condition)
      if condition.is_a?(IR::Const)
        return retype(fold(condition.value.as(Bool) ? node.then_branch : node.else_branch), node.type)
      end
      IR::Ternary.new(condition, fold(node.then_branch), fold(node.else_branch), node.type, node.span)
    end

    private def fold_coalesce(node : IR::Coalesce) : IR::Node
      left = fold(node.left)
      if left.is_a?(IR::Const)
        return retype(left.value.nil? ? fold(node.right) : left, node.type)
      end
      return retype(left, node.type) unless left.type.optional?
      IR::Coalesce.new(left, fold(node.right), node.type, node.span)
    end

    private def fold_is_null(node : IR::IsNull) : IR::Node
      operand = fold(node.operand)
      if operand.is_a?(IR::Const)
        return IR::Const.new(operand.value.nil? != node.negate?, Type::BOOL, node.span)
      end
      # A value that can't be null: `x == null` is false and `x != null` is true.
      return IR::Const.new(node.negate?, Type::BOOL, node.span) unless operand.type.optional?
      IR::IsNull.new(operand, node.negate?, node.span)
    end

    # A constant keeps the type of the node it replaced (a branch typed
    # `Int` standing in for an `Int?` ternary, say).
    private def retype(node : IR::Node, type : Type) : IR::Node
      node.is_a?(IR::Const) ? IR::Const.new(node.value, type, node.span) : node
    end

    private def rebuild(node : IR::Node, children : Array(IR::Node)) : IR::Node
      case node
      when IR::ToFloat   then IR::ToFloat.new(children[0], node.span)
      when IR::Unary     then IR::Unary.new(node.op, children[0], node.type, node.span)
      when IR::Arith     then IR::Arith.new(node.op, children[0], children[1], node.type, node.span)
      when IR::Compare   then IR::Compare.new(node.op, node.mode, children[0], children[1], node.span)
      when IR::ListNode  then IR::ListNode.new(children, node.type, node.span)
      when IR::Index     then IR::Index.new(children[0], children[1], node.type, node.span)
      when IR::Component then IR::Component.new(children[0], node.name, node.span)
      when IR::Call      then IR::Call.new(node.function, children, node.type, node.span)
      else                    raise ArgumentError.new("Can't rebuild #{node.class}")
      end
    end
  end
end

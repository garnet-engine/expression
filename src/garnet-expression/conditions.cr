module Garnet::Expression
  # Converts the declarative conditions `AI::Blackboard#matches?` evaluates
  # (`{"key": ..., "op": ..., "value": ...}`) into expression source.
  #
  # Blackboard conditions are false when the key is missing, so every
  # converted comparison guards with `!= null` first; against a schema that
  # declares the key as not optional, the folder removes the guard.
  #
  # ```
  # Garnet::Expression::Conditions.from_blackboard("health", "lt", JSON::Any.new(30_i64))
  # # => "health != null and health < 30"
  # ```
  module Conditions
    OPERATORS = {"eq" => "==", "neq" => "!=", "gt" => ">", "gte" => ">=", "lt" => "<", "lte" => "<="}

    def self.from_blackboard(key : String, op : String, value : JSON::Any?) : String
      name = Path.quote(key)
      case op
      when "exists"  then return "#{name} != null"
      when "missing" then return "#{name} == null"
      end
      operator = OPERATORS[op]? || raise Error.new("Unknown blackboard condition operator #{op.inspect}",
        code: "unexpected_token", expected: (OPERATORS.keys + %w[exists missing]).join(", "), actual: op)
      literal = value.try { |any| literal(any) }
      return "false" unless literal
      "#{name} != null and #{name} #{operator} #{literal}"
    end

    private def self.literal(value : JSON::Any) : String?
      raw = value.raw
      case raw
      when Bool    then raw.to_s
      when Int64   then raw < 0 ? "(#{raw})" : raw.to_s
      when Float64 then raw < 0 ? "(#{Printer.float(raw)})" : Printer.float(raw)
      when String  then Printer.string(raw)
      when Array
        numbers = raw.compact_map { |item| item.as_f? || item.as_i64?.try(&.to_f64) }
        return unless numbers.size == 3 && raw.size == 3
        "vec3(#{numbers.join(", ") { |number| Printer.float(number) }})"
      end
    end
  end
end

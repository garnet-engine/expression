module Garnet::Expression
  # A value of an `Enum` type: the enum's name and one of its options.
  struct EnumValue
    getter enum_name : String
    getter option : String

    def initialize(@enum_name : String, @option : String)
    end

    def_equals_and_hash enum_name, option

    def to_s(io : IO) : Nil
      io << option
    end
  end

  # A runtime value. `Int` is `Int64`, `Float` is `Float64`, lists are
  # `Array(Value)`, and `null` is `nil`.
  alias Value = Bool | Int64 | Float64 | String | Garnet::Math::Vec2 | Garnet::Math::Vec3 | Garnet::Color | EnumValue | Array(Value)?

  # Converts host data to a `Value`: any `Int` becomes `Int64`, any `Float`
  # becomes `Float64`, and arrays are converted element by element.
  #
  # ```
  # Garnet::Expression.value(3)        # => 3_i64
  # Garnet::Expression.value([1, 2.5]) # => [1_i64, 2.5] of Value
  # ```
  def self.value(object) : Value
    case object
    when Nil, Bool, String, Garnet::Math::Vec2, Garnet::Math::Vec3, Garnet::Color, EnumValue
      object
    when Int
      object.to_i64
    when Float
      object.to_f64
    when Array
      object.map { |item| value(item).as(Value) }
    else
      raise ArgumentError.new("Can't convert #{object.class} to an expression value")
    end
  end

  # A short description of a runtime value's type, for error messages.
  def self.describe(value) : String
    case value
    when Nil                then "null"
    when Bool               then "Bool"
    when Int64              then "Int"
    when Float64            then "Float"
    when String             then "String"
    when Garnet::Math::Vec2 then "Vec2"
    when Garnet::Math::Vec3 then "Vec3"
    when Garnet::Color      then "Color"
    when EnumValue          then "Enum(#{value.enum_name})"
    when Array              then "List"
    else                         value.class.name
    end
  end
end

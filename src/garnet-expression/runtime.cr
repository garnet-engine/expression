module Garnet::Expression
  # Typed operations behind every operator and built-in function.
  #
  # The closure evaluator and the Crystal source `CrystalEmitter` writes both
  # call these, so an expression behaves identically whether it runs from
  # data in the editor or compiled into a release build.
  module Runtime
    extend self

    alias Vec2 = Garnet::Math::Vec2
    alias Vec3 = Garnet::Math::Vec3

    # Numbers closer than this compare equal with `==`, matching
    # `AI::Blackboard` conditions.
    FLOAT_EPSILON = 1e-6

    # :nodoc:
    INT_LIMIT = 9.223372036854775807e18

    def add(a : Int64, b : Int64) : Int64
      checked { a + b }
    end

    def sub(a : Int64, b : Int64) : Int64
      checked { a - b }
    end

    def mul(a : Int64, b : Int64) : Int64
      checked { a * b }
    end

    def neg(a : Int64) : Int64
      checked { -a }
    end

    # Floor division: rounds toward negative infinity.
    def floor_div(a : Int64, b : Int64) : Int64
      zero_check(b == 0)
      checked { a // b }
    end

    def floor_div(a : Float64, b : Float64) : Float64
      zero_check(b == 0)
      (a / b).floor
    end

    # Floored modulo: the result has the sign of *b*.
    def mod(a : Int64, b : Int64) : Int64
      zero_check(b == 0)
      checked { a % b }
    end

    def mod(a : Float64, b : Float64) : Float64
      zero_check(b == 0)
      a - b * (a / b).floor
    end

    def div(a : Float64, b : Float64) : Float64
      zero_check(b == 0)
      a / b
    end

    def pow(a : Float64, b : Float64) : Float64
      a ** b
    end

    def add(a : Vec2, b : Vec2) : Vec2
      a + b
    end

    def add(a : Vec3, b : Vec3) : Vec3
      a + b
    end

    def sub(a : Vec2, b : Vec2) : Vec2
      a - b
    end

    def sub(a : Vec3, b : Vec3) : Vec3
      a - b
    end

    def neg(a : Vec2) : Vec2
      -a
    end

    def neg(a : Vec3) : Vec3
      -a
    end

    def scale(a : Vec2, b : Float64) : Vec2
      a * b.to_f32
    end

    def scale(a : Vec3, b : Float64) : Vec3
      a * b.to_f32
    end

    def div(a : Vec2, b : Float64) : Vec2
      zero_check(b == 0)
      Vec2.new((a.x / b).to_f32, (a.y / b).to_f32)
    end

    def div(a : Vec3, b : Float64) : Vec3
      zero_check(b == 0)
      Vec3.new((a.x / b).to_f32, (a.y / b).to_f32, (a.z / b).to_f32)
    end

    # `==` for floats: equal within `FLOAT_EPSILON`.
    def float_eq(a : Float64, b : Float64) : Bool
      a == b || (a - b).abs < FLOAT_EPSILON
    end

    # Deep equality for any two values, with `float_eq` for numbers and
    # `null` equal only to `null`.
    def equal?(a, b) : Bool
      case a
      when Float64
        b.is_a?(Float64 | Int64) ? float_eq(a, b.to_f64) : false
      when Int64
        b.is_a?(Float64) ? float_eq(a.to_f64, b) : a == b
      when Array
        return false unless b.is_a?(Array) && a.size == b.size
        a.each_with_index.all? { |item, i| equal?(item, b[i]) }
      else
        a == b
      end
    end

    def coalesce(value, default)
      value.nil? ? default : value
    end

    def index(list : Array(T), index : Int64) : T forall T
      unless 0 <= index < list.size
        raise Error.new("Index #{index} is outside a list of #{list.size}", code: "index_out_of_range",
          expected: list.empty? ? "an empty list has no indices" : "0..#{list.size - 1}", actual: index.to_s)
      end
      list[index]
    end

    # *value*, or a `null_value` error naming *key* if it's `nil`.
    def present(value, key : String)
      raise Error.new("No value for #{key}", code: "null_value", path: key, actual: "null") if value.nil?
      value
    end

    # *value* as a `Float64`, accepting an `Int64`.
    def to_f(value) : Float64
      case value
      when Float64 then value
      when Int64   then value.to_f64
      else              raise Error.new("Expected a number, got #{Expression.describe(value)}", code: "invalid_value", expected: "Float", actual: Expression.describe(value))
      end
    end

    # *value* as an `EnumValue` of *enum_name*, accepting a `String` option.
    def to_enum(value, enum_name : String) : EnumValue
      case value
      when EnumValue then value
      when String    then EnumValue.new(enum_name, value)
      else                raise Error.new("Expected an Enum(#{enum_name}), got #{Expression.describe(value)}", code: "invalid_value", expected: "Enum(#{enum_name})", actual: Expression.describe(value))
      end
    end

    # A float rounded, floored or truncated to an `Int64`, or an `overflow` error.
    def to_int(value : Float64) : Int64
      unless value.finite? && -INT_LIMIT <= value < INT_LIMIT
        raise Error.new("#{value} doesn't fit in an Int", code: "overflow", actual: value.to_s)
      end
      value.to_i64
    end

    # Text for a value, as `str` and `format` print it.
    def display(value) : String
      String.build { |io| display(io, value) }
    end

    # :nodoc:
    def display(io : IO, value) : Nil
      case value
      when Nil     then io << "null"
      when Float64 then io << value
      when Vec2    then io << "vec2(" << value.x.to_f64 << ", " << value.y.to_f64 << ')'
      when Vec3    then io << "vec3(" << value.x.to_f64 << ", " << value.y.to_f64 << ", " << value.z.to_f64 << ')'
      when Garnet::Color
        io << '#'
        {value.red, value.green, value.blue}.each { |channel| io << byte(Garnet::Color.linear_to_srgb(channel)).to_s(16).rjust(2, '0') }
        io << byte(value.alpha).to_s(16).rjust(2, '0') unless value.alpha >= 1
      when Array
        io << '['
        value.each_with_index do |item, i|
          io << ", " if i > 0
          display(io, item)
        end
        io << ']'
      else
        io << value
      end
    end

    private def byte(channel : Float32) : Int32
      (channel.clamp(0_f32, 1_f32) * 255).round.to_i
    end

    # `format("{} has {} gold", name, gold)`: each `{}` takes the next
    # argument, `{0}` takes argument 0, and `{{`/`}}` are literal braces.
    def format(template : String, args : Array) : String
      next_index = 0
      String.build do |io|
        reader = Char::Reader.new(template)
        while reader.has_next?
          char = reader.current_char
          if char == '{' && reader.peek_next_char == '{'
            io << '{'
            reader.next_char
          elsif char == '}' && reader.peek_next_char == '}'
            io << '}'
            reader.next_char
          elsif char == '{'
            digits = String.build do |text|
              while reader.has_next? && reader.peek_next_char.ascii_number?
                text << reader.next_char
              end
            end
            unless reader.peek_next_char == '}'
              raise Error.new("Unclosed `{` in format string", code: "invalid_value", actual: template)
            end
            reader.next_char
            index = digits.empty? ? next_index : digits.to_i
            next_index = index + 1
            unless index < args.size
              raise Error.new("Format string uses argument #{index} but only #{args.size} were given", code: "index_out_of_range",
                expected: "0..#{args.size - 1}", actual: index.to_s)
            end
            display(io, args[index])
          else
            io << char
          end
          reader.next_char
        end
      end
    end

    def format(template : String, *args) : String
      format(template, args.to_a)
    end

    def min(values : Array(Int64)) : Int64
      non_empty(values).min
    end

    def min(values : Array(Float64)) : Float64
      non_empty(values).min
    end

    def max(values : Array(Int64)) : Int64
      non_empty(values).max
    end

    def max(values : Array(Float64)) : Float64
      non_empty(values).max
    end

    def sum(values : Array(Int64)) : Int64
      values.reduce(0_i64) { |total, value| add(total, value) }
    end

    def sum(values : Array(Float64)) : Float64
      values.sum(0.0)
    end

    def clamp(value : Int64, low : Int64, high : Int64) : Int64
      value < low ? low : (value > high ? high : value)
    end

    def clamp(value : Float64, low : Float64, high : Float64) : Float64
      value < low ? low : (value > high ? high : value)
    end

    def lerp(a : Float64, b : Float64, t : Float64) : Float64
      a + (b - a) * t
    end

    def lerp(a : Vec2, b : Vec2, t : Float64) : Vec2
      Vec2.new(lerp(a.x.to_f64, b.x.to_f64, t).to_f32, lerp(a.y.to_f64, b.y.to_f64, t).to_f32)
    end

    def lerp(a : Vec3, b : Vec3, t : Float64) : Vec3
      Vec3.new(lerp(a.x.to_f64, b.x.to_f64, t).to_f32, lerp(a.y.to_f64, b.y.to_f64, t).to_f32, lerp(a.z.to_f64, b.z.to_f64, t).to_f32)
    end

    def lerp(a : Garnet::Color, b : Garnet::Color, t : Float64) : Garnet::Color
      Garnet::Color.new(lerp(a.red.to_f64, b.red.to_f64, t), lerp(a.green.to_f64, b.green.to_f64, t),
        lerp(a.blue.to_f64, b.blue.to_f64, t), lerp(a.alpha.to_f64, b.alpha.to_f64, t))
    end

    # Rounds half away from zero.
    def round(value : Float64) : Int64
      to_int(value.round(mode: :ties_away))
    end

    def round(value : Float64, digits : Int64) : Float64
      value.round(digits.clamp(-20, 20).to_i, mode: :ties_away)
    end

    def floor(value : Float64) : Int64
      to_int(value.floor)
    end

    def ceil(value : Float64) : Int64
      to_int(value.ceil)
    end

    # Truncates toward zero.
    def int(value : Float64) : Int64
      to_int(value.trunc)
    end

    def abs(value : Int64) : Int64
      checked { value.abs }
    end

    def abs(value : Float64) : Float64
      value.abs
    end

    def sign(value : Int64) : Int64
      (value <=> 0_i64).to_i64
    end

    def sign(value : Float64) : Float64
      value > 0 ? 1.0 : (value < 0 ? -1.0 : 0.0)
    end

    def len(value : String) : Int64
      value.size.to_i64
    end

    def len(value : Array) : Int64
      value.size.to_i64
    end

    def contains(list : Array, item) : Bool
      list.any? { |element| equal?(element, item) }
    end

    def contains(text : String, part : String) : Bool
      text.includes?(part)
    end

    def length(value : Vec2) : Float64
      ::Math.sqrt(value.x.to_f64 ** 2 + value.y.to_f64 ** 2)
    end

    def length(value : Vec3) : Float64
      ::Math.sqrt(value.x.to_f64 ** 2 + value.y.to_f64 ** 2 + value.z.to_f64 ** 2)
    end

    def distance(a : Vec2, b : Vec2) : Float64
      length(a - b)
    end

    def distance(a : Vec3, b : Vec3) : Float64
      length(a - b)
    end

    def dot(a : Vec2, b : Vec2) : Float64
      a.x.to_f64 * b.x + a.y.to_f64 * b.y
    end

    def dot(a : Vec3, b : Vec3) : Float64
      a.x.to_f64 * b.x + a.y.to_f64 * b.y + a.z.to_f64 * b.z
    end

    # The vector scaled to length 1, or the zero vector unchanged.
    def normalize(value : Vec2) : Vec2
      size = length(value)
      size == 0 ? value : Vec2.new((value.x / size).to_f32, (value.y / size).to_f32)
    end

    def normalize(value : Vec3) : Vec3
      size = length(value)
      size == 0 ? value : Vec3.new((value.x / size).to_f32, (value.y / size).to_f32, (value.z / size).to_f32)
    end

    def vec2(x : Float64, y : Float64) : Vec2
      Vec2.new(x.to_f32, y.to_f32)
    end

    def vec3(x : Float64, y : Float64, z : Float64) : Vec3
      Vec3.new(x.to_f32, y.to_f32, z.to_f32)
    end

    # A color from sRGB-encoded channels in `0..1`, like a `#rrggbb` literal.
    def rgb(red : Float64, green : Float64, blue : Float64) : Garnet::Color
      Garnet::Color.srgb(red, green, blue)
    end

    def rgba(red : Float64, green : Float64, blue : Float64, alpha : Float64) : Garnet::Color
      Garnet::Color.srgb(red, green, blue, alpha)
    end

    # The color for a `#rrggbb` or `#rrggbbaa` literal (sRGB, converted to linear).
    def color(hex : String) : Garnet::Color
      bytes = hex.scan(/../).map(&.[0].to_i(16))
      bytes.size == 4 ? Garnet::Color.rgba(bytes[0], bytes[1], bytes[2], bytes[3]) : Garnet::Color.rgb(bytes[0], bytes[1], bytes[2])
    end

    private def non_empty(values : Array(T)) : Array(T) forall T
      raise Error.new("Can't take this of an empty list", code: "empty_list") if values.empty?
      values
    end

    private def zero_check(zero : Bool) : Nil
      raise Error.new("Division by zero", code: "division_by_zero") if zero
    end

    private def checked(&)
      yield
    rescue OverflowError
      raise Error.new("Integer overflow", code: "overflow", expected: "-9223372036854775808..9223372036854775807")
    end
  end
end

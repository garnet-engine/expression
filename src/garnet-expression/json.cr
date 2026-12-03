module Garnet::Expression
  # Reads a JSON value as a `Value` of *type*, using the encodings
  # `SceneData` documents use: `[x, y]` for `Vec2`, `[x, y, z]` for `Vec3`,
  # `[r, g, b, a]` (or `[r, g, b]`) linear channels for `Color`, the option
  # name for an enum, and arrays for lists.
  def self.from_json(json : JSON::Any, type : Type, path : String = "value") : Value
    raw = json.raw
    if raw.nil?
      return if type.optional?
      raise Error.new("#{path} can't be null", code: "invalid_value", path: path, expected: type.to_s, actual: "null")
    end
    value = case type.kind
            when .bool?   then raw.as?(Bool)
            when .int?    then raw.as?(Int64)
            when .float?  then json.as_f? || raw.as?(Int64).try(&.to_f64)
            when .string? then raw.as?(String)
            when .enum?
              raw.as?(String).try { |option| EnumValue.new(type.enum_name!, option) if type.options.includes?(option) }
            when .vec2?, .vec3?, .color?
              numbers(json).try { |list| vector(list, type) }
            when .list?
              raw.as?(Array).try &.map_with_index { |item, i| from_json(item, type.element!, "#{path}[#{i}]").as(Value) }
            end
    return value unless value.nil?
    raise Error.new("#{path} should be #{type.non_null}", code: "invalid_value", path: path,
      expected: type.non_null.to_s, actual: describe_json(json))
  end

  # Writes a `Value` as JSON, in the encodings `from_json` reads.
  def self.to_json_any(value : Value) : JSON::Any
    case value
    when Nil, Bool, Int64, Float64, String
      JSON::Any.new(value)
    when EnumValue
      JSON::Any.new(value.option)
    when Garnet::Math::Vec2
      floats([value.x, value.y])
    when Garnet::Math::Vec3
      floats([value.x, value.y, value.z])
    when Garnet::Color
      floats([value.red, value.green, value.blue, value.alpha])
    else
      JSON::Any.new(value.map { |item| to_json_any(item) })
    end
  end

  private def self.floats(values : Array(Float32)) : JSON::Any
    JSON::Any.new(values.map { |value| JSON::Any.new(value.to_f64) })
  end

  private def self.numbers(json : JSON::Any) : Array(Float32)?
    list = json.as_a? || return
    numbers = list.compact_map { |item| (item.as_f? || item.as_i64?.try(&.to_f64)).try(&.to_f32) }
    numbers.size == list.size ? numbers : nil
  end

  private def self.vector(list : Array(Float32), type : Type) : Value
    case type.kind
    when .vec2?  then Garnet::Math::Vec2.new(list[0], list[1]) if list.size == 2
    when .vec3?  then Garnet::Math::Vec3.new(list[0], list[1], list[2]) if list.size == 3
    when .color? then Garnet::Color.new(list[0], list[1], list[2], list[3]? || 1_f32) if list.size.in?(3, 4)
    end
  end

  private def self.describe_json(json : JSON::Any) : String
    text = json.to_json
    text.size > 80 ? "#{text[0, 77]}..." : text
  end
end

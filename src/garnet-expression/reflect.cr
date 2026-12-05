require "garnet-reflect"

module Garnet::Expression
  class Schema
    # Registers every exposed field of a reflected `TypeInfo` onto this schema,
    # optionally under a dotted *prefix* (e.g. `"hero"` or `"game_state"`).
    def register_reflected(info : Garnet::Reflect::TypeInfo, prefix : String = "") : self
      info.fields.each do |field|
        next unless field.expose?
        path = prefix.empty? ? field.key : "#{prefix}.#{field.key}"
        if field.kind.record? && (nested = field.children)
          nested_info = Garnet::Reflect::TypeInfo.new(field.key, field.type_name, nested)
          register_reflected(nested_info, path)
        elsif expr_type = expression_type_for(field)
          variable(path, expr_type)
        end
      end
      self
    end

    # Registers every type in *registry* under its `TypeInfo#id` prefix.
    def register_reflected_registry(registry : Garnet::Reflect::TypeRegistry) : self
      registry.types.each do |info|
        register_reflected(info, info.id)
      end
      self
    end

    private def expression_type_for(field : Garnet::Reflect::FieldInfo) : Type?
      base = scalar_expression_type(field.kind) || composite_expression_type(field)
      return unless base
      field.required? ? base : base.or_null
    end

    private def scalar_expression_type(kind : Garnet::Reflect::FieldKind) : Type?
      case kind
      when .boolean?                                                       then Type::BOOL
      when .integer?                                                       then Type::INT
      when .float?, .time_span?                                            then Type::FLOAT
      when .text?, .asset?, .gameplay_tag?, .expression?, .persistent_ref? then Type::STRING
      when .vector2?, .i_vec2?                                             then Type::VEC2
      when .vector3?, .vec3d?                                              then Type::VEC3
      when .color?                                                         then Type::COLOR
      end
    end

    private def composite_expression_type(field : Garnet::Reflect::FieldInfo) : Type?
      case field.kind
      when .enum?
        enum_name = field.type_name.gsub(/::/, "_").underscore
        enum?(enum_name) || self.enum(enum_name, field.options || [] of String)
      when .bit_flags?, .tag_container?
        Type.list(Type::STRING)
      when .array?, .set?
        elem = field.element || return
        elem_type = expression_type_for(elem)
        elem_type ? Type.list(elem_type) : nil
      end
    end
  end

  # Zero-allocation `Environment` reading directly from a `Garnet::Reflect::Object`
  # instance (and optional prefix) using pre-indexed `FieldInfo` descriptors.
  class ReflectEnvironment(T) < Environment
    @value : T
    @prefix : String
    @revision : UInt64
    @fields : Hash(String, Garnet::Reflect::FieldInfo)

    def initialize(@value : T, *, @prefix : String = "", @revision : UInt64 = 0_u64)
      @fields = {} of String => Garnet::Reflect::FieldInfo
      T.reflect_type_info.fields.each do |field|
        key = @prefix.empty? ? field.key : "#{@prefix}.#{field.key}"
        @fields[key] = field
      end
    end

    def value : T
      @value
    end

    def update(value : T) : Nil
      @value = value
      @revision += 1_u64
    end

    def bump_revision : Nil
      @revision += 1_u64
    end

    def revision(path : Path) : UInt64?
      @revision
    end

    def fetch(path : Path) : Value
      field = @fields[path.key]? || return
      read_field_value(field)
    end

    private def read_field_value(field : Garnet::Reflect::FieldInfo) : Value
      idx = field.index
      case field.kind
      when .vector2?, .i_vec2?
        x = scalar_to_f32(@value.reflect_read_scalar(idx, 0))
        y = scalar_to_f32(@value.reflect_read_scalar(idx, 1))
        Garnet::Math::Vec2.new(x, y)
      when .vector3?, .vec3d?
        x = scalar_to_f32(@value.reflect_read_scalar(idx, 0))
        y = scalar_to_f32(@value.reflect_read_scalar(idx, 1))
        z = scalar_to_f32(@value.reflect_read_scalar(idx, 2))
        Garnet::Math::Vec3.new(x, y, z)
      when .color?
        r = scalar_to_f32(@value.reflect_read_scalar(idx, 0))
        g = scalar_to_f32(@value.reflect_read_scalar(idx, 1))
        b = scalar_to_f32(@value.reflect_read_scalar(idx, 2))
        a = scalar_to_f32(@value.reflect_read_scalar(idx, 3))
        Garnet::Color.new(r, g, b, a)
      when .enum?
        raw = @value.reflect_read_scalar(idx)
        return unless raw.is_a?(String)
        enum_name = field.type_name.gsub(/::/, "_").underscore
        EnumValue.new(enum_name, raw)
      else
        raw = @value.reflect_read_scalar(idx)
        case raw
        when Nil, Bool, Int64, Float64, String then raw
        else                                        nil
        end
      end
    end

    private def scalar_to_f32(val : Garnet::Reflect::ScalarValue) : Float32
      case val
      when Float64 then val.to_f32
      when Int64   then val.to_f32
      else              0_f32
      end
    end
  end

  # Evaluates a `Garnet::Reflect::VisibilityRule` against *env* (supporting both
  # simple sibling equality and full `Garnet::Expression` predicates).
  def self.evaluate_visibility(rule : Garnet::Reflect::VisibilityRule, env : Environment, schema : Schema) : Bool
    if expr = rule.expression
      return compile(expr, schema).bool(env)
    end
    field = rule.field || return true
    actual = env.fetch(Path.parse(field))
    expected = rule.equals
    return actual.nil? if expected.nil? || expected.raw.nil?
    value_matches_json?(actual, expected)
  end

  private def self.value_matches_json?(actual : Value, expected : JSON::Any) : Bool
    case actual
    when Bool      then expected.as_bool? == actual
    when Int64     then expected.as_i64? == actual
    when Float64   then (expected.as_f? || expected.as_i64?.try(&.to_f64)) == actual
    when String    then expected.as_s? == actual
    when EnumValue then expected.as_s? == actual.option
    else                false
    end
  end
end

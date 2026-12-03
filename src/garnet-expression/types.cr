module Garnet::Expression
  # The static type of an expression or a variable.
  #
  # Types are `Bool`, `Int` (64-bit), `Float` (64-bit), `String`, `Vec2`,
  # `Vec3`, `Color`, `Enum(name)` (a named set of options declared in a
  # `Schema`) and `List(T)`. Any of them can be optional (`Int?`), which
  # means it may be `null`; optional values must be handled explicitly with
  # `??`, `!= null` or `== null` before they're used.
  #
  # Types print and parse as text, which is how schemas store them:
  #
  # ```
  # Garnet::Expression::Type.parse("List(Float)?").to_s # => "List(Float)?"
  # ```
  class Type
    enum Kind
      # The type of an expression that failed to check. It's compatible with
      # everything, so one error doesn't cascade into many.
      Unknown
      Null
      Bool
      Int
      Float
      String
      Vec2
      Vec3
      Color
      Enum
      List
    end

    getter kind : Kind
    getter element : Type?
    getter enum_name : String?
    getter options : Array(String)
    getter? optional : Bool

    def initialize(@kind : Kind, @element : Type? = nil, @enum_name : String? = nil,
                   @options : Array(String) = [] of String, @optional : Bool = false)
    end

    UNKNOWN = new(Kind::Unknown)
    NULL    = new(Kind::Null, optional: true)
    BOOL    = new(Kind::Bool)
    INT     = new(Kind::Int)
    FLOAT   = new(Kind::Float)
    STRING  = new(Kind::String)
    VEC2    = new(Kind::Vec2)
    VEC3    = new(Kind::Vec3)
    COLOR   = new(Kind::Color)

    NAMES = {
      "Bool" => BOOL, "Int" => INT, "Float" => FLOAT, "String" => STRING,
      "Vec2" => VEC2, "Vec3" => VEC3, "Color" => COLOR, "Null" => NULL,
    }

    # A list of *element*.
    def self.list(element : Type) : Type
      new(Kind::List, element)
    end

    # An enum called *name* whose values are *options*.
    def self.enum(name : String, options : Enumerable(String)) : Type
      new(Kind::Enum, enum_name: name, options: options.to_a)
    end

    # Parses `Int`, `Float?`, `List(String)`, `Enum(damage)` and so on.
    # Enum names are looked up in *enums*.
    def self.parse(text : String, enums : Hash(String, Type) = {} of String => Type) : Type
      TypeParser.new(text, enums).parse
    end

    # The element type of a list type.
    def element! : Type
      element || raise ArgumentError.new("#{self} isn't a list")
    end

    # The name of an enum type.
    def enum_name! : String
      enum_name || raise ArgumentError.new("#{self} isn't an enum")
    end

    # This type, allowing `null`.
    def or_null : Type
      return self if optional?
      Type.new(kind, element, enum_name, options, true)
    end

    # This type without `null`.
    def non_null : Type
      return self if !optional? || null?
      Type.new(kind, element, enum_name, options, false)
    end

    def unknown? : Bool
      kind.unknown?
    end

    def null? : Bool
      kind.null?
    end

    # Whether this is a non-optional `Int` or `Float`.
    def numeric? : Bool
      !optional? && (kind.int? || kind.float?)
    end

    # Whether this type, or anything inside it, is `Unknown`.
    def contains_unknown? : Bool
      unknown? || element.try(&.contains_unknown?) || false
    end

    def ==(other : Type) : Bool
      kind == other.kind && optional? == other.optional? && element == other.element && enum_name == other.enum_name
    end

    def hash(hasher)
      hasher = kind.hash(hasher)
      hasher = optional?.hash(hasher)
      hasher = element.hash(hasher)
      enum_name.hash(hasher)
    end

    def to_s(io : IO) : Nil
      case kind
      when .unknown? then io << '?'
      when .list?    then io << "List(" << element << ')'
      when .enum?    then io << "Enum(" << enum_name << ')'
      else                io << kind
      end
      io << '?' if optional? && !null? && !unknown?
    end

    def inspect(io : IO) : Nil
      to_s(io)
    end

    # :nodoc:
    class TypeParser
      def initialize(@text : String, @enums : Hash(String, Type))
        @pos = 0
      end

      def parse : Type
        type = parse_type
        skip_space
        fail("Unexpected #{@text[@pos..].inspect}") if @pos < @text.size
        type
      end

      private def parse_type : Type
        skip_space
        name = word
        type = case name
               when "List"
                 expect('(')
                 element = parse_type
                 expect(')')
                 Type.list(element)
               when "Enum"
                 expect('(')
                 skip_space
                 enum_name = word
                 expect(')')
                 @enums[enum_name]? || raise Error.new("Unknown enum #{enum_name}", code: "unknown_enum", actual: enum_name)
               else
                 NAMES[name]? || fail("Unknown type #{name.inspect}")
               end
        skip_space
        if @pos < @text.size && @text[@pos] == '?'
          @pos += 1
          type = type.or_null
        end
        type
      end

      private def word : String
        start = @pos
        while @pos < @text.size && (@text[@pos].ascii_alphanumeric? || @text[@pos] == '_')
          @pos += 1
        end
        fail("Expected a type name") if start == @pos
        @text[start...@pos]
      end

      private def expect(char : Char) : Nil
        skip_space
        fail("Expected `#{char}`") unless @pos < @text.size && @text[@pos] == char
        @pos += 1
      end

      private def skip_space : Nil
        while @pos < @text.size && @text[@pos].whitespace?
          @pos += 1
        end
      end

      private def fail(message : String) : NoReturn
        raise Error.new("#{message} in type #{@text.inspect}", code: "invalid_type", actual: @text)
      end
    end
  end
end

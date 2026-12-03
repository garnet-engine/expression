module Garnet::Expression
  # The typed environment an expression is checked against: the variables
  # it may read, the enums it may name, and the functions it may call.
  #
  # Variables are dotted paths. Declare them one at a time with `#variable`,
  # or answer for whole families of paths with a `#resolver` (a Data table
  # can resolve `items.<row>.<field>` from its schema without declaring
  # every row). When the checker meets `a.b.c`, it asks for `a.b.c`, then
  # `a.b`, then `a`, and treats what's left as members of the value
  # (`.x` of a `Vec2`, say).
  #
  # ```
  # schema = Garnet::Expression::Schema.new
  # schema.variable "gold", Garnet::Expression::Type::INT
  # schema.variable "target", Garnet::Expression::Type::VEC3.or_null
  # schema.enum "damage", %w(fire ice poison)
  # schema.resolver do |path|
  #   Garnet::Expression::Type::INT if path.size == 3 && path.segments[0] == "items" && path.segments[2] == "price"
  # end
  # ```
  class Schema
    alias Resolver = Proc(Path, Type?)

    getter functions : Functions
    @variables = {} of String => Type
    @enums = {} of String => Type
    @resolvers = [] of Resolver

    def initialize(@functions : Functions = Functions.standard)
    end

    # Declares the variable at *path* (dotted text or a `Path`) with *type*.
    def variable(path : String | Path, type : Type) : self
      key = path.is_a?(Path) ? path.key : Path.parse(path).key
      @variables[key] = type
      self
    end

    # Declares a variable whose type is written as text (`"Int?"`, `"List(Enum(damage))"`).
    def variable(path : String | Path, type : String) : self
      variable(path, parse_type(type))
    end

    # Declared variables by canonical path text.
    def variables : Hash(String, Type)
      @variables
    end

    # Adds a resolver that types paths not declared with `#variable`. It
    # returns `nil` for paths it doesn't know. Resolvers are asked in the
    # order they were added.
    def resolver(&block : Path -> Type?) : self
      @resolvers << block
      self
    end

    # Declares an enum and returns its type.
    def enum(name : String, options : Enumerable(String)) : Type
      type = Type.enum(name, options)
      @enums[name] = type
      type
    end

    def enum?(name : String) : Type?
      @enums[name]?
    end

    def enums : Hash(String, Type)
      @enums
    end

    # The type of exactly *path*, or `nil`.
    def lookup(path : Path) : Type?
      if type = @variables[path.key]?
        return type
      end
      @resolvers.each do |resolve|
        if type = resolve.call(path)
          return type
        end
      end
      nil
    end

    # Parses a type name, resolving enums declared in this schema.
    def parse_type(text : String) : Type
      Type.parse(text, @enums)
    end

    # The declared variable nearest to *name*, for "did you mean" hints.
    def suggest_variable(name : String) : String?
      Levenshtein.find(name, @variables.keys)
    end

    # The registered function nearest to *name*.
    def suggest_function(name : String) : String?
      Levenshtein.find(name, functions.names + ["if"])
    end
  end
end

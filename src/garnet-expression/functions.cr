module Garnet::Expression
  # One overload of a function an expression can call.
  #
  # The *typer* decides whether the overload accepts a list of argument
  # types; if it does, it returns a `Signature` with the parameter types the
  # arguments are converted to (an `Int` argument to a `Float` parameter,
  # say) and the result type. *impl* computes the result from evaluated
  # arguments. *crystal*, when given, lowers a call to Crystal source from
  # the arguments' source (see `CrystalEmitter`).
  #
  # A function is *pure* when its result depends only on its arguments; the
  # folder evaluates pure calls with constant arguments at compile time.
  class Function
    record Signature, params : Array(Type), result : Type

    alias Typer = Proc(Array(Type), Signature?)
    alias Impl = Proc(Array(Value), Value)
    alias Lowering = Proc(Array(String), String)

    getter name : String
    # A readable signature for error messages, such as `clamp(Int, Int, Int) -> Int`.
    getter description : String
    getter typer : Typer
    getter impl : Impl
    getter crystal : Lowering?
    getter? pure : Bool

    def initialize(@name : String, @description : String, @typer : Typer, @impl : Impl,
                   @crystal : Lowering? = nil, @pure : Bool = true)
    end

    # An overload with fixed parameter types.
    def self.typed(name : String, params : Array(Type), result : Type, impl : Impl,
                   crystal : Lowering? = nil, pure : Bool = true) : Function
      typer = Typer.new do |args|
        next unless args.size == params.size
        next unless args.zip(params).all? { |arg, param| Function.assignable?(arg, param) }
        Signature.new(params, result)
      end
      description = "#{name}(#{params.join(", ")}) -> #{result}"
      new(name, description, typer, impl, crystal, pure)
    end

    # Whether a value of type *from* can be passed where *to* is expected,
    # possibly after a conversion the checker inserts (`Int` to `Float`, a
    # string literal to an enum option, a list literal element by element).
    def self.assignable?(from : Type, to : Type) : Bool
      return true if from.unknown? || to.unknown?
      return to.optional? if from.null?
      return false if from.optional? && !to.optional?
      a, b = from.non_null, to.non_null
      return true if a == b
      return true if a.kind.int? && b.kind.float?
      return true if a.kind.string? && b.kind.enum?
      if a.kind.list? && b.kind.list?
        return assignable?(a.element!, b.element!)
      end
      false
    end
  end

  # The functions an expression may call, by name. Names may be dotted
  # (`quest.stage`), so hosts can namespace their own functions.
  #
  # `Functions.standard` holds the built-ins (see the README); `Functions.new`
  # starts empty, for languages that allow no calls at all.
  #
  # ```
  # functions = Garnet::Expression::Functions.standard
  # functions.register("damage", [Garnet::Expression::Type::INT, Garnet::Expression::Type::FLOAT],
  #   Garnet::Expression::Type::FLOAT) { |args| args[0].as(Int64) * args[1].as(Float64) }
  # ```
  class Functions
    @overloads = {} of String => Array(Function)

    # A registry holding the built-in functions.
    def self.standard : Functions
      Builtins.install(new)
    end

    # Adds *function* as another overload of its name. Overloads are tried in
    # the order they were registered.
    def register(function : Function) : self
      (@overloads[function.name] ||= [] of Function) << function
      self
    end

    # Registers an overload with fixed parameter types. The block computes
    # the result from the evaluated arguments, which arrive already
    # converted to *params* (an `Int` passed to a `Float` parameter is a
    # `Float64`).
    def register(name : String, params : Array(Type), result : Type, *,
                 crystal : Function::Lowering? = nil, pure : Bool = true,
                 &impl : Array(Value) -> Value) : self
      register(Function.typed(name, params, result, impl, crystal, pure))
    end

    # The overloads registered under *name*.
    def []?(name : String) : Array(Function)?
      @overloads[name]?
    end

    def has?(name : String) : Bool
      @overloads.has_key?(name)
    end

    # Removes every overload of *name*.
    def remove(name : String) : self
      @overloads.delete(name)
      self
    end

    def names : Array(String)
      @overloads.keys.sort!
    end

    # A copy that can be extended without changing this registry.
    def dup : Functions
      copy = Functions.new
      @overloads.each { |_, overloads| overloads.each { |function| copy.register(function) } }
      copy
    end
  end
end

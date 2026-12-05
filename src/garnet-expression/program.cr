module Garnet::Expression
  # A checked, folded and compiled expression, ready to evaluate any number
  # of times.
  #
  # ```
  # program = Garnet::Expression.compile("round(price * 0.4)", schema)
  # program.type         # => Int
  # program.dependencies # => [price]
  # program.int(env)     # => 60
  # ```
  class Program
    getter source : String
    getter ast : AST::Node
    # The typed tree after constant folding.
    getter ir : IR::Node
    # The result type, as checked (folding never changes it).
    getter type : Type

    @thunk : Compiler::Thunk
    @dependencies : Array(Path)? = nil

    def initialize(@source : String, @ast : AST::Node, @ir : IR::Node, @type : Type)
      @thunk = Compiler.compile(@ir)
    end

    # The variables the expression reads, in order of first appearance.
    # Branches that folding removed don't count.
    def dependencies : Array(Path)
      @dependencies ||= ir.refs.map(&.path).uniq!
    end

    # The names of the functions the expression calls.
    def functions : Array(String)
      ir.calls.map(&.function.name).uniq!
    end

    # Whether the expression folded to a constant (it reads nothing).
    def constant? : Bool
      ir.is_a?(IR::Const)
    end

    def evaluate(env : Environment = EmptyEnvironment.new) : Value
      @thunk.call(env)
    end

    def bool(env : Environment = EmptyEnvironment.new) : Bool
      expect(Type::BOOL)
      evaluate(env).as(Bool)
    end

    def int(env : Environment = EmptyEnvironment.new) : Int64
      expect(Type::INT)
      evaluate(env).as(Int64)
    end

    # The result as a `Float64`; `Int` results convert.
    def float(env : Environment = EmptyEnvironment.new) : Float64
      raise ArgumentError.new("Expression has type #{type}, not Float") unless type.numeric?
      Runtime.to_f(evaluate(env))
    end

    def string(env : Environment = EmptyEnvironment.new) : String
      expect(Type::STRING)
      evaluate(env).as(String)
    end

    # Canonical source of the expression as written.
    def to_source : String
      ast.to_source
    end

    # Source of the expression after folding.
    def folded_source : String
      ir.to_source
    end

    # The expression as a Crystal expression. See `CrystalEmitter`.
    def to_crystal(env : String = "env", ref : CrystalEmitter::RefLowering? = nil) : String
      CrystalEmitter.new(env, ref).emit(ir)
    end

    # The expression as a Crystal method taking the environment:
    #
    # ```text
    # def can_open(env : ::Garnet::Expression::Environment) : Bool
    #   (env.fetch(...) >= 50_i64)
    # end
    # ```
    def to_crystal_method(name : String, env_type : String = "::Garnet::Expression::Environment",
                          ref : CrystalEmitter::RefLowering? = nil) : String
      "def #{name}(env : #{env_type}) : #{CrystalEmitter.type_name(type)}\n  #{to_crystal("env", ref)}\nend\n"
    end

    private def expect(wanted : Type) : Nil
      raise ArgumentError.new("Expression has type #{type}, not #{wanted}") unless type == wanted
    end
  end

  # The outcome of `Expression.check`: a program, or the errors that
  # prevented one.
  struct CheckResult
    getter program : Program?
    getter errors : Array(Error)

    def initialize(@program : Program?, @errors : Array(Error))
    end

    def ok? : Bool
      errors.empty?
    end
  end

  # Parses *source*. Raises `Error` on a syntax error.
  def self.parse(source : String) : AST::Node
    Parser.parse(source)
  end

  # *source* in canonical form.
  #
  # ```
  # Garnet::Expression.format("gold>=50&&!met_aria") # => "gold >= 50 and not met_aria"
  # ```
  def self.format(source : String) : String
    parse(source).to_source
  end

  # Parses, checks and compiles *source*, collecting every error instead of
  # raising. When *expected* is given, the result must convert to it.
  def self.check(source : String, schema : Schema, expected : Type? = nil) : CheckResult
    ast = begin
      parse(source)
    rescue error : Error
      return CheckResult.new(nil, [error])
    end
    checker = Checker.new(schema)
    ir = checker.check(ast, expected)
    return CheckResult.new(nil, checker.errors) unless checker.errors.empty?
    folder = Folder.new
    folded = folder.fold(ir)
    return CheckResult.new(nil, folder.errors) unless folder.errors.empty?
    CheckResult.new(Program.new(source, ast, folded, ir.type), [] of Error)
  end

  # Like `check`, but raises the first error.
  def self.compile(source : String, schema : Schema, expected : Type? = nil) : Program
    result = check(source, schema, expected)
    result.program || raise result.errors.first
  end
end

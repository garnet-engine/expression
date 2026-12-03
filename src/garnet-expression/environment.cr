module Garnet::Expression
  # Supplies variable values when a `Program` runs.
  #
  # `#fetch` returns the value at a path, or `nil` when there is none (which
  # is an error for variables that aren't optional). `Int` values are
  # accepted where a `Float` is declared, and option names (`String`) where
  # an enum is declared.
  #
  # `#revision` is optional. An environment that returns a number which
  # changes whenever the value at a path changes lets a `Memo` skip
  # re-evaluating expressions whose inputs didn't change.
  abstract class Environment
    abstract def fetch(path : Path) : Value

    # A number that changes whenever the value at *path* changes, or `nil`
    # if this environment doesn't track revisions.
    def revision(path : Path) : UInt64?
      nil
    end
  end

  # An environment with no variables, for constant expressions.
  class EmptyEnvironment < Environment
    def fetch(path : Path) : Value
      nil
    end

    def revision(path : Path) : UInt64?
      0_u64
    end
  end

  # An environment backed by a hash from dotted path text to value, which
  # tracks a revision per path.
  #
  # ```
  # env = Garnet::Expression::HashEnvironment.new
  # env["gold"] = 80
  # env["items.`iron-sword`.price"] = 150
  # ```
  class HashEnvironment < Environment
    @values = {} of String => Value
    @revisions = {} of String => UInt64
    @counter = 0_u64

    def initialize
    end

    def initialize(values : Hash(String, _))
      values.each { |key, value| self[key] = value }
    end

    # Sets the value at *path*; any `Int`, `Float` or array converts as in
    # `Expression.value`.
    def []=(path : String | Path, value) : Nil
      key = key_for(path)
      @values[key] = Expression.value(value)
      @counter += 1
      @revisions[key] = @counter
    end

    def []?(path : String | Path) : Value
      @values[key_for(path)]?
    end

    def delete(path : String | Path) : Nil
      key = key_for(path)
      return unless @values.has_key?(key)
      @values.delete(key)
      @counter += 1
      @revisions[key] = @counter
    end

    def fetch(path : Path) : Value
      @values[path.key]?
    end

    def revision(path : Path) : UInt64?
      @revisions[path.key]? || 0_u64
    end

    private def key_for(path : String | Path) : String
      path.is_a?(Path) ? path.key : Path.parse(path).key
    end
  end

  # An environment that asks a block for each value.
  class ProcEnvironment < Environment
    def initialize(&@fetcher : Path -> Value)
    end

    def fetch(path : Path) : Value
      @fetcher.call(path)
    end
  end
end

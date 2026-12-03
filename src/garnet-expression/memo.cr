module Garnet::Expression
  # Caches a program's result and re-evaluates only when one of its
  # dependencies changed revision: pull-based recompute.
  #
  # The environment must report revisions (`Environment#revision`); when it
  # returns `nil` for any dependency, the memo evaluates every time.
  #
  # ```
  # memo = Garnet::Expression::Memo.new(program)
  # memo.value(env) # evaluates
  # memo.value(env) # cached
  # env["gold"] = 90
  # memo.value(env) # evaluates again
  # ```
  class Memo
    getter program : Program
    # How many times the program actually ran.
    getter evaluations = 0

    @revisions : Array(UInt64?)? = nil
    @value : Value = nil

    def initialize(@program : Program)
    end

    def value(env : Environment) : Value
      revisions = current(env)
      return @value unless stale?(revisions)
      @value = program.evaluate(env)
      @evaluations += 1
      @revisions = revisions
      @value
    end

    # Whether the next `#value` would evaluate.
    def stale?(env : Environment) : Bool
      stale?(current(env))
    end

    # Forgets the cached value.
    def invalidate : Nil
      @revisions = nil
    end

    private def current(env : Environment) : Array(UInt64?)
      program.dependencies.map { |path| env.revision(path).as(UInt64?) }
    end

    private def stale?(revisions : Array(UInt64?)) : Bool
      previous = @revisions
      previous.nil? || previous != revisions || revisions.any?(Nil)
    end
  end
end

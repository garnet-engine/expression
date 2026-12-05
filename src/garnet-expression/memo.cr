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
      return @value unless stale?(env)
      @value = program.evaluate(env)
      @evaluations += 1
      record_revisions(env)
      @value
    end

    # Whether the next `#value` would evaluate.
    def stale?(env : Environment) : Bool
      previous = @revisions
      return true unless previous
      deps = program.dependencies
      return true unless previous.size == deps.size
      deps.each_with_index do |path, idx|
        rev = env.revision(path)
        return true if rev.nil? || previous.unsafe_fetch(idx) != rev
      end
      false
    end

    # Forgets the cached value.
    def invalidate : Nil
      @revisions = nil
    end

    private def record_revisions(env : Environment) : Nil
      deps = program.dependencies
      buf = @revisions
      if buf && buf.size == deps.size
        deps.each_with_index { |path, idx| buf[idx] = env.revision(path) }
      else
        @revisions = deps.map { |path| env.revision(path).as(UInt64?) }
      end
    end
  end
end

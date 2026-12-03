module Garnet::Expression
  # Which computed values depend on which inputs, for spreadsheet-style
  # recompute.
  #
  # Each node (a computed cell, a column formula, a derived variable) is set
  # with the names it reads, usually `Program#dependencies` as path text.
  # Names that aren't nodes themselves are plain inputs. The graph finds
  # cycles, orders nodes so each comes after what it reads, and lists what
  # must be recomputed when inputs change.
  #
  # ```
  # graph = Garnet::Expression::DependencyGraph.new
  # graph.set("sell_price", ["price"])
  # graph.set("profit", ["sell_price", "cost"])
  # graph.order                                # => ["sell_price", "profit"]
  # graph.affected(["price"])                  # => ["sell_price", "profit"]
  # graph.cycle_with("sell_price", ["profit"]) # => ["sell_price", "profit", "sell_price"]
  # ```
  class DependencyGraph
    @dependencies = {} of String => Array(String)

    # Sets what *node* reads, replacing what it read before.
    def set(node : String, dependencies : Enumerable(String)) : self
      @dependencies[node] = dependencies.to_a.uniq
      self
    end

    def remove(node : String) : self
      @dependencies.delete(node)
      self
    end

    def has?(node : String) : Bool
      @dependencies.has_key?(node)
    end

    def nodes : Array(String)
      @dependencies.keys
    end

    # What *node* reads directly.
    def dependencies(node : String) : Array(String)
      @dependencies[node]? || [] of String
    end

    # The nodes that read *name* directly.
    def dependents(name : String) : Array(String)
      @dependencies.compact_map { |node, reads| node if reads.includes?(name) }
    end

    # Every cycle, as the nodes in it (each strongly connected group of two
    # or more nodes, and each node that reads itself).
    def cycles : Array(Array(String))
      Tarjan.new(@dependencies).run.select do |group|
        group.size > 1 || dependencies(group[0]).includes?(group[0])
      end
    end

    # The cycle that setting *node* to read *dependencies* would create, as
    # a path from *node* back to itself, or `nil` if there would be none.
    # Use it to reject a formula before committing it.
    def cycle_with(node : String, dependencies : Enumerable(String)) : Array(String)?
      dependencies.each do |start|
        if path = path_between(start, node)
          return [node] + path
        end
      end
      nil
    end

    # All nodes, each after the nodes it reads. Raises a `cycle` error if
    # the graph has a cycle.
    def order : Array(String)
      sort(nodes)
    end

    # The nodes that must be recomputed when the names in *changed* change:
    # every node that reads them, directly or through other nodes, in
    # dependency order. Raises a `cycle` error if any of them are in a cycle.
    def affected(changed : Enumerable(String)) : Array(String)
      reverse = Hash(String, Array(String)).new { |hash, key| hash[key] = [] of String }
      @dependencies.each { |node, reads| reads.each { |name| reverse[name] << node } }
      seen = Set(String).new
      queue = changed.to_a
      until queue.empty?
        name = queue.shift
        reverse[name]?.try &.each do |node|
          queue << node if seen.add?(node)
        end
      end
      sort(nodes.select { |node| seen.includes?(node) })
    end

    private def sort(subset : Array(String)) : Array(String)
      wanted = subset.to_set
      state = {} of String => Symbol
      sorted = [] of String
      stack = [] of String
      visit = uninitialized Proc(String, Nil)
      visit = ->(node : String) do
        case state[node]?
        when :done then return
        when :active
          cycle = stack[stack.index!(node)..] + [node]
          raise Error.new("Formulas depend on each other in a cycle: #{cycle.join(" -> ")}", code: "cycle",
            path: node, actual: cycle.join(" -> "))
        end
        state[node] = :active
        stack << node
        dependencies(node).each { |name| visit.call(name) if has?(name) }
        stack.pop
        state[node] = :done
        sorted << node if wanted.includes?(node)
        nil
      end
      subset.each { |node| visit.call(node) }
      sorted
    end

    # A dependency path from *from* to *to* (inclusive of both), or `nil`.
    private def path_between(from : String, to : String) : Array(String)?
      return [to] if from == to
      parents = {from => from}
      queue = [from]
      until queue.empty?
        current = queue.shift
        dependencies(current).each do |name|
          next if parents.has_key?(name)
          parents[name] = current
          if name == to
            path = [name]
            while path.last != from
              path << parents[path.last]
            end
            return path.reverse
          end
          queue << name
        end
      end
      nil
    end

    # :nodoc:
    class Tarjan
      @index = 0
      @indices = {} of String => Int32
      @lowlinks = {} of String => Int32
      @stack = [] of String
      @on_stack = Set(String).new
      @groups = [] of Array(String)

      def initialize(@edges : Hash(String, Array(String)))
      end

      def run : Array(Array(String))
        @edges.each_key { |node| connect(node) unless @indices.has_key?(node) }
        @groups
      end

      private def connect(node : String) : Nil
        @indices[node] = @lowlinks[node] = @index
        @index += 1
        @stack << node
        @on_stack << node
        (@edges[node]? || [] of String).each do |name|
          next unless @edges.has_key?(name)
          if !@indices.has_key?(name)
            connect(name)
            @lowlinks[node] = ::Math.min(@lowlinks[node], @lowlinks[name])
          elsif @on_stack.includes?(name)
            @lowlinks[node] = ::Math.min(@lowlinks[node], @indices[name])
          end
        end
        return unless @lowlinks[node] == @indices[node]
        group = [] of String
        loop do
          member = @stack.pop
          @on_stack.delete(member)
          group << member
          break if member == node
        end
        @groups << group.reverse
      end
    end
  end
end

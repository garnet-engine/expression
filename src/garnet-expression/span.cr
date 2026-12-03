module Garnet::Expression
  # A range of source text.
  #
  # *offset* and *size* are in bytes; *line* and *column* (both 1-based,
  # column in characters) locate where the range starts.
  struct Span
    getter offset : Int32
    getter size : Int32
    getter line : Int32
    getter column : Int32

    def initialize(@offset : Int32, @size : Int32, @line : Int32, @column : Int32)
    end

    # The byte offset just past the end of the range.
    def finish : Int32
      offset + size
    end

    # A span from the start of `self` to the end of *other*.
    def to(other : Span) : Span
      Span.new(offset, ::Math.max(other.finish, finish) - offset, line, column)
    end

    # Writes `{"offset": 4, "size": 3, "line": 1, "column": 5}`.
    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "offset", offset
        json.field "size", size
        json.field "line", line
        json.field "column", column
      end
    end

    # Writes `line:column`.
    def to_s(io : IO) : Nil
      io << line << ':' << column
    end
  end
end

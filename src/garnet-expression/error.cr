module Garnet::Expression
  # Reports a problem with an expression: a syntax error, a type error, or a
  # failure while evaluating.
  #
  # Like `Garnet::SceneData::Error`, every error has a stable *code* that
  # tools and agents can branch on, plus what was *expected* and what was
  # *actual* where that applies. Expression errors also carry the *span* of
  # the offending source text, and a *path* when a variable is involved.
  # `#to_json` writes all of them:
  #
  # ```json
  # {"code": "type_mismatch", "message": "Can't apply `+` to Int and String",
  #  "span": {"offset": 0, "size": 9, "line": 1, "column": 1},
  #  "expected": "two numbers, two strings or two vectors", "actual": "Int + String"}
  # ```
  class Error < Garnet::Error
    # Error codes, for tools to branch on. Messages may change; codes don't.
    CODES = {
      "invalid"              => "Anything without a more specific code",
      "unexpected_character" => "A character that can't start a token",
      "unterminated_string"  => "A string or quoted name without its closing quote",
      "invalid_escape"       => "An unknown backslash escape in a string",
      "invalid_number"       => "A number literal that is malformed or out of range",
      "unexpected_token"     => "A token the grammar doesn't allow here",
      "unexpected_end"       => "The source ended in the middle of an expression",
      "too_complex"          => "The expression nests deeper than the parser allows",
      "unknown_variable"     => "A name or dotted path the schema doesn't declare",
      "unknown_function"     => "A function name the registry doesn't hold",
      "unknown_member"       => "A member (such as `.x`) the value's type doesn't have",
      "unknown_enum"         => "An enum name the schema doesn't declare",
      "unknown_option"       => "An option that isn't part of its enum",
      "invalid_type"         => "A type name that can't be parsed",
      "type_mismatch"        => "An operand or result has the wrong type",
      "invalid_arguments"    => "No overload of a function accepts these arguments",
      "optional_not_handled" => "An optional value is used without handling null",
      "not_comparable"       => "Values of this type can't be ordered",
      "division_by_zero"     => "A division or modulo by zero",
      "index_out_of_range"   => "A list index outside the list",
      "empty_list"           => "A function that needs at least one element got an empty list",
      "overflow"             => "An integer result outside the 64-bit range",
      "null_value"           => "The environment had no value for a variable that isn't optional",
      "invalid_value"        => "The environment gave a value of the wrong type",
      "cycle"                => "Formulas depend on each other in a cycle",
      "not_lowerable"        => "A function has no Crystal lowering",
    }

    getter code : String
    getter span : Span?
    getter path : String?
    getter expected : String?
    getter actual : String?

    def initialize(message : String, *, @code : String = "invalid", @span : Span? = nil, @path : String? = nil,
                   @expected : String? = nil, @actual : String? = nil)
      raise ArgumentError.new("Unknown expression error code #{@code}") unless CODES.has_key?(@code)
      super(message)
    end

    # A copy of this error located at *span*, unless it already has a span.
    def at(span : Span) : Error
      return self if @span
      Error.new(message || "", code: code, span: span, path: path, expected: expected, actual: actual)
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "code", code
        json.field "message", message
        span.try { |value| json.field "span", value }
        path.try { |value| json.field "path", value }
        expected.try { |value| json.field "expected", value }
        actual.try { |value| json.field "actual", value }
      end
    end

    # The message, followed by the offending line of *source* with the
    # span underlined:
    #
    # ```text
    # 1:15: Unknown variable `gld`; did you mean `gold`?
    #   gold >= 5 and gld
    #                 ^^^
    # ```
    def excerpt(source : String) : String
      where = span
      return message || "" unless where
      line_text = source.lines[where.line - 1]? || ""
      line_end = line_text.size
      start = (where.column - 1).clamp(0, line_end)
      length = source.byte_slice(where.offset, ::Math.max(where.size, 0)).size
      length = (line_end - start).clamp(1, ::Math.max(length, 1))
      String.build do |io|
        io << where << ": " << message << '\n'
        io << "  " << line_text << '\n'
        io << "  " << " " * start << "^" * length
      end
    end
  end
end

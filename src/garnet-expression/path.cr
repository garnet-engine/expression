module Garnet::Expression
  # A dotted reference such as `gold`, `player.stats.hp` or
  # ``items.`iron-sword`.price``, resolved by the host's `Environment`.
  #
  # Segments that aren't plain identifiers (or that are keywords) are
  # quoted with backticks in the canonical text, `#key`, which is also the
  # form `HashEnvironment` stores values under.
  struct Path
    KEYWORDS = %w[true false null and or not]

    getter segments : Array(String)
    getter key : String

    def initialize(@segments : Array(String))
      raise ArgumentError.new("A path needs at least one segment") if @segments.empty?
      @segments.each do |segment|
        if segment.empty? || segment.includes?('`') || segment.includes?('\n')
          raise ArgumentError.new("Invalid path segment #{segment.inspect}")
        end
      end
      @key = @segments.join('.') { |segment| Path.quote(segment) }
    end

    # Parses dotted text, with backticks around segments that aren't identifiers.
    #
    # ```
    # Garnet::Expression::Path.parse("items.`iron-sword`.price").segments # => ["items", "iron-sword", "price"]
    # ```
    def self.parse(text : String) : Path
      segments = [] of String
      reader = Char::Reader.new(text)
      loop do
        if reader.current_char == '`'
          reader.next_char
          start = reader.pos
          while reader.has_next? && reader.current_char != '`'
            reader.next_char
          end
          raise Error.new("Unterminated quoted segment in path #{text}", code: "unterminated_string") unless reader.current_char == '`'
          segment = text.byte_slice(start, reader.pos - start)
          reader.next_char
        else
          start = reader.pos
          while reader.has_next? && reader.current_char != '.'
            reader.next_char
          end
          segment = text.byte_slice(start, reader.pos - start)
          if !identifier?(segment) || KEYWORDS.includes?(segment)
            raise Error.new("Invalid path segment #{segment.inspect} in #{text}; quote it with backticks",
              code: "unexpected_character", expected: "an identifier", actual: segment)
          end
        end
        raise Error.new("Empty path segment in #{text}", code: "unexpected_token") if segment.empty?
        segments << segment
        break unless reader.has_next?
        raise Error.new("Expected `.` in path #{text}", code: "unexpected_character") unless reader.current_char == '.'
        reader.next_char
      end
      new(segments)
    end

    # Whether *text* is a plain identifier: a letter or `_`, then letters, digits or `_`.
    def self.identifier?(text : String) : Bool
      return false if text.empty?
      first = text[0]
      return false unless first.ascii_letter? || first == '_'
      text.each_char.all? { |char| char.ascii_alphanumeric? || char == '_' }
    end

    # *segment* as source text: bare if it's an identifier, backtick-quoted otherwise.
    def self.quote(segment : String) : String
      identifier?(segment) && !KEYWORDS.includes?(segment) ? segment : "`#{segment}`"
    end

    # The first *count* segments.
    def prefix(count : Int32) : Path
      Path.new(segments[0, count])
    end

    def size : Int32
      segments.size
    end

    def ==(other : Path) : Bool
      key == other.key
    end

    def hash(hasher)
      key.hash(hasher)
    end

    def to_s(io : IO) : Nil
      io << key
    end
  end
end

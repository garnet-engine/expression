require "../../src/garnet-expression"

alias E = Garnet::Expression

def test_schema : E::Schema
  schema = E::Schema.new
  schema.enum "damage", %w[fire ice poison]
  {
    "gold" => "Int", "price" => "Int", "cost" => "Int", "rate" => "Float", "name" => "String",
    "met_aria" => "Bool", "target" => "Vec3?", "pos" => "Vec2", "tint" => "Color", "hp" => "Int?",
    "speed" => "Float?", "nickname" => "String?", "tags" => "List(String)", "scores" => "List(Int)",
    "weights" => "List(Float)", "kind" => "Enum(damage)", "weak_to" => "Enum(damage)?",
    "player.stats.level" => "Int", "player.position" => "Vec3", "maybe_list" => "List(Int)?",
  }.each { |path, type| schema.variable(path, type) }
  schema.resolver do |path|
    segments = path.segments
    next unless segments.size == 3 && segments[0] == "items"
    case segments[2]
    when "price" then E::Type::INT
    when "name"  then E::Type::STRING
    end
  end
  schema
end

def test_env : E::HashEnvironment
  env = E::HashEnvironment.new
  env["gold"] = 120
  env["price"] = 150
  env["cost"] = 40
  env["rate"] = 0.25
  env["name"] = "Aria"
  env["met_aria"] = false
  env["target"] = Garnet::Math::Vec3.new(1, 2, 3)
  env["pos"] = Garnet::Math::Vec2.new(3, 4)
  env["tint"] = Garnet::Color.new(1, 0.5, 0.25, 1)
  env["hp"] = nil
  env["speed"] = 2.5
  env["tags"] = ["boss", "undead"]
  env["scores"] = [3, 9, 4]
  env["weights"] = [0.5, 1.5]
  env["kind"] = "ice"
  env["player.stats.level"] = 7
  env["player.position"] = Garnet::Math::Vec3.new(0, 1, 0)
  env["items.sword.price"] = 150
  env["items.`iron-axe`.price"] = 90
  env["items.sword.name"] = "Sword"
  env
end

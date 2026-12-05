require "spec"
require "../src/garnet-expression"

enum ExprSpecAIState
  Idle
  Chase
  Attack
end

@[Garnet::Reflect::Type(id: "spec.actor", role: :component)]
struct ExprSpecActor
  include Garnet::Reflect::Object

  @[Garnet::Reflect::Field]
  getter hp : Int32 = 100

  @[Garnet::Reflect::Field]
  getter speed : Float32 = 6.5_f32

  @[Garnet::Reflect::Field]
  getter state : ExprSpecAIState = ExprSpecAIState::Idle

  @[Garnet::Reflect::Field]
  getter position : Garnet::Math::Vec3 = Garnet::Math::Vec3.zero

  @[Garnet::Reflect::Field(visible_if: "state == 'chase' and speed > 4.0")]
  getter enrage_bonus : Float32 = 1.5_f32

  def initialize(
    @hp : Int32 = 100,
    @speed : Float32 = 6.5_f32,
    @state : ExprSpecAIState = ExprSpecAIState::Idle,
    @position : Garnet::Math::Vec3 = Garnet::Math::Vec3.zero,
    @enrage_bonus : Float32 = 1.5_f32,
  )
  end
end

describe "Garnet::Expression::Reflect" do
  it "auto-registers Schema from Reflect::TypeInfo and evaluates against ReflectEnvironment" do
    schema = Garnet::Expression::Schema.new
    schema.register_reflected(ExprSpecActor.reflect_type_info)

    prog = Garnet::Expression.compile("hp > 50 and position.y >= 2.0", schema)
    env = Garnet::Expression::ReflectEnvironment.new(
      ExprSpecActor.new(hp: 80, position: Garnet::Math::Vec3.new(1_f32, 3_f32, 0_f32))
    )

    memo = Garnet::Expression::Memo.new(prog)
    memo.value(env).should be_true
    memo.value(env).should be_true
    memo.evaluations.should eq(1)

    env.update(ExprSpecActor.new(hp: 20, position: Garnet::Math::Vec3.new(1_f32, 3_f32, 0_f32)))
    memo.value(env).should be_false
    memo.evaluations.should eq(2)
  end

  it "evaluates expression-based Reflect::VisibilityRule predicates" do
    schema = Garnet::Expression::Schema.new
    schema.register_reflected(ExprSpecActor.reflect_type_info)

    enrage = ExprSpecActor.reflect_type_info.field?("enrage_bonus") || raise "missing field"
    rule = enrage.visibility || raise "missing visibility"

    idle_env = Garnet::Expression::ReflectEnvironment.new(ExprSpecActor.new(state: ExprSpecAIState::Idle, speed: 6.0_f32))
    Garnet::Expression.evaluate_visibility(rule, idle_env, schema).should be_false

    chase_env = Garnet::Expression::ReflectEnvironment.new(ExprSpecActor.new(state: ExprSpecAIState::Chase, speed: 6.0_f32))
    Garnet::Expression.evaluate_visibility(rule, chase_env, schema).should be_true
  end
end

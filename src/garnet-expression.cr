require "json"
require "levenshtein"
require "garnet-reflect"
require "garnet-math"
require "garnet-color"

class Garnet::Error < Exception
end

# A small, closed, typed expression language for game data: conditions,
# formulas and gates.
#
# Source text is parsed into an `AST`, checked against a `Schema` into a
# typed `IR`, constant-folded, and compiled into a closure tree that a
# `Program` evaluates against an `Environment`. There are no loops, no
# user-defined functions and no I/O: only the operators of the grammar and
# the functions a `Functions` registry holds.
#
# ```
# schema = Garnet::Expression::Schema.new
# schema.variable "gold", Garnet::Expression::Type::INT
# schema.variable "met_aria", Garnet::Expression::Type::BOOL
# program = Garnet::Expression.compile("gold >= 50 and not met_aria", schema)
# env = Garnet::Expression::HashEnvironment.new
# env["gold"] = 80
# env["met_aria"] = false
# program.bool(env) # => true
# ```
module Garnet::Expression
  VERSION = "0.1.0"
end

require "./garnet-expression/span"
require "./garnet-expression/error"
require "./garnet-expression/path"
require "./garnet-expression/types"
require "./garnet-expression/value"
require "./garnet-expression/lexer"
require "./garnet-expression/ast"
require "./garnet-expression/parser"
require "./garnet-expression/printer"
require "./garnet-expression/runtime"
require "./garnet-expression/functions"
require "./garnet-expression/builtins"
require "./garnet-expression/schema"
require "./garnet-expression/environment"
require "./garnet-expression/ir"
require "./garnet-expression/checker"
require "./garnet-expression/compiler"
require "./garnet-expression/folder"
require "./garnet-expression/crystal_emitter"
require "./garnet-expression/program"
require "./garnet-expression/dependency_graph"
require "./garnet-expression/memo"
require "./garnet-expression/conditions"
require "./garnet-expression/json"
require "./garnet-expression/reflect"

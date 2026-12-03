require "spec"
require "./support/fixtures"

def evaluate(source : String, env : E::Environment = test_env, schema : E::Schema = test_schema) : E::Value
  E.compile(source, schema).evaluate(env)
end

def errors_of(source : String, schema : E::Schema = test_schema, expected : E::Type? = nil) : Array(E::Error)
  result = E.check(source, schema, expected)
  result.ok?.should be_false
  result.errors
end

def error_of(source : String, schema : E::Schema = test_schema, expected : E::Type? = nil) : E::Error
  errors_of(source, schema, expected).first
end

def syntax_error(source : String) : E::Error
  expect_raises(E::Error) { E.parse(source) }
end

def runtime_error(source : String, env : E::Environment = test_env) : E::Error
  program = E.compile(source, test_schema)
  expect_raises(E::Error) { program.evaluate(env) }
end

require "test_helper"

class Assistant::FunctionToolCallerTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @caller = Assistant::FunctionToolCaller.new([ Assistant::Function::GetTransactions.new(@user) ])
  end

  test "get_transactions ignores arguments that aren't search filters" do
    tool_call = fulfill("get_transactions", { page: "1", order: "desc", page_size: "50", categories: [ "Food & Drink" ] })

    result = tool_call.function_result.with_indifferent_access
    assert_nil result[:error]
    assert_equal 1, result[:page]
  end

  test "a failing function returns its error to the model" do
    tool_call = fulfill("get_transactions", { page: 1, order: "desc", start_date: "not a date" }) do
      Assistant::Function::GetTransactions.any_instance.stubs(:call).raises(ArgumentError, "invalid date")
    end

    assert_match(/invalid date/, tool_call.function_result.with_indifferent_access[:error])
  end

  test "an unknown function returns an error to the model" do
    tool_call = fulfill("get_budget", {})

    assert_match(/Unknown function/, tool_call.function_result.with_indifferent_access[:error])
  end

  private
    def fulfill(name, args)
      yield if block_given?

      request = Provider::LlmConcept::ChatFunctionRequest.new(id: "1", call_id: "call_1", function_name: name, function_args: args.to_json)
      @caller.fulfill_requests([ request ]).first
    end
end

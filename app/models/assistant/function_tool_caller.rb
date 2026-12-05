class Assistant::FunctionToolCaller
  Error = Class.new(StandardError)
  FunctionExecutionError = Class.new(Error)

  attr_reader :functions

  def initialize(functions = [])
    @functions = functions
  end

  # A function that fails returns its error as the result, so the model can
  # correct its arguments (or explain the problem) instead of the whole
  # response failing.
  def fulfill_requests(function_requests)
    function_requests.map do |function_request|
      result = begin
        execute(function_request)
      rescue FunctionExecutionError => e
        Rails.logger.warn("Assistant function call failed: #{e.message}")
        { error: e.message }
      end

      ToolCall::Function.from_function_request(function_request, result)
    end
  end

  def function_definitions
    functions.map(&:to_definition)
  end

  private
    def execute(function_request)
      fn = find_function(function_request)
      raise "Unknown function. Available functions: #{functions.map(&:name).join(", ")}" unless fn

      fn_args = JSON.parse(function_request.function_args.presence || "{}")
      fn.call(fn_args)
    rescue => e
      raise FunctionExecutionError.new(
        "Error calling function #{function_request.function_name} with arguments #{fn_args}: #{e.message}"
      )
    end

    def find_function(function_request)
      functions.find { |f| f.name == function_request.function_name }
    end
end

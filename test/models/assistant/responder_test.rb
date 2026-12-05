require "test_helper"

class Assistant::ResponderTest < ActiveSupport::TestCase
  # Plays back canned responses, streaming them like a real provider
  class ScriptedLlm
    attr_reader :calls, :max_function_rounds

    def initialize(responses, max_function_rounds:)
      @responses = responses
      @max_function_rounds = max_function_rounds
      @calls = []
    end

    def chat_response(_prompt, **options)
      calls << options
      response = @responses.shift

      response.messages.each do |message|
        options[:streamer].call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: message.output_text))
      end
      options[:streamer].call(Provider::LlmConcept::ChatStreamChunk.new(type: "response", data: response))

      Provider::Response.new(success?: true, data: response, error: nil)
    end
  end

  setup do
    user = users(:family_admin)
    Assistant::Function::GetAccounts.any_instance.stubs(:call).returns({ accounts: [] })
    @function_tool_caller = Assistant::FunctionToolCaller.new([ Assistant::Function::GetAccounts.new(user) ])
    @message = UserMessage.new(content: "What are my accounts?", ai_model: "local-model")
  end

  test "allows several rounds of function calls when the provider does" do
    llm = ScriptedLlm.new([ function_call_response, function_call_response, text_response("Done") ], max_function_rounds: 4)

    text, tool_call_rounds = respond_with(llm)

    assert_equal "Done", text
    assert_equal 2, tool_call_rounds
    assert_equal 3, llm.calls.size
    assert_equal 2, llm.calls.last[:function_results].size
    assert llm.calls.all? { |call| call[:functions].any? }
  end

  test "the last round has no functions, so the model has to answer" do
    llm = ScriptedLlm.new([ function_call_response, function_call_response, text_response("Done") ], max_function_rounds: 2)

    text, _ = respond_with(llm)

    assert_equal "Done", text
    assert llm.calls[1][:functions].any?
    assert_empty llm.calls[2][:functions]
  end

  test "single-round providers ignore function requests in the follow-up" do
    llm = ScriptedLlm.new([ function_call_response, function_call_response ], max_function_rounds: 1)

    text, tool_call_rounds = respond_with(llm)

    assert_equal "", text
    assert_equal 1, tool_call_rounds
    assert_equal 2, llm.calls.size
    assert llm.calls.last[:functions].any?
  end

  test "passes the conversation history on every request" do
    history = [ { role: "user", content: "Hi" }, { role: "assistant", content: "Hello!" } ]
    llm = ScriptedLlm.new([ function_call_response, text_response("Done") ], max_function_rounds: 4)

    respond_with(llm, history: history)

    assert llm.calls.all? { |call| call[:history] == history }
  end

  private
    def respond_with(llm, history: [])
      responder = Assistant::Responder.new(
        message: @message,
        instructions: "Be brief",
        function_tool_caller: @function_tool_caller,
        llm: llm,
        history: history
      )

      text = +""
      tool_call_rounds = 0
      responder.on(:output_text) { |chunk| text << chunk }
      responder.on(:response) { |data| tool_call_rounds += 1 if data[:function_tool_calls].present? }
      responder.respond

      [ text, tool_call_rounds ]
    end

    def function_call_response
      call_id = "call_#{SecureRandom.hex(4)}"

      Provider::LlmConcept::ChatResponse.new(
        id: SecureRandom.uuid,
        model: "local-model",
        messages: [],
        function_requests: [
          Provider::LlmConcept::ChatFunctionRequest.new(id: call_id, call_id: call_id, function_name: "get_accounts", function_args: "{}")
        ]
      )
    end

    def text_response(text)
      Provider::LlmConcept::ChatResponse.new(
        id: SecureRandom.uuid,
        model: "local-model",
        messages: [ Provider::LlmConcept::ChatMessage.new(id: SecureRandom.uuid, output_text: text) ],
        function_requests: []
      )
    end
end

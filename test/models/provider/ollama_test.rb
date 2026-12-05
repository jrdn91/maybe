require "test_helper"

class Provider::OllamaTest < ActiveSupport::TestCase
  include WebMock::API

  CHAT_URL = "http://ollama.test:11434/api/chat"

  setup do
    @subject = Provider::Ollama.new(url: "http://ollama.test:11434/v1/", model: "qwen3.5:4b")
  end

  teardown do
    WebMock.reset!
  end

  test "supports only its configured model" do
    assert_equal "qwen3.5:4b", @subject.default_model
    assert @subject.supports_model?("qwen3.5:4b")
    assert_not @subject.supports_model?("gpt-4.1")
  end

  test "auto-categorizes with a JSON schema and thinking off" do
    transactions = [
      { id: "1", name: "SQ *BLUE BOTTLE COFFEE", amount: 6, classification: "expense" },
      { id: "2", name: "PAYROLL ACME", amount: 2000, classification: "income" }
    ]
    categories = [ { id: "c1", name: "Restaurants", classification: "expense" } ]
    content = { categorizations: [
      { transaction_id: "1", category_name: "Restaurants" },
      { transaction_id: "2", category_name: "null" }
    ] }.to_json

    stub_request(:post, CHAT_URL)
      .with { |req|
        body = JSON.parse(req.body)
        body["model"] == "qwen3.5:4b" && body["stream"] == false && body["think"] == false &&
          body.dig("format", "properties", "categorizations").present?
      }
      .to_return(body: { message: { role: "assistant", content: content }, done: true }.to_json)

    response = @subject.auto_categorize(transactions: transactions, user_categories: categories)

    assert response.success?
    assert_equal [ [ "1", "Restaurants" ], [ "2", nil ] ], response.data.map { |c| [ c.transaction_id, c.category_name ] }
  end

  test "auto-detects merchants using a single-type schema" do
    content = { merchants: [ { transaction_id: "1", business_name: "McDonald's", business_url: "mcdonalds.com" } ] }.to_json

    stub_request(:post, CHAT_URL)
      .with { |req| JSON.parse(req.body).dig("format", "properties", "merchants", "items", "properties", "business_url", "type") == "string" }
      .to_return(body: { message: { content: content }, done: true }.to_json)

    response = @subject.auto_detect_merchants(transactions: [ { id: "1", name: "MCDONALDS #123" } ], user_merchants: [])

    assert response.success?
    assert_equal "mcdonalds.com", response.data.first.business_url
  end

  test "streams chat text and sends history" do
    lines = [
      { message: { role: "assistant", content: "Your net " }, done: false },
      { message: { role: "assistant", content: "worth is $1,000" }, done: false },
      { message: { role: "assistant", content: "" }, done: true }
    ]

    stub_request(:post, CHAT_URL)
      .with { |req|
        body = JSON.parse(req.body)
        body["stream"] == true &&
          body["messages"].map { |m| [ m["role"], m["content"] ] } == [
            [ "system", "Be brief" ],
            [ "user", "Hi" ],
            [ "assistant", "Hello!" ],
            [ "user", "What is my net worth?" ]
          ]
      }
      .to_return(body: lines.map(&:to_json).join("\n") + "\n")

    chunks = []
    response = @subject.chat_response(
      "What is my net worth?",
      model: "qwen3.5:4b",
      instructions: "Be brief",
      history: [ { role: "user", content: "Hi" }, { role: "assistant", content: "Hello!" } ],
      streamer: proc { |chunk| chunks << chunk }
    )

    assert response.success?
    assert_equal [ "Your net ", "worth is $1,000" ], chunks.select { |c| c.type == "output_text" }.map(&:data)
    assert_equal "Your net worth is $1,000", response.data.messages.first.output_text
    assert_equal response.data, chunks.last.data
  end

  test "returns tool calls as function requests" do
    tool_call = { function: { name: "get_accounts", arguments: { "page" => 1 } } }

    stub_request(:post, CHAT_URL)
      .with { |req| JSON.parse(req.body).dig("tools", 0, "function", "name") == "get_accounts" }
      .to_return(body: { message: { role: "assistant", content: "", tool_calls: [ tool_call ] }, done: true }.to_json + "\n")

    response = @subject.chat_response(
      "List my accounts",
      model: "qwen3.5:4b",
      functions: [ { name: "get_accounts", description: "Accounts", params_schema: { type: "object", properties: {} }, strict: true } ]
    )

    request = response.data.function_requests.first
    assert_equal "get_accounts", request.function_name
    assert_equal({ "page" => 1 }, JSON.parse(request.function_args))
    assert request.call_id.present?
  end

  test "replays tool calls and their results in the follow-up request" do
    stub_request(:post, CHAT_URL)
      .with { |req|
        messages = JSON.parse(req.body)["messages"]
        messages[-2]["role"] == "assistant" &&
          messages[-2].dig("tool_calls", 0, "function") == { "name" => "get_accounts", "arguments" => { "page" => 1 } } &&
          messages[-1] == { "role" => "tool", "tool_name" => "get_accounts", "tool_call_id" => "call_1", "content" => { "accounts" => [] }.to_json }
      }
      .to_return(body: { message: { content: "You have no accounts." }, done: true }.to_json + "\n")

    response = @subject.chat_response(
      "List my accounts",
      model: "qwen3.5:4b",
      function_results: [ { call_id: "call_1", name: "get_accounts", arguments: "{\"page\":1}", output: { "accounts" => [] } } ]
    )

    assert response.success?
    assert_equal "You have no accounts.", response.data.messages.first.output_text
  end

  test "retries without the think option for models that don't support it" do
    stub_request(:post, CHAT_URL)
      .with { |req| JSON.parse(req.body).key?("think") }
      .to_return(status: 400, body: { error: "\"qwen3.5:4b\" does not support thinking" }.to_json)
    stub_request(:post, CHAT_URL)
      .with { |req| !JSON.parse(req.body).key?("think") }
      .to_return(body: { message: { content: "Hi" }, done: true }.to_json + "\n")

    response = @subject.chat_response("Hello", model: "qwen3.5:4b")

    assert response.success?
    assert_equal "Hi", response.data.messages.first.output_text
  end

  test "reports Ollama errors" do
    stub_request(:post, CHAT_URL).to_return(status: 404, body: { error: "model \"qwen3.5:4b\" not found" }.to_json)

    response = @subject.chat_response("Hello", model: "qwen3.5:4b")

    assert_not response.success?
    assert_instance_of Provider::Ollama::Error, response.error
    assert_match(/not found/, response.error.message)
  end
end

# LLM provider for a self-hosted Ollama server (https://ollama.com).
#
# Talks to Ollama's native /api/chat endpoint, which (unlike its OpenAI-compatible
# endpoint) lets us turn a model's "thinking" off and constrain output to a JSON
# schema. Ollama keeps no conversation state between requests, so chat requests
# carry the earlier messages of the conversation themselves.
class Provider::Ollama < Provider
  include LlmConcept

  # Subclass so errors caught in this provider are raised as Provider::Ollama::Error
  Error = Class.new(Provider::Error)

  # Earlier conversation sent with each chat request, in characters (~4 per token).
  # Keeps room in a small context window (e.g. 8K tokens) for instructions, tool
  # definitions and tool results.
  HISTORY_CHAR_LIMIT = 12_000

  REQUEST_TIMEOUT = 300 # seconds; local models on modest hardware can be slow

  attr_reader :model

  def initialize(url:, model:, chat_thinking: false)
    @url = url.to_s.strip.delete_suffix("/").delete_suffix("/v1").delete_suffix("/api")
    @model = model
    @chat_thinking = chat_thinking
  end

  def default_model
    model
  end

  def supports_model?(model_name)
    model_name == model
  end

  # Requests cost nothing, and small models often need a second try at a query
  # (e.g. a search that found nothing) before they can answer
  def max_function_rounds
    4
  end

  def auto_categorize(transactions: [], user_categories: [])
    with_provider_response do
      raise Error, "Too many transactions to auto-categorize. Max is 25 per request." if transactions.size > 25

      AutoCategorizer.new(
        self,
        transactions: transactions,
        user_categories: user_categories
      ).auto_categorize
    end
  end

  def auto_detect_merchants(transactions: [], user_merchants: [])
    with_provider_response do
      raise Error, "Too many transactions to auto-detect merchants. Max is 25 per request." if transactions.size > 25

      AutoMerchantDetector.new(
        self,
        transactions: transactions,
        user_merchants: user_merchants
      ).auto_detect_merchants
    end
  end

  # previous_response_id is accepted for interface compatibility and ignored:
  # Ollama is stateless, so the conversation comes from `history` instead.
  def chat_response(prompt, model:, instructions: nil, functions: [], function_results: [], streamer: nil, previous_response_id: nil, history: [])
    with_provider_response do
      body = {
        model: model,
        messages: chat_messages(prompt, instructions:, history:, function_results:),
        stream: true,
        think: chat_thinking
      }
      body[:tools] = tools_for(functions) if functions.any?

      content = +""
      tool_calls = []

      post_chat(body) do |line|
        message = line["message"] || {}

        if message["content"].present?
          content << message["content"]
          streamer&.call(ChatStreamChunk.new(type: "output_text", data: message["content"]))
        end

        tool_calls.concat(Array(message["tool_calls"]))
      end

      response = ChatResponse.new(
        id: SecureRandom.uuid,
        model: model,
        messages: content.present? ? [ ChatMessage.new(id: SecureRandom.uuid, output_text: content) ] : [],
        function_requests: tool_calls.map { |tool_call| function_request_from(tool_call) }
      )

      streamer&.call(ChatStreamChunk.new(type: "response", data: response))

      response
    end
  end

  # Returns the parsed JSON object the model produced for `prompt`, constrained to
  # `schema`. Thinking is turned off so the answer is quick and contains only JSON.
  def structured_response(instructions:, prompt:, schema:)
    body = {
      model: model,
      messages: [
        { role: "system", content: instructions },
        { role: "user", content: prompt }
      ],
      format: schema,
      stream: false,
      think: false,
      options: { temperature: 0 }
    }

    response = nil
    post_chat(body) { |line| response = line }

    JSON.parse(response.to_h.dig("message", "content").to_s)
  rescue JSON::ParserError => e
    raise Error, "Ollama returned invalid JSON: #{e.message}"
  end

  private
    attr_reader :url, :chat_thinking

    ChatMessage = Provider::LlmConcept::ChatMessage
    ChatStreamChunk = Provider::LlmConcept::ChatStreamChunk
    ChatResponse = Provider::LlmConcept::ChatResponse
    ChatFunctionRequest = Provider::LlmConcept::ChatFunctionRequest

    def chat_messages(prompt, instructions:, history:, function_results:)
      messages = []
      messages << { role: "system", content: instructions } if instructions.present?
      messages.concat(trimmed_history(history))
      messages << { role: "user", content: prompt }

      if function_results.any?
        # Replay the tool calls the model asked for, followed by their results
        messages << {
          role: "assistant",
          content: "",
          tool_calls: function_results.map do |result|
            {
              id: result[:call_id],
              type: "function",
              function: { name: result[:name], arguments: parse_arguments(result[:arguments]) }
            }
          end
        }

        function_results.each do |result|
          messages << {
            role: "tool",
            tool_name: result[:name],
            tool_call_id: result[:call_id],
            content: result[:output].to_json
          }
        end
      end

      messages
    end

    # Keeps the most recent messages that fit within HISTORY_CHAR_LIMIT
    def trimmed_history(history)
      total = 0

      history.reverse.take_while do |message|
        total += message[:content].to_s.size
        total <= HISTORY_CHAR_LIMIT
      end.reverse.map { |message| message.slice(:role, :content) }
    end

    def tools_for(functions)
      functions.map do |fn|
        {
          type: "function",
          function: {
            name: fn[:name],
            description: fn[:description],
            parameters: fn[:params_schema]
          }
        }
      end
    end

    def function_request_from(tool_call)
      call_id = tool_call["id"].presence || "call_#{SecureRandom.hex(8)}"
      arguments = tool_call.dig("function", "arguments")

      ChatFunctionRequest.new(
        id: call_id,
        call_id: call_id,
        function_name: tool_call.dig("function", "name"),
        function_args: arguments.is_a?(String) ? arguments : (arguments || {}).to_json
      )
    end

    def parse_arguments(arguments)
      return arguments if arguments.is_a?(Hash)

      JSON.parse(arguments.presence || "{}")
    rescue JSON::ParserError
      {}
    end

    # Posts to /api/chat and yields each JSON object of the response (one when not
    # streaming, one per line when streaming). Models without a thinking mode
    # reject the `think` option, so the request is retried once without it.
    def post_chat(body, &block)
      request_chat(body, &block)
    rescue Error => e
      raise unless body.key?(:think) && e.message.match?(/does not support thinking/i)

      request_chat(body.except(:think), &block)
    end

    def request_chat(body, &block)
      buffer = +""
      error_body = +""

      response = connection.post("api/chat") do |req|
        req.body = body.to_json
        req.options.on_data = proc do |chunk, _received_bytes, env|
          if env && env.status.to_i >= 400
            error_body << chunk
          else
            buffer << chunk
            while (line = buffer.slice!(/\A[^\n]*\n/))
              handle_line(line, &block)
            end
          end
        end
      end

      raise Error, error_message(error_body, response.status) if response.status.to_i >= 400

      handle_line(buffer, &block)
    end

    def handle_line(line)
      return if line.blank?

      json = JSON.parse(line)
      raise Error, json["error"] if json["error"].present?

      yield json
    end

    def error_message(body, status)
      parsed = JSON.parse(body) rescue nil
      message = parsed.is_a?(Hash) ? parsed["error"] : body.presence
      "Ollama request failed (HTTP #{status}): #{message || 'no details'}"
    end

    def connection
      @connection ||= Faraday.new(url: url, headers: { "Content-Type" => "application/json" }) do |faraday|
        faraday.options.timeout = REQUEST_TIMEOUT
        faraday.options.open_timeout = 10
      end
    end
end

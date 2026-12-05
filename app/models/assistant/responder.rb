class Assistant::Responder
  def initialize(message:, instructions:, function_tool_caller:, llm:, history: [])
    @message = message
    @history = history
    @instructions = instructions
    @function_tool_caller = function_tool_caller
    @llm = llm
  end

  def on(event_name, &block)
    listeners[event_name.to_sym] << block
  end

  def respond(previous_response_id: nil)
    request_response(previous_response_id: previous_response_id)
  end

  private
    attr_reader :message, :instructions, :function_tool_caller, :llm, :history

    # Each round can ask to call functions, whose results go into the next round.
    # Requests to call functions after the last allowed round are ignored (avoids
    # runaway LLM calls that could lead to high spend).
    def request_response(previous_response_id: nil, function_results: [], round: 0)
      streamer = proc do |chunk|
        case chunk.type
        when "output_text"
          emit(:output_text, chunk.data)
        when "response"
          response = chunk.data

          if response.function_requests.any? && round < max_function_rounds
            handle_function_requests(response, function_results: function_results, round: round)
          else
            emit(:response, { id: response.id })
          end
        end
      end

      get_llm_response(
        streamer: streamer,
        functions: functions_for_round(round),
        function_results: function_results,
        previous_response_id: previous_response_id
      )
    end

    def handle_function_requests(response, function_results:, round:)
      function_tool_calls = function_tool_caller.fulfill_requests(response.function_requests)

      emit(:response, {
        id: response.id,
        function_tool_calls: function_tool_calls
      })

      # All results so far: stateless providers replay them to the model;
      # stateful ones (previous_response_id) only ever get one round here.
      request_response(
        previous_response_id: response.id,
        function_results: function_results + function_tool_calls.map(&:to_result),
        round: round + 1
      )
    end

    def max_function_rounds
      llm.respond_to?(:max_function_rounds) ? llm.max_function_rounds : 1
    end

    # Providers allowing several rounds get a final round without functions, so
    # the model has to answer. With a single round, the follow-up keeps the
    # function definitions, as it always has.
    def functions_for_round(round)
      if max_function_rounds > 1 && round >= max_function_rounds
        []
      else
        function_tool_caller.function_definitions
      end
    end

    def get_llm_response(streamer:, functions:, function_results: [], previous_response_id: nil)
      response = llm.chat_response(
        message.content,
        model: message.ai_model,
        instructions: instructions,
        functions: functions,
        function_results: function_results,
        streamer: streamer,
        previous_response_id: previous_response_id,
        history: history
      )

      unless response.success?
        raise response.error
      end

      response.data
    end

    def emit(event_name, payload = nil)
      listeners[event_name.to_sym].each { |block| block.call(payload) }
    end

    def listeners
      @listeners ||= Hash.new { |h, k| h[k] = [] }
    end
end

class Assistant
  include Provided, Configurable, Broadcastable

  # Earlier messages sent along for providers that don't keep conversation state
  HISTORY_MESSAGE_LIMIT = 10

  attr_reader :chat, :instructions

  class << self
    def for_chat(chat)
      config = config_for(chat)
      new(chat, instructions: config[:instructions], functions: config[:functions])
    end
  end

  def initialize(chat, instructions: nil, functions: [])
    @chat = chat
    @instructions = instructions
    @functions = functions
  end

  def respond_to(message)
    assistant_message = AssistantMessage.new(
      chat: chat,
      content: "",
      ai_model: message.ai_model
    )

    llm = get_model_provider(message.ai_model)
    raise "No AI provider is configured for the model \"#{message.ai_model}\"" unless llm

    responder = Assistant::Responder.new(
      message: message,
      instructions: instructions,
      function_tool_caller: function_tool_caller,
      llm: llm,
      history: conversation_history(message)
    )

    latest_response_id = chat.latest_assistant_response_id

    responder.on(:output_text) do |text|
      if assistant_message.content.blank?
        stop_thinking

        Chat.transaction do
          assistant_message.append_text!(text)
          chat.update_latest_response!(latest_response_id)
        end
      else
        assistant_message.append_text!(text)
      end
    end

    responder.on(:response) do |data|
      update_thinking("Analyzing your data...")

      if data[:function_tool_calls].present?
        assistant_message.tool_calls.concat(data[:function_tool_calls])
        latest_response_id = data[:id]
      else
        chat.update_latest_response!(data[:id])
      end
    end

    responder.respond(previous_response_id: latest_response_id)

    if assistant_message.content.blank?
      raise "The AI model didn't return an answer. Try asking again, or rephrasing the question."
    end
  rescue => e
    # The error is shown in the chat, so also log it to make it findable in the server logs
    Rails.logger.error("Assistant response failed for chat #{chat.id}: #{e.class}: #{e.message}")
    stop_thinking
    chat.add_error(e)
  end

  private
    attr_reader :functions

    def conversation_history(message)
      chat.messages
        .where(type: %w[UserMessage AssistantMessage])
        .where(created_at: ...message.created_at)
        .where.not(id: message.id)
        .ordered
        .last(HISTORY_MESSAGE_LIMIT)
        .filter_map { |m| { role: m.role, content: m.content } if m.content.present? }
    end

    def function_tool_caller
      function_instances = functions.map do |fn|
        fn.new(chat.user)
      end

      @function_tool_caller ||= FunctionToolCaller.new(function_instances)
    end
end

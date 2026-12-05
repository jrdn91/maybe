module Provider::LlmConcept
  extend ActiveSupport::Concern

  AutoCategorization = Data.define(:transaction_id, :category_name)

  def auto_categorize(transactions)
    raise NotImplementedError, "Subclasses must implement #auto_categorize"
  end

  AutoDetectedMerchant = Data.define(:transaction_id, :business_name, :business_url)

  def auto_detect_merchants(transactions)
    raise NotImplementedError, "Subclasses must implement #auto_detect_merchants"
  end

  ChatMessage = Data.define(:id, :output_text)
  ChatStreamChunk = Data.define(:type, :data)
  ChatResponse = Data.define(:id, :model, :messages, :function_requests)
  ChatFunctionRequest = Data.define(:id, :call_id, :function_name, :function_args)

  # `history` is the earlier conversation as [{ role:, content: }, ...], for
  # providers that don't keep conversation state themselves (see previous_response_id).
  def chat_response(prompt, model:, instructions: nil, functions: [], function_results: [], streamer: nil, previous_response_id: nil, history: [])
    raise NotImplementedError, "Subclasses must implement #chat_response"
  end

  # How many rounds of function calls a chat answer may use. Each round is
  # another LLM request, so paid providers keep this at 1.
  def max_function_rounds
    1
  end

  # The model chats use when the user hasn't picked one
  def default_model
    raise NotImplementedError, "Subclasses must implement #default_model"
  end
end

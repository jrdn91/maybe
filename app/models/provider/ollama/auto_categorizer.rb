# Reuses the OpenAI auto-categorizer's prompt, schema and parsing; only the
# request goes to Ollama instead.
class Provider::Ollama::AutoCategorizer < Provider::Openai::AutoCategorizer
  def auto_categorize
    response = client.structured_response(
      instructions: instructions,
      prompt: developer_message,
      schema: json_schema
    )

    build_response(Array(response["categorizations"]))
  end
end

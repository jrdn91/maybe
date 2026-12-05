# Reuses the OpenAI merchant detector's prompt, schema and parsing; only the
# request goes to Ollama instead.
class Provider::Ollama::AutoMerchantDetector < Provider::Openai::AutoMerchantDetector
  def auto_detect_merchants
    response = client.structured_response(
      instructions: instructions,
      prompt: developer_message,
      schema: json_schema
    )

    build_response(Array(response["merchants"]))
  end

  private
    # Ollama's schema-constrained output is most reliable with single types, so
    # "unknown" is the string "null" here (which build_response already maps to nil).
    def json_schema
      schema = super.deep_dup
      item_properties = schema.dig(:properties, :merchants, :items, :properties)

      %i[business_name business_url].each do |key|
        item_properties[key][:type] = "string"
        item_properties[key][:description] = item_properties[key][:description].sub("`null`", '"null"')
      end

      schema
    end
end

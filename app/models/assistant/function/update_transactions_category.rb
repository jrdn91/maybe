class Assistant::Function::UpdateTransactionsCategory < Assistant::Function
  MAX_TRANSACTIONS = 100

  class << self
    def name
      "update_transactions_category"
    end

    def description
      <<~INSTRUCTIONS
        Use this to change the category of one or more of the user's transactions.

        This function CHANGES the user's data. Before calling it you MUST:
        1. Show the user the transactions you plan to change (date, name, amount, current category)
           and the category you plan to set
        2. Ask the user to confirm, and wait for them to say yes in a later message

        Never call this function in the same response where you found the transactions.

        - Get transaction IDs from the `id` field returned by get_transactions. Earlier function
          results are not kept between messages, so after the user confirms, call get_transactions
          again with the same filters to get the IDs
        - Get the category ID from get_categories
        - At most #{MAX_TRANSACTIONS} transaction IDs per call. For more, call it again with the next batch.

        The new category is locked, so rules and auto-categorization will not change it later.
      INSTRUCTIONS
    end
  end

  def params_schema
    build_schema(
      required: [ "transaction_ids", "category_id" ],
      properties: {
        transaction_ids: {
          type: "array",
          description: "IDs of the transactions to update (the `id` field from get_transactions)",
          items: { type: "string" },
          minItems: 1,
          maxItems: MAX_TRANSACTIONS,
          uniqueItems: true
        },
        category_id: {
          type: "string",
          description: "ID of the category to set (from get_categories)"
        }
      }
    )
  end

  def call(params = {})
    transaction_ids = Array(params["transaction_ids"]).map(&:to_s).uniq

    raise ArgumentError, "transaction_ids must include at least one ID" if transaction_ids.empty?
    raise ArgumentError, "transaction_ids can include at most #{MAX_TRANSACTIONS} IDs per call" if transaction_ids.size > MAX_TRANSACTIONS

    category = family.categories.find_by(id: params["category_id"])
    raise ArgumentError, "No category found with ID #{params["category_id"]}. Use get_categories to find valid IDs." unless category

    # Scoped to the user's family, so IDs from another family are never touched
    entries = family.entries
      .where(entryable_type: "Transaction", entryable_id: transaction_ids)
      .includes(:account, entryable: :category)

    found_ids = entries.map(&:entryable_id)
    not_found_ids = transaction_ids - found_ids

    changes = entries.map do |entry|
      {
        id: entry.entryable_id,
        date: entry.date,
        name: entry.name,
        formatted_amount: entry.amount_money.abs.format,
        account: entry.account.name,
        previous_category: entry.transaction.category&.name
      }
    end

    # Same path as a bulk edit in the UI, which locks the category so rules and
    # auto-categorization won't overwrite it later
    updated_count = entries.any? ? family.entries.where(id: entries.map(&:id)).bulk_update!(category_id: category.id) : 0

    {
      category: category.name,
      updated_count: updated_count,
      updated_transactions: changes,
      not_found_transaction_ids: not_found_ids
    }
  end
end

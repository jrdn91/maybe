class Assistant::Function::GetCategories < Assistant::Function
  class << self
    def name
      "get_categories"
    end

    def description
      <<~INSTRUCTIONS
        Use this to list the user's transaction categories along with their IDs.

        Use the `id` of a category when calling functions that take a category ID,
        such as update_transactions_category. If the category the user asks for does
        not exist, tell the user instead of picking a different one.
      INSTRUCTIONS
    end
  end

  def call(params = {})
    {
      categories: family.categories.includes(:parent).alphabetically.map do |category|
        {
          id: category.id,
          name: category.name,
          classification: category.classification,
          parent: category.parent&.name
        }
      end
    }
  end
end

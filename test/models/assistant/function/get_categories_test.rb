require "test_helper"

class Assistant::Function::GetCategoriesTest < ActiveSupport::TestCase
  test "lists only the family's categories with IDs" do
    user = users(:family_admin)
    result = Assistant::Function::GetCategories.new(user).call

    assert_equal user.family.categories.pluck(:id).sort, result[:categories].map { |c| c[:id] }.sort
    restaurants = result[:categories].find { |c| c[:name] == "Restaurants" }
    assert_equal "Food & Drink", restaurants[:parent]
  end
end

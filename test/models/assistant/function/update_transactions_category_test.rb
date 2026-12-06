require "test_helper"

class Assistant::Function::UpdateTransactionsCategoryTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @function = Assistant::Function::UpdateTransactionsCategory.new(@user)
    @category = categories(:subcategory)
    @transaction = transactions(:one)
  end

  test "updates the category and locks it so rules won't overwrite it" do
    result = @function.call("transaction_ids" => [ @transaction.id ], "category_id" => @category.id)

    @transaction.reload
    assert_equal @category, @transaction.category
    assert @transaction.locked?(:category_id)
    assert_equal 1, result[:updated_count]
    assert_empty result[:not_found_transaction_ids]
  end

  test "does not touch transactions from another family" do
    other_family_txn = create_transaction(account: accounts(:depository), category: nil).transaction
    other_family_txn.entry.account.update_columns(family_id: families(:empty).id)

    result = @function.call("transaction_ids" => [ other_family_txn.id ], "category_id" => @category.id)

    assert_nil other_family_txn.reload.category
    assert_equal 0, result[:updated_count]
    assert_equal [ other_family_txn.id ], result[:not_found_transaction_ids]
  end

  test "rejects a category from another family" do
    assert_raises(ArgumentError) do
      @function.call("transaction_ids" => [ @transaction.id ], "category_id" => categories(:one).id)
    end
  end
end

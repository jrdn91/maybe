require "test_helper"

class Loans::MonthlyPaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)
    @account = accounts(:loan)
  end

  test "renders edit dialog" do
    get edit_loan_monthly_payment_path(@account)
    assert_response :success
  end

  test "updates only the monthly payment" do
    original_rate = @account.loan.interest_rate

    patch loan_monthly_payment_path(@account), params: { loan: { monthly_payment_amount: 750 } }

    assert_redirected_to account_path(@account)
    assert_equal 750, @account.loan.reload.monthly_payment_amount
    assert_equal original_rate, @account.loan.interest_rate
  end

  test "clears the monthly payment when blank" do
    @account.loan.update!(monthly_payment_amount: 500)

    patch loan_monthly_payment_path(@account), params: { loan: { monthly_payment_amount: "" } }

    assert_nil @account.loan.reload.monthly_payment_amount
  end

  test "reloads the account page after saving from the dialog" do
    patch loan_monthly_payment_path(@account),
      params: { loan: { monthly_payment_amount: 750 } },
      headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }

    assert_response :success
    assert_match %(action="redirect"), response.body
    assert_match account_path(@account), response.body
  end
end

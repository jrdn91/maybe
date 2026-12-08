require "test_helper"

class LoanTest < ActiveSupport::TestCase
  test "calculates correct monthly payment for fixed rate loan" do
    loan_account = Account.create! \
      family: families(:dylan_family),
      name: "Mortgage Loan",
      balance: 500000,
      currency: "USD",
      accountable: Loan.create!(
        interest_rate: 3.5,
        term_months: 360,
        rate_type: "fixed"
      )

    assert_equal 2245, loan_account.loan.monthly_payment.amount
  end

  test "estimates payoff from entered monthly payment" do
    loan_account = Account.create! \
      family: families(:dylan_family),
      name: "Car Loan",
      balance: 10000,
      currency: "USD",
      accountable: Loan.create!(interest_rate: 6, monthly_payment_amount: 500)

    travel_to Date.new(2026, 1, 15) do
      assert_equal 22, loan_account.loan.months_to_payoff
      assert_equal Date.new(2027, 11, 15), loan_account.loan.estimated_payoff_date
      assert_equal "1 year, 10 months", loan_account.loan.payoff_duration_in_words
    end
  end

  test "payoff without interest divides balance by payment" do
    loan_account = Account.create! \
      family: families(:dylan_family),
      name: "Family Loan",
      balance: 1000,
      currency: "USD",
      accountable: Loan.create!(monthly_payment_amount: 300)

    assert_equal 4, loan_account.loan.months_to_payoff
  end

  test "no payoff date when payment does not cover interest" do
    loan_account = Account.create! \
      family: families(:dylan_family),
      name: "Underwater Loan",
      balance: 100000,
      currency: "USD",
      accountable: Loan.create!(interest_rate: 12, monthly_payment_amount: 1000)

    assert_nil loan_account.loan.months_to_payoff
    assert_nil loan_account.loan.estimated_payoff_date
  end

  test "no payoff estimate without a monthly payment" do
    assert_nil loans(:one).months_to_payoff
  end
end

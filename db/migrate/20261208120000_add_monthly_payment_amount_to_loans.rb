class AddMonthlyPaymentAmountToLoans < ActiveRecord::Migration[7.2]
  def change
    add_column :loans, :monthly_payment_amount, :decimal, precision: 19, scale: 4
  end
end

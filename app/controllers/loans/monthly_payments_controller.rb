class Loans::MonthlyPaymentsController < ApplicationController
  before_action :set_account

  def edit
  end

  def update
    if @account.loan.update(monthly_payment_params)
      redirect_back_or_to account_path(@account), notice: "Monthly payment updated"
    else
      @error_message = @account.loan.errors.full_messages.join(", ")
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def set_account
      @account = Current.family.accounts.where(accountable_type: "Loan").find(params[:loan_id])
    end

    def monthly_payment_params
      params.require(:loan).permit(:monthly_payment_amount)
    end
end

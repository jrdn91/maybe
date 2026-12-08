class Loan < ApplicationRecord
  include Accountable

  SUBTYPES = {
    "mortgage" => { short: "Mortgage", long: "Mortgage" },
    "student" => { short: "Student", long: "Student Loan" },
    "auto" => { short: "Auto", long: "Auto Loan" },
    "other" => { short: "Other", long: "Other Loan" }
  }.freeze

  def monthly_payment
    return nil if term_months.nil? || interest_rate.nil? || rate_type.nil? || rate_type != "fixed"
    return Money.new(0, account.currency) if account.loan.original_balance.amount.zero? || term_months.zero?

    annual_rate = interest_rate / 100.0
    monthly_rate = annual_rate / 12.0

    if monthly_rate.zero?
      payment = account.loan.original_balance.amount / term_months
    else
      payment = (account.loan.original_balance.amount * monthly_rate * (1 + monthly_rate)**term_months) / ((1 + monthly_rate)**term_months - 1)
    end

    Money.new(payment.round, account.currency)
  end

  def monthly_payment_amount_money
    return nil if monthly_payment_amount.blank?

    Money.new(monthly_payment_amount, account.currency)
  end

  # Number of monthly payments left to pay off the current balance using the
  # user-entered monthly payment. Returns nil when no payment is entered or the
  # payment never pays the loan off (it doesn't cover the monthly interest).
  def months_to_payoff
    return nil if monthly_payment_amount.blank? || monthly_payment_amount <= 0

    balance = account.balance.to_d.abs
    return 0 if balance.zero?

    monthly_rate = interest_rate.to_d / 100 / 12

    if monthly_rate.zero?
      (balance / monthly_payment_amount).ceil
    else
      return nil if monthly_payment_amount <= balance * monthly_rate

      ratio = (monthly_rate * balance / monthly_payment_amount).to_f
      (-Math.log(1 - ratio) / Math.log(1 + monthly_rate.to_f)).ceil
    end
  end

  def estimated_payoff_date
    months = months_to_payoff
    return nil if months.nil?

    Date.current.next_month(months)
  end

  # e.g. "3 years, 2 months"
  def payoff_duration_in_words
    months = months_to_payoff
    return nil if months.nil?

    years, remaining_months = months.divmod(12)
    parts = []
    parts << "#{years} #{"year".pluralize(years)}" if years.positive?
    parts << "#{remaining_months} #{"month".pluralize(remaining_months)}" if remaining_months.positive?
    parts.join(", ")
  end

  def payment_covers_interest?
    months_to_payoff.present?
  end

  def original_balance
    Money.new(account.first_valuation_amount, account.currency)
  end

  class << self
    def color
      "#D444F1"
    end

    def icon
      "hand-coins"
    end

    def classification
      "liability"
    end
  end
end

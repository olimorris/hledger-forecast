module HledgerForecast
  # Builds the month-by-month repayment schedule for a `loan` row, splitting
  # each payment into interest (an expense) and capital (reduces the liability)
  module Loan
    DEFAULT_INTEREST_ACCOUNT = "Expenses:Interest"
    MAX_MONTHS = 1200

    Payment = Struct.new(:date, :interest, :capital, keyword_init: true)

    # Fills in the loan fields of a transaction. `balances` maps each liability
    # account to the closing balance of the last loan row seen for it, so a row
    # without a balance continues where the previous one finished
    def self.apply(transaction, row, balances)
      balance = opening_balance(row, transaction.category, balances)
      rate = decimal(Calculator.evaluate(row[:rate]))
      payment = transaction.amount && decimal(transaction.amount).round(2, :half_up)

      if payment.nil? && transaction.to.nil?
        raise ArgumentError, "loan rows need an 'amount' or a 'to' date to calculate one from"
      end

      payments, closing = schedule(transaction.from, transaction.to, balance, rate, payment)
      balances[transaction.category] = closing

      transaction.balance = balance.to_f
      transaction.rate = rate.to_f
      transaction.interest_account = blank?(row[:interest_account]) ? DEFAULT_INTEREST_ACCOUNT : row[:interest_account]
      transaction.payments = payments
      transaction.amount = (payment || payments.first&.then { |p| p.interest + p.capital } || 0).to_f
      transaction
    end

    # Returns the payments and the balance left after the last one. With no
    # payment given, it is the annuity payment that repays the loan by `to`
    def self.schedule(from, to, balance, rate, payment)
      monthly_rate = rate / 1200
      dates = payment_dates(from, to)
      raise ArgumentError, "the loan has no payment dates between 'from' and 'to'" if dates.empty?

      repay_by_end = payment.nil?
      payment ||= annuity(balance, monthly_rate, dates.length)

      payments = []
      dates.each_with_index do |date, i|
        break if balance <= 0

        interest = (balance * monthly_rate).round(2, :half_up)
        if payment < interest || (to.nil? && payment == interest)
          raise ArgumentError, "the payment of #{payment.to_f} does not cover the monthly interest of #{interest.to_f}"
        end

        final = balance + interest <= payment || (repay_by_end && i == dates.length - 1)
        capital = final ? balance : payment - interest
        balance -= capital
        payments << Payment.new(date: date, interest: interest, capital: capital)
      end

      raise ArgumentError, "the loan is not repaid within #{MAX_MONTHS} months" if to.nil? && balance > 0

      [payments, balance]
    end

    # Monthly payment dates from `from`, stopping before `to` (exclusive, as
    # hledger treats the end of a periodic rule)
    def self.payment_dates(from, to)
      dates = (0...MAX_MONTHS).map { |i| from >> i }
      to ? dates.take_while { |d| d < to } : dates
    end

    def self.annuity(balance, monthly_rate, months)
      return (balance / months).round(2, :half_up) if monthly_rate.zero?

      (balance * monthly_rate / (1 - ((1 + monthly_rate) ** -months))).round(2, :half_up)
    end

    private_class_method def self.opening_balance(row, category, balances)
      unless blank?(row[:balance])
        balance = decimal(Calculator.evaluate(row[:balance]))
        raise ArgumentError, "the loan 'balance' must be a positive number" unless balance > 0
        return balance
      end

      previous = balances[category]
      if previous.nil?
        raise ArgumentError, "missing 'balance' and no earlier loan row for '#{category}' to continue from"
      end

      raise ArgumentError, "the earlier loan row for '#{category}' is already repaid" unless previous > 0

      previous
    end

    private_class_method def self.decimal(value) = BigDecimal(value.to_s)

    private_class_method def self.blank?(value) = value.nil? || value.to_s.strip.empty?
  end
end

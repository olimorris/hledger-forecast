module HledgerForecast
  ANNUAL_MULTIPLIERS = {
    "monthly" => 12,
    "quarterly" => 4,
    "half-yearly" => 2,
    "yearly" => 1,
    "once" => 1,
    "loan" => 12,
    "daily" => 352,
    "weekly" => 52
  }.freeze

  Transaction = Struct.new(
    :type,
    :frequency,
    :account,
    :from,
    :to,
    :description,
    :category,
    :amount,
    :roll_up,
    :summary_exclude,
    :tags,
    :balance,
    :rate,
    :interest_account,
    :payments,
    keyword_init: true
  ) do
    def self.from_row(row, loan_balances = {})
      validate_required_fields!(row)

      from = Calculator.evaluate_from_date(row[:from])
      transaction = new(
        type: row[:type],
        frequency: row[:frequency],
        account: row[:account],
        from: from,
        to: row[:to] ? Calculator.evaluate_date(from, row[:to]) : nil,
        description: row[:description],
        category: row[:category],
        amount: blank?(row[:amount]) ? nil : Calculator.evaluate(row[:amount]),
        roll_up: row[:roll_up],
        summary_exclude: row[:summary_exclude],
        tags: row[:tag].to_s.split("|").map(&:strip).reject(&:empty?)
      )

      transaction.loan? ? Loan.apply(transaction, row, loan_balances) : transaction
    end

    def matches_tags?(filter_tags)
      return true if filter_tags.nil? || filter_tags.empty?

      exclude_tags = filter_tags.select { |t| t.start_with?("-") }.map { |t| t[1..] }
      include_tags = filter_tags.reject { |t| t.start_with?("-") }

      return false if exclude_tags.any? && (tags & exclude_tags).any?
      return (tags & include_tags).any? if include_tags.any?

      true
    end

    def annualised_amount
      if roll_up
        amount * roll_up
      else
        amount *
          ANNUAL_MULTIPLIERS.fetch(type) {
            raise(KeyError, "Unknown type '#{type}'. Set a roll-up for custom transactions.")
          }
      end
    end

    def summary_exclude? = !!summary_exclude

    def once? = type == "once"

    def loan? = type == "loan"

    # A `once` transaction has no TO date but only ever occurs on its FROM date,
    # and a loan runs until the month covered by its last payment is over, which
    # may be before its TO date if it is repaid early
    def ends_on
      return payments.last&.then { |p| (p.date >> 1) - 1 } if loan?

      to || (once? ? from : nil)
    end

    def active_on_or_after?(date)
      ends_on.nil? || ends_on >= date
    end

    def active_on?(date)
      from <= date && active_on_or_after?(date)
    end

    def self.validate_required_fields!(row)
      required = row[:type] == "loan" ? %i[type account from category rate] : %i[type account from category amount]
      required.each do |field|
        next unless row[field].nil? || row[field].to_s.strip.empty?

        hint = row[:description] ? " (description: '#{row[:description]}')" : ""
        raise ArgumentError, "missing required field '#{field}'#{hint}"
      end
    end

    def self.blank?(value) = value.nil? || value.to_s.strip.empty?
  end

  TransactionGroup = Struct.new(
    :type,
    :frequency,
    :account,
    :from,
    :to,
    :transactions,
    :description,
    keyword_init: true
  )
end

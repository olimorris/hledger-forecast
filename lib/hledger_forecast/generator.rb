module HledgerForecast
  class Generator
    def self.generate(csv_string, cli_options = nil)
      forecast = Forecast.parse(csv_string, cli_options)
      transactions = forecast.transactions

      if cli_options&.dig(:tags)
        raise "The --tags option requires a 'tag' column in the forecast CSV" unless forecast.has_tags_column?
        transactions = transactions.select { |t| t.matches_tags?(cli_options[:tags]) }
      end

      Transactions::Default.render(build_groups(transactions, forecast.settings), forecast.settings)
    end

    # Loans are never grouped: each one becomes a run of single-month rules
    private_class_method def self.build_groups(transactions, settings)
      transactions
        .group_by { |t|
          (settings.verbose? || t.loan?) ? t.object_id : [t.type, t.frequency, t.from, t.to, t.account, t.category]
        }
        .values
        .flat_map do |txns|
          first = txns.first
          next loan_groups(first) if first.loan?

          TransactionGroup.new(
            type: first.type,
            frequency: first.frequency,
            account: first.account,
            from: first.from,
            to: first.to,
            transactions: txns
          )
        end
    end

    # hledger periodic rules can't vary month to month, so each loan payment is
    # its own rule running for a single month
    private_class_method def self.loan_groups(loan)
      loan.payments.map do |payment|
        postings = [[loan.interest_account, payment.interest], [loan.category, payment.capital]]
          .reject { |_, amount| amount.zero? }
          .map do |category, amount|
            Transaction.new(category: category, amount: amount.to_f, tags: loan.tags, description: loan.description)
          end

        TransactionGroup.new(
          type: "loan",
          account: loan.account,
          from: payment.date,
          to: payment.date >> 1,
          description: loan.description,
          transactions: postings
        )
      end
    end
  end
end

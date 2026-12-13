module HledgerForecast
  class Summarizer
    def self.summarize(csv_string, cli_options = nil)
      new.summarize(csv_string, cli_options)
    end

    def summarize(csv_string, cli_options = nil)
      forecast = Forecast.parse(csv_string, cli_options)
      transactions = forecast.transactions.reject(&:summary_exclude?)

      transactions = transactions.reject(&:once?) if forecast.settings.exclude_once

      transactions = filter_by_date(transactions, forecast.settings)

      if cli_options&.dig(:tags)
        raise "The --tags option requires a 'tag' column in the forecast CSV" unless forecast.has_tags_column?
        transactions = transactions.select { |t| t.matches_tags?(cli_options[:tags]) }
      end

      output = transactions.map { |t| build_summary_row(t) }
      output = apply_roll_up(output, forecast.settings.roll_up) if forecast.settings.roll_up

      {output: output, settings: forecast.settings}
    end

    private

    # Keeps the rows that make up the forecast as at a date: recurring rows
    # running on that date and one-offs within the same roll-up period. With
    # `all`, every row counts, bar those that finished before `from`
    def filter_by_date(transactions, settings)
      if settings.all
        return transactions unless settings.from

        return transactions.select { |t| t.active_on_or_after?(settings.from) }
      end

      as_at = settings.as_at
      period = period_key(as_at, settings.roll_up)

      transactions.select do |t|
        t.once? ? period_key(t.from, settings.roll_up) == period : t.active_on?(as_at)
      end
    end

    # Identifies the roll-up period a date falls in. Without a roll-up, the
    # period is the calendar month
    def period_key(date, roll_up)
      case roll_up
      when "yearly"
        [date.year]
      when "half-yearly"
        [date.year, (date.month - 1) / 6]
      when "quarterly"
        [date.year, (date.month - 1) / 3]
      when "weekly"
        [date.cwyear, date.cweek]
      when "daily"
        [date]
      else
        [date.year, date.month]
      end
    end

    def build_summary_row(transaction)
      annualised = begin
        transaction.annualised_amount
      rescue KeyError => e
        puts("\nError: ".bold.red + e.message)
        exit
      end

      {
        account: transaction.account,
        from: transaction.from,
        to: transaction.to,
        type: transaction.type,
        frequency: transaction.frequency,
        category: transaction.category,
        description: transaction.description,
        amount: transaction.amount,
        annualised_amount: annualised.to_f,
        exclude: transaction.summary_exclude
      }
    end

    def apply_roll_up(output, roll_up_period)
      divisor = ANNUAL_MULTIPLIERS.fetch(roll_up_period)
      output.each { |row| row[:rolled_up_amount] = row[:annualised_amount] / divisor }
    end
  end
end

require_relative "../lib/hledger_forecast"

LOAN_HEADER = "type,frequency,account,from,to,description,category,amount,roll-up,summary_exclude,tag,comments,balance,rate,interest_account\n"

RSpec.describe "loan" do
  it "splits the first payment into interest and capital" do
    config = LOAN_HEADER + <<~CSV
        loan,,Assets:Monzo,01/01/2027,=8,Mortgage,Liabilities:Mortgage:Nationwide,2135,,true,,,549741,2.49,Expenses:House:Mortgage:Interest
        settings,currency,GBP,,,,,,,,
      CSV

    output = HledgerForecast::Generator.generate(config)

    expect(output).to(
      start_with(
        <<~JOURNAL
          ~ monthly from 2027-01-01 to 2027-02-01  * Mortgage
              Expenses:House:Mortgage:Interest    £1,140.71
              Liabilities:Mortgage:Nationwide     £994.29
              Assets:Monzo

        JOURNAL
      )
    )
    expect(output.scan("~ monthly").length).to(eq(8))
    expect(output).to(include("~ monthly from 2027-08-01 to 2027-09-01  * Mortgage"))
  end

  it "carries the closing balance over to the next loan row with the same category" do
    config = LOAN_HEADER + <<~CSV
        loan,,Assets:Bank,01/01/2027,+1,Loan,Liabilities:Loan,400,,,,,1000,12,
        loan,,Assets:Bank,01/02/2027,,Loan,Liabilities:Loan,400,,,,,,6,
        settings,currency,GBP,,,,,,,,
      CSV

    expected = <<~JOURNAL
      ~ monthly from 2027-01-01 to 2027-02-01  * Loan
          Expenses:Interest    £10.00
          Liabilities:Loan     £390.00
          Assets:Bank

      ~ monthly from 2027-02-01 to 2027-03-01  * Loan
          Expenses:Interest    £3.05
          Liabilities:Loan     £396.95
          Assets:Bank

      ~ monthly from 2027-03-01 to 2027-04-01  * Loan
          Expenses:Interest    £1.07
          Liabilities:Loan     £213.05
          Assets:Bank

    JOURNAL

    expect(HledgerForecast::Generator.generate(config)).to(eq(expected))
  end

  it "raises an error when there is no balance to continue from" do
    config = LOAN_HEADER + <<~CSV
        loan,,Assets:Bank,01/01/2027,,Loan,Liabilities:Loan,400,,,,,,6,
      CSV

    expect { HledgerForecast::Generator.generate(config) }
      .to(raise_error(RuntimeError, /CSV row 2: missing 'balance'.*Liabilities:Loan/))
  end

  it "calculates the payment that repays the loan by the TO date when the amount is blank" do
    config = LOAN_HEADER + <<~CSV
        loan,,Assets:Bank,01/01/2027,+12,Car,Liabilities:Car,,,,,,10000,6,
        settings,currency,GBP,,,,,,,,
      CSV

    forecast = HledgerForecast::Forecast.parse(config)
    loan = forecast.transactions.first

    expect(loan.amount).to(eq(860.66))
    expect(loan.payments.length).to(eq(12))
    expect(loan.payments.first.interest).to(eq(BigDecimal("50.00")))
    expect(loan.payments.first.capital).to(eq(BigDecimal("810.66")))
    expect(loan.payments.sum(&:capital)).to(eq(BigDecimal("10000")))
  end

  it "requires a TO date when the amount is blank" do
    config = LOAN_HEADER + <<~CSV
        loan,,Assets:Bank,01/01/2027,,Car,Liabilities:Car,,,,,,10000,6,
      CSV

    expect { HledgerForecast::Generator.generate(config) }.to(raise_error(RuntimeError, /'amount' or a 'to' date/))
  end

  it "stops early once the loan is repaid" do
    config = LOAN_HEADER + <<~CSV
        loan,,Assets:Bank,01/01/2027,,Loan,Liabilities:Loan,400,,,,,1000,12,
        settings,currency,GBP,,,,,,,,
      CSV

    expected = <<~JOURNAL
      ~ monthly from 2027-01-01 to 2027-02-01  * Loan
          Expenses:Interest    £10.00
          Liabilities:Loan     £390.00
          Assets:Bank

      ~ monthly from 2027-02-01 to 2027-03-01  * Loan
          Expenses:Interest    £6.10
          Liabilities:Loan     £393.90
          Assets:Bank

      ~ monthly from 2027-03-01 to 2027-04-01  * Loan
          Expenses:Interest    £2.16
          Liabilities:Loan     £216.10
          Assets:Bank

    JOURNAL

    expect(HledgerForecast::Generator.generate(config)).to(eq(expected))
  end

  it "raises an error when the payment never repays the loan" do
    config = LOAN_HEADER + <<~CSV
        loan,,Assets:Bank,01/01/2027,,Loan,Liabilities:Loan,5,,,,,1000,12,
      CSV

    expect { HledgerForecast::Generator.generate(config) }.to(raise_error(RuntimeError, /does not cover/))
  end

  it "respects tag filtering" do
    config = LOAN_HEADER + <<~CSV
        monthly,,Assets:Bank,01/01/2027,,Food,Expenses:Food,500,,,living,,,,
        loan,,Assets:Bank,01/01/2027,,Loan,Liabilities:Loan,400,,,fixed,,1000,12,
        settings,currency,GBP,,,,,,,,
      CSV

    expect(HledgerForecast::Generator.generate(config, {tags: ["living"]})).not_to(include("Loan"))
    expect(HledgerForecast::Generator.generate(config, {tags: ["fixed"]})).to(
      include("Liabilities:Loan     £390.00;  fixed:")
    )
  end

  it "summarizes a loan as a monthly payment" do
    config = LOAN_HEADER + <<~CSV
        loan,,Assets:Bank,01/01/2027,,Loan,Liabilities:Loan,400,,,,,1000,12,
      CSV

    row = HledgerForecast::Summarizer.summarize(config, {roll_up: "monthly", from: Date.new(2027, 1, 1)})[:output].first

    expect(row[:amount]).to(eq(400.0))
    expect(row[:annualised_amount]).to(eq(4800.0))
    expect(row[:rolled_up_amount]).to(eq(400.0))
  end

  it "still parses CSVs without the loan columns" do
    config = <<~CSV
      type,frequency,account,from,to,description,category,amount,roll-up,summary_exclude,tag
      monthly,,Assets:Bank,01/03/2023,,Food,Expenses:Food,500,,,living
      settings,currency,GBP,,,,,,,,
    CSV

    expected = <<~JOURNAL
      ~ monthly from 2023-03-01  * Food
          Expenses:Food    £500.00;  living:
          Assets:Bank

    JOURNAL

    expect(HledgerForecast::Generator.generate(config)).to(eq(expected))
    expect(HledgerForecast::Summarizer.summarize(config)[:output].first[:amount]).to(eq(500))
  end

  describe "in a summary" do
    def summarized(config, date)
      HledgerForecast::Summarizer.summarize(config, {roll_up: "monthly", from: date})[:output].map { |r|
        [r[:description], r[:rolled_up_amount]]
      }
    end

    let(:remortgage) do
      LOAN_HEADER + <<~CSV
          loan,,Assets:Bank,01/12/2026,=9,Fixed,Liabilities:Mortgage,2135,,,,,550000,2.49,
          loan,,Assets:Bank,01/09/2027,=60,Remortgage,Liabilities:Mortgage,2811,,,,,,5.22,
        CSV
    end

    it "counts only the loan running on the date" do
      expect(summarized(remortgage, Date.new(2026, 12, 13))).to(eq([["Fixed", 2135.0]]))
      expect(summarized(remortgage, Date.new(2027, 9, 1))).to(eq([["Remortgage", 2811.0]]))
    end

    it "counts a loan until the month of its last payment is over" do
      expect(summarized(remortgage, Date.new(2027, 8, 31))).to(eq([["Fixed", 2135.0]]))
    end

    it "leaves out a loan that has not started" do
      expect(summarized(remortgage, Date.new(2026, 11, 30))).to(be_empty)
    end

    it "leaves out a loan once it is repaid early" do
      config = LOAN_HEADER + <<~CSV
          loan,,Assets:Bank,01/01/2027,,Loan,Liabilities:Loan,400,,,,,1000,12,
        CSV

      expect(summarized(config, Date.new(2027, 3, 31))).to(eq([["Loan", 400.0]]))
      expect(summarized(config, Date.new(2027, 4, 1))).to(be_empty)
    end

    it "uses today by default" do
      allow(Date).to(receive(:today).and_return(Date.new(2027, 2, 15)))

      expect(HledgerForecast::Summarizer.summarize(remortgage)[:output].map { |r| r[:description] }).to(eq(["Fixed"]))
    end
  end
end

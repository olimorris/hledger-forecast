require_relative "../lib/hledger_forecast"

config = <<~CSV
  type,frequency,account,from,to,description,category,amount,roll-up,summary_exclude
  monthly,,Assets:Bank,01/03/2023,=24,Mortgage,Expenses:Mortgage,2000.55,,
  monthly,,Assets:Bank,01/03/2023,,Food,Expenses:Food,100,,
  monthly,,Assets:Savings,01/03/2023,,Savings,Assets:Bank,-1000,,
  custom,every 2 weeks,[Assets:Bank],01/05/2023,,Hair and beauty,[Expenses:Personal Care],80,26,
  custom,every 2 weeks,[Assets:Checking],01/05/2023,,Extra Food,[Expenses:Groceries],50,73,
  settings,currency,GBP,,,,,,,,
CSV

RSpec.describe HledgerForecast::Summarizer do
  before { allow(Date).to(receive(:today).and_return(Date.new(2024, 6, 1))) }

  describe "#summarize with roll_up" do
    let(:result) { described_class.summarize(config, {roll_up: "monthly"}) }
    let(:output) { result[:output] }

    it "includes the expected summary keys" do
      expect(output.first).to(include(:account, :from, :to, :type, :frequency))
    end

    it "returns the raw amount on each row" do
      expect(output.first[:amount]).to(eq(2000.55))
    end

    it "calculates rolled_up_amount for custom transactions" do
      expect(output.last[:rolled_up_amount]).to(eq((50.0 * 73.0) / 12.0))
    end

    it "returns a row for each non-excluded transaction" do
      expect(output.length).to(eq(5))
    end

    it "uses the calculated TO date from the CSV formula" do
      expect(output.first[:to]).to(eq(Date.parse("2025-02-28")))
    end
  end

  describe "#summarize without roll_up" do
    let(:output) { described_class.summarize(config)[:output] }

    it "returns a row for each non-excluded transaction" do
      expect(output.length).to(eq(5))
    end

    it "includes annualised_amount" do
      expect(output.first).to(have_key(:annualised_amount))
    end
  end
end

FILTER_CONFIG = <<~CSV
  type,frequency,account,from,to,description,category,amount,roll-up,summary_exclude
  monthly,,Assets:Bank,01/03/2023,,Food,Expenses:Food,100,,
  monthly,,Assets:Bank,01/03/2023,01/01/2025,Mortgage,Expenses:Mortgage,2000,,
  yearly,,Assets:Bank,01/04/2023,01/06/2028,Insurance,Expenses:Insurance,500,,
  monthly,,Assets:Bank,01/01/2028,,Gym,Expenses:Gym,50,,
  once,,Assets:Bank,05/03/2023,,Laptop refund,Expenses:Shopping,-3000,,
  once,,Assets:Bank,20/12/2026,,Christmas,Expenses:Gifts,300,,
  once,,Assets:Bank,05/03/2029,,New car,Expenses:Car,10000,,
CSV

AMOUNT_CHANGE_CONFIG = <<~CSV
  type,frequency,account,from,to,description,category,amount,roll-up,summary_exclude,tag
  monthly,,Assets:Monzo,01/03/2023,31/12/2026,Food,Expenses:Groceries,300,,,fixed
  monthly,,Assets:Monzo,01/01/2027,,Food,Expenses:Groceries,360,,,fixed
  monthly,,Assets:Monzo,01/09/2025,+38,Degree,Expenses:Education,361,,,
  settings,currency,GBP,,,,,,,,
CSV

RSpec.describe HledgerForecast::Summarizer do
  before { allow(Date).to(receive(:today).and_return(Date.new(2026, 12, 13))) }

  def descriptions(options, config = FILTER_CONFIG)
    described_class.summarize(config, options)[:output].map { |r| r[:description] }
  end

  def monthly_total(options)
    described_class.summarize(AMOUNT_CHANGE_CONFIG, {roll_up: "monthly"}.merge(options))[:output]
      .select { |r| r[:description] == "Food" }
      .sum { |r| r[:rolled_up_amount] }
  end

  describe "as at today" do
    it "summarizes as at today by default" do
      expect(described_class.summarize(FILTER_CONFIG, {})[:settings].as_at).to(eq(Date.new(2026, 12, 13)))
    end

    it "keeps recurring rows running today" do
      expect(descriptions({roll_up: "monthly"})).to(include("Food", "Insurance"))
    end

    it "drops rows that have ended" do
      expect(descriptions({roll_up: "monthly"})).not_to(include("Mortgage"))
    end

    it "drops rows that have not started" do
      expect(descriptions({roll_up: "monthly"})).not_to(include("Gym"))
    end

    it "counts only the active row when an amount changes" do
      expect(monthly_total({})).to(eq(300.0))
    end

    it "resolves computed TO dates" do
      expect(descriptions({}, AMOUNT_CHANGE_CONFIG)).to(include("Degree"))
      expect(descriptions({from: Date.new(2028, 11, 1)}, AMOUNT_CHANGE_CONFIG)).not_to(include("Degree"))
    end

    it "keeps a row on its last day" do
      expect(descriptions({from: Date.new(2028, 6, 1)})).to(include("Insurance"))
      expect(descriptions({from: Date.new(2028, 6, 2)})).not_to(include("Insurance"))
    end
  end

  describe "one-off rows" do
    it "keeps a one-off in the same month for a monthly roll-up" do
      expect(descriptions({roll_up: "monthly"})).to(eq(["Food", "Insurance", "Christmas"]))
    end

    it "drops a one-off outside the roll-up period" do
      expect(descriptions({roll_up: "monthly", from: Date.new(2027, 1, 1)})).not_to(include("Christmas"))
    end

    it "uses the calendar year for a yearly roll-up" do
      expect(descriptions({roll_up: "yearly", from: Date.new(2026, 1, 1)})).to(include("Christmas"))
      expect(descriptions({roll_up: "yearly", from: Date.new(2027, 1, 1)})).not_to(include("Christmas"))
    end

    it "uses the calendar quarter for a quarterly roll-up" do
      expect(descriptions({roll_up: "quarterly", from: Date.new(2026, 10, 1)})).to(include("Christmas"))
      expect(descriptions({roll_up: "quarterly", from: Date.new(2026, 9, 30)})).not_to(include("Christmas"))
    end

    it "uses the calendar month without a roll-up" do
      expect(descriptions({})).to(include("Christmas"))
    end

    it "excludes every one-off with exclude_once" do
      expect(descriptions({roll_up: "monthly", exclude_once: true})).to(eq(["Food", "Insurance"]))
    end
  end

  describe "with from" do
    it "summarizes as at a future date" do
      expect(descriptions({roll_up: "monthly", from: Date.new(2028, 1, 1)})).to(eq(["Food", "Insurance", "Gym"]))
    end

    it "picks up a one-off in that period" do
      expect(descriptions({roll_up: "yearly", from: Date.new(2029, 9, 1)})).to(eq(["Food", "Gym", "New car"]))
    end

    it "counts the new amount once it starts" do
      expect(monthly_total({from: Date.new(2027, 1, 1)})).to(eq(360.0))
    end
  end

  describe "with all" do
    it "includes every row regardless of dates" do
      expect(descriptions({all: true})).to(
        eq(["Food", "Mortgage", "Insurance", "Gym", "Laptop refund", "Christmas", "New car"])
      )
    end

    it "adds both rows of an amount change" do
      expect(monthly_total({all: true})).to(eq(660.0))
    end

    it "still excludes one-offs with exclude_once" do
      expect(descriptions({all: true, exclude_once: true})).to(eq(["Food", "Mortgage", "Insurance", "Gym"]))
    end

    it "drops only rows that finished before from" do
      expect(descriptions({all: true, from: Date.new(2027, 9, 1)})).to(eq(["Food", "Insurance", "Gym", "New car"]))
    end
  end
end

RSpec.describe HledgerForecast::SummarizerFormatter do
  before { allow(Date).to(receive(:today).and_return(Date.new(2026, 12, 13))) }

  def title(options)
    summary = HledgerForecast::Summarizer.summarize(FILTER_CONFIG, options)
    described_class.format(summary[:output], summary[:settings]).to_s.gsub(/\e\[([;\d]+)?m/, "").lines[1]
  end

  it "shows the as-at date in the title" do
    expect(title({roll_up: "monthly"})).to(include("FORECAST SUMMARY (MONTHLY ROLL UP) AS AT DEC 2026"))
  end

  it "shows the from date as the as-at date" do
    expect(title({from: Date.new(2027, 9, 1)})).to(include("FORECAST SUMMARY AS AT SEP 2027"))
  end

  it "leaves the as-at date out with all" do
    expect(title({all: true, roll_up: "monthly"})).to(include("FORECAST SUMMARY (MONTHLY ROLL UP) "))
    expect(title({all: true})).not_to(include("AS AT"))
  end
end

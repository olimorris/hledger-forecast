#!/usr/bin/env ruby

require "colorize"
require "csv"
require "date"
require "dentaku"
require "highline"
require "money"
require "optparse"
require "terminal-table"

Money.locale_backend = nil
Money.rounding_mode = BigDecimal::ROUND_HALF_UP
Money.default_currency = "USD"

require_relative "hledger_forecast/calculator"
require_relative "hledger_forecast/settings"
require_relative "hledger_forecast/transaction"
require_relative "hledger_forecast/loan"
require_relative "hledger_forecast/forecast"
require_relative "hledger_forecast/formatter"
require_relative "hledger_forecast/generator"
require_relative "hledger_forecast/summarizer"
require_relative "hledger_forecast/summarizer_formatter"
require_relative "hledger_forecast/summarizer_exporter"
require_relative "hledger_forecast/comparator"
require_relative "hledger_forecast/cli"
require_relative "hledger_forecast/version"

require_relative "hledger_forecast/transactions/default"

# frozen_string_literal: true

source "https://rubygems.org"

gemspec

group :development, :test do
  gem "activejob", require: false # the opt-in Rails integration is specced against these three
  gem "activerecord", require: false
  gem "activesupport", require: false # time helpers in specs; the library itself loads none of it
  gem "rake"
  gem "rspec", "~> 3.13"
  gem "rubocop", "~> 1.0", require: false
  gem "sqlite3", require: false
  gem "super_diff", "~> 0.16"
end

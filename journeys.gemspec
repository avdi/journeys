# frozen_string_literal: true

require_relative "lib/journeys/version"

Gem::Specification.new do |spec|
  spec.name = "journeys"
  spec.version = Journeys::VERSION
  spec.authors = ["Avdi Grimm"]
  spec.homepage = "https://github.com/avdi/journeys"
  spec.summary = "Process objects for multi-step, non-transactional work"
  spec.license = "MIT"

  spec.required_ruby_version = ">= 3.3"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir.chdir(__dir__) { Dir["lib/**/*", "docs/**/*", "README.md", "LICENSE"] }
end

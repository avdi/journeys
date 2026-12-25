RSpec.configure do |config|
  config.around(type: :journey) do |example|
    in_memory = Journeys::Journey.havens.with(described_class.name => Journeys::Journey::MemoryHaven.new)
    Journeys::Journey.with_havens(in_memory) { example.run }
  end
end

RSpec.configure do |config|
  config.around(type: :journey) do |example|
    in_memory = Journeys::HavenRegistry.new(described_class.name => Journeys::MemoryHaven.new)
    Journeys.with_havens(in_memory) { example.run }
  end
end

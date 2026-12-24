# Journeys

A Journey is a noun-ified process object: a class whose instance owns one
specific run of a multi-step, non-transactional task — the kind that calls paid
APIs, waits on the world, half-finishes, and gets retried.

```ruby
require "journeys"

class EpisodeImport
  include Journeys::Journey

  stage def fetch_audio = @audio = "episode-12.mp3"
  stage def transcribe  = @transcript = "Transcript of #{@audio}"
end

import = EpisodeImport.new
import.traverse
import.journey_succeeded? # => true
```

- [Why, and what it looks like](docs/README.md)
- [Guide](docs/guide/README.md), one feature at a time
- [Decisions](docs/adr/README.md)
- [Glossary](docs/glossary.md)

## Parts

| Require | What it brings |
|---|---|
| `journeys` | `Journeys::Journey`, durable journeys, `Journeys::Archetype`, `Journeys::Telemetry` |
| `journeys/test_bench` | `Journeys::Journey::TestBench`, a plain-Ruby harness |
| `journeys/rspec` | `type: :journey` groups, verbs and matchers over the test bench |
| `rubocop/cop/journey/*` | the `Journey/*` cops |

A host names where telemetry goes:

```ruby
Journeys::Telemetry.adapter_source = -> { MyApp.telemetry }
Journeys::Telemetry.error_reporter_source = -> { MyApp.error_reporter }
```

## Development

```sh
bundle install
bundle exec rspec
```

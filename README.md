# Journeys

Journeys is a Ruby library for writing a multi-step process as one class. The
class is a journey. Its stages run in order. One instance is one run of the
process, and a run can be saved, resumed after a wait or a crash, retried, and
tested stage by stage.

It is meant for work that is not one transaction: work that calls paid
services, waits on the outside world, can stop half way, and is tried again.

```ruby
require "journeys"

class Fulfillment
  include Journeys::Journey

  stage def charge = @charge_id = "ch_1"
  stage def print  = @job_id = "pj_1"
  stage def ship   = @tracking_number = "1Z999"
end

run = Fulfillment.new
run.traverse(to: :ship)
run.at?(:ship)      # => true
run.past?(:charge)  # => true
run.traverse
run.succeeded?      # => true
```

## Learning it

The guide builds one application, a print-on-demand zine shop called
Smallpress, by two routes. Both end with the same code.

- [Journeys from scratch](docs/guide/from-scratch/README.md) builds the shop
  with journeys from the first line of process code. Start here.
- [Refactoring a Rails app to Journeys](docs/guide/refactoring/README.md) is
  the alternative for a reader who has an existing app to convert. It starts
  from the same shop made of ActiveRecord models, service objects and jobs,
  and moves its order process into journeys one chapter at a time.
- [Advanced topics](docs/guide/advanced/README.md) continues from the finished
  app of either route.

The guide is also published, with the API documentation, at
<https://avdi.github.io/journeys/>.

Reference:

- [Syllabus](docs/guide/syllabus.md): every feature, in teaching order
- [Glossary](docs/glossary.md)
- [Decisions](docs/adr/README.md): the architecture decision records the code cites

## The example apps

| Directory | What it is |
|---|---|
| `examples/smallpress-greenfield` | The shop built from scratch. Tags `scratch-00` to `scratch-10` mark each chapter. |
| `examples/smallpress-services` | The service-object app the refactoring route starts from. It is not changed. |
| `examples/smallpress` | The same app, refactored. Tags `refactor-00` to `refactor-09` mark each chapter; the advanced chapters continue here. |

Each is a Rails app with its own suite:

```sh
cd examples/smallpress
../../script/exec bin/rails db:prepare
../../script/exec bundle exec rspec
```

## Parts

| Require | What it brings |
|---|---|
| `journeys` | `Journeys::Journey`, durable journeys, `Journeys::Archetype`, `Journeys::Telemetry` |
| `journeys/active_record_haven` | a haven that keeps durable runs in ActiveRecord tables |
| `journeys/active_job` | `Journeys::JourneyJob` and a launch strategy that drives runs from ActiveJob |
| `journeys/test_bench` | `Journeys::TestBench`, a plain-Ruby harness |
| `journeys/rspec` | `type: :journey` groups, verbs and matchers over the test bench |
| `rubocop/cop/journey/*` | the `Journey/*` cops |

## Development

`script/exec` runs a command in the project's environment: the devcontainer
when Docker is present, the local Ruby otherwise.

```sh
script/exec bundle exec rspec        # the gem's suite
script/check-doc-snippets            # the guide's code samples match the example apps
script/check-doc-diagrams            # every Mermaid diagram in the guide renders
script/exec script/site build        # the website, into tmp/site
```

To release, run one of these on the host, not through `script/exec`, because
the devcontainer has no git credentials. Each one bumps the version, commits,
tags `vX.Y.Z` and pushes. The tag push makes GitHub Actions publish the gem.

```sh
rake cut:patch                       # 0.1.0 -> 0.1.1
rake cut:minor                       # 0.1.0 -> 0.2.0
rake cut:major                       # 0.1.0 -> 1.0.0
rake 'cut[0.2.0.rc1]'                # any version newer than the current one
```

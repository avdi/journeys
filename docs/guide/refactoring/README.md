# Refactoring track

This track starts from Smallpress as a Rails app built with ActiveRecord
models, service objects and jobs, and moves its order process into journeys
one chapter at a time. The starting app is `examples/smallpress-services/`.
The refactored app is `examples/smallpress/`; the tree at the end of chapter
*NN* is tagged `refactor-NN`.

This track is the alternative to the
[from-scratch track](../from-scratch/README.md), for a reader who has an
existing app of ActiveRecord models and service objects to convert. The
from-scratch track covers the same features and is the recommended start for
a reader who is learning the gem.

Code samples name their source file and tag. `script/check-doc-snippets`
checks each one against the repository.

## Contents

0. [The app as it stands](00-the-app-as-it-stands.md)
1. [Name the process](01-name-the-process.md)
2. [Outcomes](02-outcomes.md)
3. [Needs, enactments and the bench](03-needs-enactments-and-the-bench.md)
4. [Durable](04-durable.md)
5. [Waiting](05-waiting.md)
6. [Shipping](06-shipping.md)
7. [Excursions](07-excursions.md)
8. [Cancellation](08-cancellation.md)
9. [Tidying up](09-tidying-up.md)

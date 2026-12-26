# From-scratch track

This track builds Smallpress, a print-on-demand zine shop, with journeys from
the first line of process code. It starts from a Rails app that takes orders
and does nothing with them, and adds the order process one chapter at a time.
The app is `examples/smallpress-greenfield/`; the tree at the end of chapter
*NN* is tagged `scratch-NN`.

The track assumes Ruby and Rails, and nothing about the `journeys` gem. It is
the recommended start to the guide. A reader who has an existing app of
ActiveRecord models and service objects to convert can read the
[refactoring track](../refactoring/README.md) in its place. That track covers
the same features.

Code samples name their source file and tag. `script/check-doc-snippets`
checks each one against the repository.

## Contents

0. [The shop and its providers](00-the-shop-and-its-providers.md)
1. [A journey and its stages](01-a-journey-and-its-stages.md)
2. [Outcomes](02-outcomes.md)
3. [Needs, companions and the bench](03-needs-companions-and-the-bench.md)
4. [Enactments and transacts](04-enactments-and-transacts.md)
5. [Durable runs](05-durable-runs.md)
6. [Waiting and snapshots](06-waiting-and-snapshots.md)
7. [Shipping](07-shipping.md)
8. [Excursions](08-excursions.md)
9. [A second journey](09-a-second-journey.md)
10. [The app's own module](10-the-apps-own-module.md)

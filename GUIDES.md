# Guides

Any code that orchestrates a Journey's progress can be called a "guide". But there can also be various kinds of Guide implemented as named classes, such as a TestGuide (for testing a Journey) or a ReplGuide (for interactively exercising a Journey)

## Interactive Journeys

A major goal for Journeys is that for manual testing it should be possible to pair them with an interactive REPL-style "guide" where control returns to the user prompt at each waypoint.

## Composability

Journeys can defer to sub-journeys (called "sojourns") in such a way that their yields to the guide are "flattened".

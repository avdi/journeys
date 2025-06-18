# Journey Identifiers and Paths

## Journey Identifiers

Every Journey must have a unique `identifier`, of the form `name[<disambiguation>]` accessed as `my_journey.identifier`. Identifier combines a meaningful name along with the attributes that make this Journey distinct from others of the same name. Examples:

- `inbox_load[joe@example.org]`
- `email_fetch[joe@example.org,12345]`
- `db_clean[54321]`

Each Journey determines what attributes to put between the brackets and in what order, and how to interpret them. But they must uniquely identify the journey and be sufficient to look up or create the Journey.

If a Journey is ephemeral and cannot be looked-up or reconstituted in any way, it is identified with empty brackets:

`inbox_test[]`

## Journey Paths

The Guide will receive sojourn waypoints with an identifier indicating the nesting in UNIX path style, such as:

`inbox_load[joe@example.org]/email_fetch[joe@example.org,12345]`

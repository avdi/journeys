# Journey Objects

**Note: This document describes a Ruby-language-specific implementation of the Journey Objects pattern. The core concepts are language-agnostic, but the syntax, examples, and specific implementation details (such as Pattern matching with `===`) are Ruby-specific.**

A Journey Object (or simply *Journey*) represents a distinct named non-transactional business domain task or process which consists  of one or more sequential steps, activities, or decisions (collectively known as *actions*). It is considered non-transactional because any of the actions may:
- take a non-trivial or indeterminate amount of time
- fail temporarily, recoverably, or non-recoverably
- pend on some external state or resource availability (e.g. for a certain amount of wall-clock time to pass, or for a pooled connection to become available)
- require an external, possibly user-provided decision
- produce or change persistent artifacts as a side-effect (e.g. database records other than the Journey object itself, files in block storage, S3 assets, or user-visible output). These changes in the wider system may not be possible to "roll back" transactionally.
- Consume limited resources, such as usage towards an API quota
An instance of a Journey represents a specific and unique instance of that process being performed. E.g. an instance of `InboxLoadJourney` might represent "the inbox load initiated by user Bob Smith clicking the Load button at 8:20AM Central". By definition, a given individual Journey cannot be "reset" or "re-used" for another repetition of the same task. Attempting to do so is an error. In this sense, Journeys are "disposable objects".

Note however that it may be necessary for a single unique long-lived Journey to be represented by more than one in-memory object instance over time, as the Journey state is persisted and reloaded from  storage. For this reason, part of the Journey specification is that a Journey must be able to provide a serializable "snapshot" of itself that contains all information needed to reconstitute a new object in the same state. This snapshot must not include references to any ephemeral resources such as filehandles or database connections.

## Why

Journeys are are an attempt after decades of software development to address some of testing and debuggins objects that model business processes and workflows.

### Externalize Dependencies

TODO...

### Flatten Nested Logic

TODO...

### Linearize Inputs and Outputs

TODO...

## Using a Journey

The canonical "shape" of using a Journey looks like this (Ruby syntax):

```ruby
guidance = {}
while (waypoint = inbox_load.proceed(guidance))
  case waypoint[:status]
  when :pending
    # satisfy waypoint[:needs], waypoint[:conditions], waypoint[:cues], 
    # or waypoint[:choices], and continue
  when :progress
    # update UI with progress at a natural pausing point
    # choose to continue forward or not
  when :sojourn
    # push a new sub-Journey onto the stack and orchestrate it until finished
  when :setback
    # handle transient failures and errors. 
    # Notes: fatal errors result in finishing and a falsey result.
end
```

The code / process responsible for "running" the Journey in this way is referred to as a "guide".

## Waypoints

A Waypoint is a dictionary / hash lookup or compatible object which contains keys for:

- **status**: one of: 
	- `ready` to start
	- `pending` some external `conditions`(s) to be fulfilled (listed in` waypoint[:conditions]`); and/or some named resource(s) to be `provide`d (listed in `waypoint[:needs]`); and/or external actions to be invoked (listed in `waypoint[:cues]`); and or a `decision` to be issued for options listed in `waypoint[:choices]`
	- `sojourn`: a sub-journey is ready to start or in progress; see its status
	- `progress`: paused to report progress at some natural breaking point. Such as finishing one iteration, or having expended a certain amount of time waiting on I/O. Specifics found in `waypoint[:report]`.
	- `setback`: a non-fatal problem has arisen. Details in `waypoint[:problem]`.
	- `failure`: a non-recoverable problem has arisen. Details in `waypoint[:problem]`.
- **path**: the current Journey Path, e.g. `inbox_load[joe@example.org]/email_fetch[joe@example.org,12345]`
- **needs**: a mapping from names to Patterns that must be `provide`d before the journey can continue. Needs are about **obtaining** specific resources or results.
- **accepts**: a mapping from names to Patterns (similar to `needs`) that *may* be `provide`d to influence further processing, but which are not blocking.
- **conditions** that must be `satisfy`-d. Conditions are about **waiting** for external state to become true.
- **cues** for side-effecting operations to be performed on behalf of the journey. Each cue is a dictionary containing an `action` key and optionally a `token` key for coordination. See [Cues and External Actions](#cues-and-external-actions) for details.
- **choices** for externalizing decisions. See [Choices and Decisions](#choices-and-decisions) for details.
- **report**: information about what has been done for the `progress`  status.
- **problem**: corresponding to `setback` or `failure`.
- **sojourn**:
  - **identifier**: A valid Journey Identifier, e.g. `email_fetch[joe@example.org,12345]`.
  - **journey**: a Journey object matching the identifier. Note that this attribute is considered "advisory": in most cases this is the object that will be used, but the Guide does have the opportunity to ignore it e.g. for testing purposes.
- **command_result**: (optional) appears after proceeding with a command, containing the results of out-of-band command execution. See [Out-of-Band Commands](#out-of-band-commands) for details.
- **notes**: loosely structured ephemeral info about the

## Guidance

Guidance is issued with e.g. `my_journey.proceed(my_next_guidance)`. It may contain:

- `provide`: a map of need/accept names to resources (objects) that satisfy those needs. The names correspond to keys from `waypoint[:needs]` and `waypoint[:accepts]` mappings.
- `satisfy`: a map of symbolic values and tokens referenced in `waypoint[:conditions]` that have been evaluated; mapped to their current values or status. E.g. `{ "$current_time" => <timestamp>, "backup_001" => { status: "complete", success: true } }`
- `dispositions`: A list of cue dispositions, each containing the `token` (if provided when the cue was issued), `disposition` status (e.g. `success`, `skipped`, `started`, `failed`), and other relevant outcome information. Used to satisfy token-based needs declared by the Journey.
- `decision`: the chosen option when responding to `waypoint[:choices]`. For explicit choice maps, provide the choice key. For pattern-based choices, provide a value matching the pattern.
- `command`: a means to deliver out-of-band instructions to the Journey. Commands take precedence over other actions and ignore outstanding needs, conditions, etc. See [Out-of-Band Commands](#out-of-band-commands) for details.

## Conditions

See [Conditions](./CONDITIONS.md)

## Cues and External Actions

See [Cues and External Actions](./CUES.md)

## Choices and Decisions

Choices enable Journeys to externalize decisions to the Guide, allowing business logic to remain separate from decision-making mechanisms. When a Journey reaches a decision point, it presents the available options as choices and waits for the Guide to provide a decision.

### Choice Structure

Choices are provided in the `waypoint[:choices]` key and can take two forms:

#### 1. Explicit Choice Map

A map where each choice key is mapped to an object containing at least a human-readable `$description`:

```ruby
waypoint[:choices] = {
  "retry" => { "$description" => "Retry the failed operation" },
  "skip" => { "$description" => "Skip this item and continue" },
  "abort" => { "$description" => "Abort the entire process" }
}
```

Choice objects may contain additional metadata beyond the required `$description`:

```ruby
waypoint[:choices] = {
  "low_quality" => {
    "$description" => "Process with low quality settings",
    "processing_time" => "fast",
    "resource_usage" => "minimal"
  },
  "high_quality" => {
    "$description" => "Process with high quality settings",
    "processing_time" => "slow",
    "resource_usage" => "intensive"
  }
}
```

#### 2. Pattern-Based Choices

For open-ended decisions, choices can specify a Pattern (typically a class) that constrains the type of decision. The provided decision will be validated using Ruby's `===` operator:

```ruby
waypoint[:choices] = Integer  # Guide must provide an integer (validated with Integer === value)
waypoint[:choices] = String   # Guide must provide a string (validated with String === value)
```

See [Patterns](#patterns) for more details on Pattern objects.

### Decision Guidance

The Guide responds to choices by providing a `decision` in the guidance:

```ruby
# For explicit choices, provide the chosen key
guidance = { decision: "retry" }

# For pattern-based choices, provide a value matching the pattern
guidance = { decision: 42 }        # for Integer pattern
guidance = { decision: "continue" } # for String pattern
```

### Example Usage

```ruby
# Journey presents choices
waypoint = {
  status: :pending,
  choices: {
    "continue" => { "$description" => "Continue processing remaining items" },
    "pause" => { "$description" => "Pause and resume later" },
    "cancel" => { "$description" => "Cancel the entire operation" }
  }
}

# Guide makes decision
guidance = { decision: "continue" }

# Journey proceeds based on the decision
next_waypoint = journey.proceed(guidance)
```

## Out-of-Band Commands

Out-of-band commands provide a mechanism for the Guide to issue special instructions to a Journey that operate outside the normal flow of needs, conditions, and cues. Commands are delivered through the `command` key in guidance and always take precedence over other actions that might be indicated by a proceed call.

### Command Behavior

When a command is issued:
- It **takes precedence** over all other guidance (needs, conditions, cues, decisions, etc.)
- It **ignores** any outstanding needs, conditions, or other blocking states
- The Journey processes the command immediately and returns a waypoint with `command_result`

### Command Structure

Commands are issued in guidance:

```ruby
guidance = { command: "$snapshot" }
waypoint = journey.proceed(guidance)
```

### Command Results

After processing a command, the Journey returns a waypoint containing a `command_result` key. This result always includes:
- The **command name** that initiated the result (as a key)
- **Arbitrary additional keys** specific to the command's output

```ruby
# Example command result for $snapshot
waypoint = {
  status: :ready,  # or whatever the normal status would be
  command_result: {
    command_name: => "$snapshot",           # indicates this result is from $snapshot command
    "snapshot" => { ... }          # the actual snapshot data
  }
}

# Example command result for $cleanup
waypoint = {
  status: :ready,
  command_result: {
    connections_closed: => 3,     # additional result data
    resources_freed: ["db_pool", "cache_connection"]
  }
}
```

### Standard Commands

#### `$snapshot`
Requests a serializable snapshot of the Journey's current state, suitable for persistence and later reconstitution.

```ruby
guidance = { command: "$snapshot" }
waypoint = journey.proceed(guidance)

# Result contains the snapshot
snapshot_data = waypoint[:command_result]["snapshot"]
```

#### `$cleanup`
Instructs the Journey to dispose of live connections, file handles, and other ephemeral resources in preparation for orderly shutdown or serialization.

```ruby
guidance = { command: "$cleanup" }
waypoint = journey.proceed(guidance)

# Result may contain information about what was cleaned up
cleanup_info = waypoint[:command_result]
```

### Command Frequency

The `command_result` key will appear **at least once** after proceeding with a command.

## Patterns

*This section is a stub and will be expanded in future iterations.*

Patterns are objects that describe the shape, type, or constraints of data that a Journey expects. In Ruby, a Pattern must implement the `===` operator (case equality) to allow matching against provided values. The most common Pattern is a class (e.g., `Integer`, `String`, `UserData`), which naturally implements `===` for type checking, but Patterns can be more sophisticated objects that provide validation, transformation, or generation capabilities.

Patterns are used in:
- **Choices**: To specify the type of decision expected from the Guide (validated with `===`)
- **Needs**: To describe and validate the type of resource required
- **Accepts**: To describe and validate the type of optional resource
- **Future extensions**: May be used for serialization and other type-related operations

### Needs and Accepts Structure

Both `needs` and `accepts` are always mappings from names to Patterns:

```ruby
# Example waypoint with needs and accepts
waypoint = {
  status: :pending,
  needs: {
    "user_email" => String,
    "connection_timeout" => Integer,
    "backup_001.$result" => BackupResult
  },
  accepts: {
    "retry_count" => Integer,
    "debug_mode" => Boolean
  }
}

# Corresponding guidance providing resources
guidance = {
  provide: {
    "user_email" => "joe@example.org",
    "connection_timeout" => 30,
    "backup_001.$result" => backup_result_object,
    "retry_count" => 3  # optional, from accepts
  }
}
```

The Pattern serves as both documentation and validation - it tells the Guide what type of resource is expected and validates that the provided resource matches using Ruby's `===` operator (e.g., `String === "hello"` or `UserData === user_object`).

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
## Isolation

One of the fundamental guides of Journey design is that they should provide true dependency isolation, for both purposes of testing and of production flexibility. This includes isolation from concerns that would usually be implicit, such as the passage of. Where other business process abstractions might "pull" in what they need implicitly, Journeys always stop and ask for what they need from the wider world with symbolic names. Even clock time is requested, not relied-upon.

This means that testing a Journey can be extremely linear, without a need to "cue up" implicit dependencies like database records or global mock objects to respond in a certain way.

## Guides

Any code that orchestrates a Journey's progress can be called a "guide". But there can also be various kinds of Guide implemented as named classes, such as a TestGuide (for testing a Journey) or a ReplGuide (for interactively exercising a Journey)

## Interactive Journeys

A major goal for Journeys is that for manual testing it should be possible to pair them with an interactive REPL-style "guide" where control returns to the user prompt at each waypoint.

## Composability

Journeys can defer to sub-journeys (called "sojourns") in such a way that their yields to the guide are "flattened". 

## Prior Art and Alternatives

### Saga Pattern

The biggest difference from the Saga pattern is probably that Journeys are not at all concerned with rollback. Rollback management is not in scope.

### Coroutines

Journeys are comparable to coroutines, although they do not specify any specific parallelism model. Instead, a Guide serves as a "scheduler" and provides for swappable strategies.

## TBD: Considerations for Needs

- Need names may indicate structure/hierarchy. This is structure *within* the Journey, not in the wider system. E.g. if there is a sub-Journey `connection_test`, it may come back with a need for `connection_test/account_login;for_email=steve@example.org`.
	- Should the operator of the Journey see this structure??
- At each break, a Journey exposes one or more needs and accepts, not just one
- A need may have a controlled/canonical name e.g. `$time`
- A need may want to be satisfied with a new, unique instance of that thing distinct from the last time there was a need with that key
- A need may be for 0..N or 1...N of a thing rather than just one
	- OTOH this could be handled as an "accept"; the Journey could keep coming back as ready for more
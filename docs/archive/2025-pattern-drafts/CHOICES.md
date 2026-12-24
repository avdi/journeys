# Choices and Decisions

Choices enable Journeys to externalize decisions to the Guide, allowing business logic to remain separate from decision-making mechanisms. When a Journey reaches a decision point, it presents the available options as choices and waits for the Guide to provide a decision.

## Choice Structure

Choices are provided in the `waypoint[:choices]` key and can take two forms:

### 1. Explicit Choice Map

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

### 2. Pattern-Based Choices

For open-ended decisions, choices can specify a Pattern (typically a class) that constrains the type of decision. The provided decision will be validated using Ruby's `===` operator:

```ruby
waypoint[:choices] = Integer  # Guide must provide an integer (validated with Integer === value)
waypoint[:choices] = String   # Guide must provide a string (validated with String === value)
```

See [Patterns](./PATTERNS.md) for more details on Pattern objects.

## Decision Guidance

The Guide responds to choices by providing a `decision` in the guidance:

```ruby
# For explicit choices, provide the chosen key
guidance = { decision: "retry" }

# For pattern-based choices, provide a value matching the pattern
guidance = { decision: 42 }        # for Integer pattern
guidance = { decision: "continue" } # for String pattern
```

## Example Usage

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

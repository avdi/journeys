# Conditions

**Note: This document uses Ruby syntax and examples. See the main README for language-specific implementation notes.**

Conditions represent external state that a Journey must wait for before proceeding. Unlike `needs` (which request resources to be provided) or `cues` (which trigger actions), conditions express logical predicates about the external world that must evaluate to true.

Conditions are fundamentally about **waiting** - they represent blocking predicates that must be satisfied before a Journey can continue. This is distinct from `needs`, which are about **obtaining** - requesting specific resources or results to be provided.

A design constraint of conditions is that they must be easy to optimize.

## Key Distinction: Conditions vs Needs

- **Conditions**: "Wait until X is true" (e.g., "wait until current time >= 9:00 AM", "wait until backup process completes")
- **Needs**: "Give me X" (e.g., "give me the backup results", "give me the user's email address")

A Journey might use both: issue a cue to start a backup, declare a condition to wait for its completion, then later declare a need for the backup results.

## Condition Structure

Conditions are expressed as simple strings using a minimal predicate language designed for readability. The language uses canonical `$` prefixes for system-defined terms and treats states as ordered sequences that can be compared.

### Basic Predicates

#### Time-based Conditions
```ruby
waypoint[:conditions] = [
  "$current_time >= 2024-01-15T09:00:00Z",
  "$current_time <= 2024-01-15T17:00:00Z",
  "$current_time == 2024-01-15T12:00:00Z"
]
```

#### User-defined Variable Conditions
```ruby
waypoint[:conditions] = [
  "token_count == 0",
  "queue_size >= 100",
  "retry_attempts < 3"
]
```

User-defined variables are implicitly scoped to the current journey. When referenced in conditions, they are automatically qualified by the Guide with the journey path. For example, `token_count` in a sojourn becomes `./email_fetch[joe@example.org,12345]#token_count` internally to prevent confusion with variables of the same name in the parent journey.

### Variable Scoping

Variables are automatically scoped by the Guide to prevent name collisions:

- **Main Journey**: `token_count` → `./inbox_load[joe@example.org]#token_count`
- **Sojourn**: `token_count` → `./inbox_load[joe@example.org]/email_fetch[joe@example.org,12345]#token_count`

This ensures that a `retry_count` variable in the main journey is completely separate from a `retry_count` variable in a sojourn, even though both are written simply as `retry_count` in their respective Journey code.

### Token-based Conditions (Cue Coordination)

When a Journey needs to wait for a cued action to complete (but doesn't need its results), it uses token-based conditions with ordered state comparisons:

```ruby
# Issue a cue and wait for completion
waypoint[:cues] = [{ action: "start_backup", token: "backup_001" }]
waypoint[:conditions] = ["$actions[backup_001].status >= '$complete'"]
```

This is different from needing the results:
```ruby
# Issue a cue and request results (implies waiting for completion)
waypoint[:cues] = [{ action: "start_backup", token: "backup_001" }]
waypoint[:needs] = {
  "backup_001.$result" => {
    pattern: BackupResult,
    get: ->(args) { BackupService.get_result(args[:token]) },
    default: nil
  }
}
```

### Standard Action State Sequence

Action states follow this canonical ordered sequence (allowing `>=` comparisons):

1. `'$pending'` - Action has been cued but not started
2. `'$started'` - Action has begun execution
3. `'$complete'` - Action has finished (success or failure)
4. `'$success'` - Action has finished successfully
5. `'$failure'` - Action has finished unsuccessfully

Examples:
```ruby
# Wait for action to at least start
"$actions[email_001].status >= '$started'"

# Wait for action to finish (success or failure)
"$actions[backup_001].status >= '$complete'"

# Wait for successful completion specifically
"$actions[fetch_001].status == '$success'"
```

## Condition Satisfaction

The Guide satisfies conditions by providing values in the `satisfy` key of guidance:

```ruby
guidance = {
  satisfy: {
    "$current_time" => Time.parse("2024-01-15T09:30:00Z"),
    "./inbox_load[joe@example.org]#token_count" => 0,
    "./inbox_load[joe@example.org]#queue_size" => 100,
    "./inbox_load[joe@example.org]/email_fetch[joe@example.org,12345]#retry_attempts" => 2,
    "$actions" => {
      "backup_001" => { status: "$complete", success: true, finished_at: Time.now }
    }
  }
}
```

### Satisfaction Patterns

#### Magic System Variable Satisfaction
For conditions that reference magic system variables, the Guide provides the current value:

```ruby
# Condition
"$current_time >= 2024-01-15T09:00:00Z"

# Satisfaction
satisfy: {
  "$current_time" => Time.parse("2024-01-15T09:30:00Z")
}
```

#### User-defined Variable Satisfaction
For conditions that reference user-defined variables, the Guide automatically applies journey scoping and provides the current value:

```ruby
# Condition (as written in the Journey)
"token_count == 0"

# Satisfaction (with automatic scoping applied by Guide)
satisfy: {
  "./inbox_load[joe@example.org]#token_count" => 0
}
```

The Guide handles the scoping automatically - Journeys write simple variable names, but the Guide internally qualifies them with the journey path to prevent collisions between parent journeys and sojourns.

#### Action Status Satisfaction
For token-based conditions, the Guide provides action status information:

```ruby
# Condition
"$actions[backup_001].status >= '$complete'"

# Satisfaction
satisfy: {
  "$actions" => {
    "backup_001" => { status: "$success", finished_at: Time.now, result: "backup_id_12345" }
  }
}
```

## Integration with Cues Pattern

Conditions work seamlessly with the existing cues pattern to provide three coordination modes:

### 1. Fire-and-Forget (No Coordination)
```ruby
waypoint[:cues] = [{ action: "log_metrics" }]
# Journey continues immediately
```

### 2. Wait for Completion (Condition)
```ruby
waypoint[:cues] = [{ action: "send_email", token: "email_001" }]
waypoint[:conditions] = ["$actions[email_001].status >= '$complete'"]
# Journey waits until email sending completes, but doesn't need the result
```

### 3. Wait and Get Results (Need)
```ruby
waypoint[:cues] = [{ action: "fetch_data", token: "fetch_001" }]
waypoint[:needs] = {
  "fetch_001.$result" => {
    pattern: DataResult,
    get: ->(args) { DataService.get_result(args[:token]) },
    default: nil
  }
}
# Journey waits for completion AND gets the results
```

### 4. Start Now, Check Later (Condition + Future Need)
```ruby
# Start the backup
waypoint[:cues] = [{ action: "start_backup", token: "backup_001" }]

# ... journey continues with other work ...

# Later, wait for backup completion
waypoint[:conditions] = ["$actions[backup_001].status >= '$complete'"]

# Even later, get the backup results if needed
waypoint[:needs] = {
  "backup_001.$result" => {
    pattern: BackupResult,
    get: ->(args) { BackupService.get_result(args[:token]) },
    default: nil
  }
}
```

## Predicate Language Reference

### Comparison Operators
- `==` - Equals
- `!=` - Not equals
- `>` - Greater than
- `>=` - Greater than or equal (works with ordered state sequences)
- `<` - Less than
- `<=` - Less than or equal

### Variable Types

#### Magic System Variables (prefixed with `$`)
- `$current_time` - Current system time

#### User-defined Variables (no prefix, journey-scoped)
- Any variable name you define (e.g., `token_count`, `queue_size`, `retry_attempts`)
- Automatically scoped to the current journey by the Guide
- Internally qualified as `./journey_path#variable_name` to prevent collisions

#### Action Collections
- `$actions[token]` - Action status from cued operations (e.g., `$actions[backup_001]`)

### Canonical Action State Values (prefixed with `$`)

Action states follow this canonical ordered sequence (allowing `>=` comparisons):

- `'$pending'` - Action cued but not started
- `'$started'` - Action has begun
- `'$complete'` - Action finished (any outcome)
- `'$success'` - Action finished successfully
- `'$failure'` - Action finished unsuccessfully

### Property Access
- `.status` - Access status property of actions (e.g., `$actions[token].status`)

## Examples

### Scheduled Task
```ruby
# Wait until 9 AM to start processing
waypoint[:conditions] = ["$current_time >= 2024-01-15T09:00:00Z"]
```

### User-defined Variable Checks
```ruby
# Wait until token count reaches zero
waypoint[:conditions] = ["token_count == 0"]

# Wait until queue has enough items
waypoint[:conditions] = ["queue_size >= 100"]

# Ensure retry attempts haven't exceeded limit
waypoint[:conditions] = ["retry_attempts < 3"]
```

### Action Coordination
```ruby
# Start backup and wait for completion, but don't need results yet
waypoint[:cues] = [{ action: "start_backup", token: "backup_001" }]
waypoint[:conditions] = ["$actions[backup_001].status >= '$complete'"]

# Later, if we need the backup details:
waypoint[:needs] = {
  "backup_001.$result" => {
    pattern: BackupResult,
    get: ->(args) { BackupService.get_result(args[:token]) },
    default: nil
  }
}
```

### Multiple Conditions
```ruby
# All conditions must be satisfied (implicit AND)
waypoint[:conditions] = [
  "$current_time >= 09:00:00",
  "$actions[database_backup].status >= '$complete'",
  "token_count >= 5"
]
```

### Action State Progression
```ruby
# Wait for different stages of action completion
waypoint[:conditions] = [
  "$actions[email_001].status >= '$started'",    # Just started
  "$actions[backup_001].status >= '$complete'",  # Finished (any outcome)
  "$actions[fetch_001].status == '$success'"     # Successful completion only
]
```

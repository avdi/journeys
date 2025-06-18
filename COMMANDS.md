# Out-of-Band Commands

Out-of-band commands provide a mechanism for the Guide to issue special instructions to a Journey that operate outside the normal flow of needs, conditions, and cues. Commands are delivered through the `command` key in guidance and always take precedence over other actions that might be indicated by a proceed call.

## Command Behavior

When a command is issued:
- It **takes precedence** over all other guidance (needs, conditions, cues, decisions, etc.)
- It **ignores** any outstanding needs, conditions, or other blocking states
- The Journey processes the command immediately and returns a waypoint with `command_result`

## Command Structure

Commands are issued in guidance:

```ruby
guidance = { command: "$snapshot" }
waypoint = journey.proceed(guidance)
```

## Command Results

After processing a command, the Journey returns a waypoint containing a `command_result` key. This result always includes:
- The **command name** that initiated the result (as a key)
- **Arbitrary additional keys** specific to the command's output

```ruby
# Example command result for $snapshot
waypoint = {
  status: :ready,  # or whatever the normal status would be
  command_result: {
    "$snapshot" => true,           # indicates this result is from $snapshot command
    "snapshot" => { ... }          # the actual snapshot data
  }
}

# Example command result for $cleanup
waypoint = {
  status: :ready,
  command_result: {
    "$cleanup" => true,            # indicates this result is from $cleanup command
    "connections_closed" => 3,     # additional result data
    "resources_freed" => ["db_pool", "cache_connection"]
  }
}
```

## Standard Commands

### `$snapshot`
Requests a serializable snapshot of the Journey's current state, suitable for persistence and later reconstitution.

```ruby
guidance = { command: "$snapshot" }
waypoint = journey.proceed(guidance)

# Result contains the snapshot
snapshot_data = waypoint[:command_result]["snapshot"]
```

### `$cleanup`
Instructs the Journey to dispose of live connections, file handles, and other ephemeral resources in preparation for orderly shutdown or serialization.

```ruby
guidance = { command: "$cleanup" }
waypoint = journey.proceed(guidance)

# Result may contain information about what was cleaned up
cleanup_info = waypoint[:command_result]
```

## Command Frequency

The `command_result` key will appear **at least once** after proceeding with a command, but may appear in subsequent waypoints if the command's effects are ongoing or if additional result information becomes available.

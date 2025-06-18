# Cues and External Actions

Cues represent external side-effecting operations that a Journey needs performed on its behalf. Unlike `needs` (which request resources) or `conditions` (which wait for external state), cues trigger actions in the external system.

Cues are fundamentally fire-and-forget in nature. A Journey neither knows nor should care about whether they were actually performed, and if so, whether they were performed in-process or asynchronously. However, if a Journey needs to wait on the completion of an action or get output from it, it may attach a `token` to the cue. It can then express a need for that tagged action's completion or output as a *need*, either immediately or at some later waypoint.

Cues are also fundamentally advisory: a Guide can simply ignore them and claim that it did them. Which may be useful in testing or in incrementally evolving a system.

### Cue Structure

Each cue is a dictionary containing:
- **action**: A string identifying the operation to perform (e.g., `"send_email"`, `"log_metrics"`, `"start_backup"`)
- **args**: A dictionary of keyword arguments to pass to the action. 
- **token** (optional): A unique identifier for coordinating with the action's completion or results

Action name and arguments should not be assumed to correspond exactly to method names and parameters; the Guide is ultimately responsible for mapping from abstract actions to concrete implementations.

### Coordination Patterns

#### Fire-and-Forget Async
For actions where the Journey doesn't need to coordinate with completion:

```ruby
waypoint[:cues] = [{ action: "log_metrics" }]  # no token needed
```

The Guide performs the action asynchronously and the Journey continues without waiting.

#### Async with Immediate Synchronization
For actions where the Journey needs to wait for completion before proceeding:

```ruby
waypoint[:cues] = [{ action: "send_email", token: "email_001" }]
waypoint[:needs] = { "email_001.$finish" => CompletionStatus }
```

The Journey issues the cue and immediately declares a need for its completion, causing it to pause until the Guide reports the action's disposition.

#### Async with Future Synchronization
For actions where the Journey continues but will later need the results:

```ruby
# Issue the cue and continue
waypoint[:cues] = [{ action: "start_backup", token: "backup_789" }]

# ... journey continues with other work, then later:
waypoint[:needs] = { "backup_789.$result" => BackupResult }
```

This pattern allows the Journey to initiate long-running operations and coordinate with their completion at the optimal time.

### Need Name Structure for Token Coordination

When a Journey needs to coordinate with a cued action, it declares needs using the token and a suffix indicating what aspect of the action it requires.

#### Disposition Names

This list will grow, but these are the current canonically-defined resource suffixes as specifiable in needs:

- `<token>.$start` - Action has started
- `<token>.$finish` - Action has finished (success or failure)
- `"<token>.$success"` - Action has finished successfully
- `"<token>.$failure"` - Action has finished unsuccessfully
- `"<token>.$result"` - The primary result/return value of the action

User-defined dispositions should not start with `$`.

### Disposition Reporting

When providing guidance, the Guide reports action dispositions using the `dispositions` key:

```ruby
guidance = {
  dispositions: [
    {
      token: "email_001",
      disposition: "success",  # or "failure"
      completion_time: Time.now,
      message_id: "msg_12345"
    },
    {
      token: "backup_789",
      disposition: "failure",
      error: "Insufficient disk space"
    }
  ]
}
```

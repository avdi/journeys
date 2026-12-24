# Cues and External Actions

**Note: This document uses Ruby syntax and examples. See the main README for language-specific implementation notes.**

Cues represent external side-effecting operations that a Journey needs performed on its behalf. Unlike `needs` (which request resources to be provided) or `conditions` (which wait for external state to become true), cues trigger actions in the external system.

Cues are fundamentally fire-and-forget in nature. A Journey neither knows nor should care about whether they were actually performed, and if so, whether they were performed in-process or asynchronously. However, if a Journey needs to wait on the completion of an action or get output from it, it may attach a `token` to the cue. It can then express a need for that tagged action's completion or output as a *need*, either immediately or at some later waypoint.

Cues are also fundamentally advisory: a Guide can simply ignore them and claim that it did them. Which may be useful in testing or in incrementally evolving a system.

### Cue Structure

Each cue is a dictionary containing:
- **action**: A string identifying the operation to perform (e.g., `"send_notice"`, `"log_metrics"`, `"start_backup"`)
- **args**: A dictionary of keyword arguments to pass to the action.
- **token** (optional): A unique identifier for coordinating with the action's completion or results
- **run** (optional): An advisory callable object (proc/lambda) that, when executed, will synchronously perform the action

Action name and arguments should not be assumed to correspond exactly to method names and parameters; the Guide is ultimately responsible for mapping from abstract actions to concrete implementations.

#### Advisory Callable Objects

A cue SHOULD include an advisory callable object as `run` which when executed will synchronously perform the action. This callable provides a concrete implementation that the Guide can use directly if appropriate. The `args` from the cue WILL be passed to the `$run` callable when it is executed.

```ruby
waypoint[:cues] = [{
  action: "send_notice",
  args: { to: "user@example.com", subject: "Welcome" },
  token: "notice_001",
  run: => ->(to:, subject:) { NoticeService.send(to, subject) }
}]
```

A Guide implementation MAY default to executing such cues immediately when they are provided.

The `run` callable is purely advisory - Guides are free to ignore it and implement the action through other means based on the `action` name and `args`.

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
waypoint[:cues] = [{ action: "send_notice", token: "notice_001" }]
waypoint[:needs] = { "notice_001.$finish" => CompletionStatus }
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

#### Async with Completion Waiting (Condition)
For actions where the Journey needs to wait for completion but doesn't need the results:

```ruby
waypoint[:cues] = [{ action: "send_notice", token: "notice_001" }]
waypoint[:conditions] = ["$actions[notice_001].status >= '$complete'"]
```

This uses a condition (not a need) to wait for completion. The Journey pauses until the notice is sent, but doesn't request any result data. This is useful when you need to ensure an action completes before proceeding, but the action's output isn't needed for further processing.

### Complete Coordination Pattern Summary

The cues system supports four distinct coordination patterns:

#### 1. Fire-and-Forget
```ruby
waypoint[:cues] = [{
  action: "log_metrics",
  "run" => lambda { |args| MetricsLogger.log(args) }
}]
# No token, no waiting, no results - just trigger the action
```

#### 2. Wait for Completion Only
```ruby
waypoint[:cues] = [{
  action: "send_notification",
  token: "notify_001",
  "run" => lambda { |args| NotificationService.send(args) }
}]
waypoint[:conditions] = ["$actions[notify_001].status >= '$complete'"]
# Wait until action completes, but don't need the results
```

#### 3. Wait and Get Results
```ruby
waypoint[:cues] = [{
  action: "fetch_user_data",
  token: "fetch_001",
  "run" => lambda { |args| UserDataService.fetch(args[:user_id]) }
}]
waypoint[:needs] = { "fetch_001.$result" => UserData }
# Wait for completion AND get the results (implies completion waiting)
```

#### 4. Start Now, Coordinate Later
```ruby
# Issue the cue
waypoint[:cues] = [{ action: "start_backup", token: "backup_001" }]

# ... journey continues with other work ...

# Later, wait for completion
waypoint[:conditions] = ["$actions[backup_001].status >= '$complete'"]

# Even later, get results if needed
waypoint[:needs] = { "backup_001.$result" => BackupResult }
```

This flexibility allows Journeys to optimize their coordination with external actions based on their specific requirements.

For more details on conditions and their predicates, see [Conditions](./CONDITIONS.md).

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
      token: "notice_001",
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

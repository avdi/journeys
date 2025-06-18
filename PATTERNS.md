# Patterns

*This section is a stub and will be expanded in future iterations.*

Patterns are objects that describe the shape, type, or constraints of data that a Journey expects. In Ruby, a Pattern must implement the `===` operator (case equality) to allow matching against provided values. The most common Pattern is a class (e.g., `Integer`, `String`, `UserData`), which naturally implements `===` for type checking, but Patterns can be more sophisticated objects that provide validation, transformation, or generation capabilities.

Patterns are used in:
- **Choices**: To specify the type of decision expected from the Guide (validated with `===`)
- **Needs**: To describe and validate the type of resource required
- **Accepts**: To describe and validate the type of optional resource
- **Future extensions**: May be used for serialization and other type-related operations

## Needs and Accepts Structure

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

# Patterns

*This section is a stub and will be expanded in future iterations.*

Patterns are objects that describe the shape, type, or constraints of data that a Journey expects. In Ruby, a Pattern must implement the `===` operator (case equality) to allow matching against provided values. The most common Pattern is a class (e.g., `Integer`, `String`, `UserData`), which naturally implements `===` for type checking, but Patterns can be more sophisticated objects that provide validation, transformation, or generation capabilities.

Patterns are used in:
- **Choices**: To specify the type of decision expected from the Guide (validated with `===`)
- **Needs**: To describe and validate the type of resource required
- **Accepts**: To describe and validate the type of optional resource
- **Future extensions**: May be used for serialization and other type-related operations

## Needs and Accepts Structure

Both `needs` and `accepts` are always mappings from names to resource specifications. Each resource specification can be either a simple Pattern (for backward compatibility) or a hash containing pattern, callable, and default information:

### Simple Pattern Format (Backward Compatible)
```ruby
waypoint = {
  status: :pending,
  needs: {
    "user_handle" => String,
    "connection_timeout" => Integer
  }
}
```

### Extended Format with Callables and Defaults
```ruby
waypoint = {
  status: :pending,
  needs: {
    "user[42]" => {
      pattern: UserData,
      get: ->(args) { UserRepository.find(args[:id]) },
      default: nil
    },
    "random_number[100]+" => {
      pattern: Integer,
      get: ->(args) { rand(args[:max]) },
      default: 0
    },
    "backup_001.$result" => {
      pattern: BackupResult,
      get: ->(args) { BackupService.get_result(args[:token]) },
      default: nil
    }
  },
  accepts: {
    "retry_count" => {
      pattern: Integer,
      get: ->(args) { 3 },  # default retry count
      default: 1
    },
    "debug_mode" => Boolean  # simple pattern format
  }
}
```

### Structured Need Names

Need and accept names support structured patterns that can be matched with regular expressions and glob patterns:

- **Indexed access**: `user[42]`, `item[id=123]`, `cache[key="session_data"]`
- **Parameterized requests**: `random_number[100]`, `uuid[format=short]`
- **Repeatable patterns**: `batch_item[]+`, `log_entry[level=error]+`
- **Token-based results**: `backup_001.$result`, `notice_send.$status`

The Guide can match these patterns using regular expressions or glob patterns to provide appropriate resources.

## Resource Specification Properties

### `pattern` (Required)
The Pattern object that validates the provided resource using Ruby's `===` operator.

### `get` (Optional)
A callable object (typically a lambda or proc) that serves as a default resource provider. When the Guide cannot provide a resource through normal guidance, it may invoke the `get` callable as a fallback. The callable receives an `args` parameter containing parsed information from the structured name.

For example, with a need named `user[42]`:
```ruby
get: ->(args) {
  # args[:id] would be 42
  UserRepository.find(args[:id])
}
```

### `default` (Optional)
A fallback value to use when neither guidance nor the `get` callable can provide a resource. This is the final fallback before the Journey reports an unmet need.

## Guidance and Resource Provision

The Guide provides resources using the same `provide` key, matching against the structured names:

```ruby
# Corresponding guidance providing resources
guidance = {
  provide: {
    "user[42]" => user_object,
    "random_number[100]" => 73,
    "backup_001.$result" => backup_result_object,
    "retry_count" => 3  # optional, from accepts
  }
}
```

The Guide may use pattern matching to handle multiple similar needs efficiently:
```ruby
# Guide logic (conceptual)
needs.each do |name, spec|
  case name
  when /^user\[(\d+)\]$/
    user_id = $1.to_i
    provide[name] = UserRepository.find(user_id)
  when /^random_number\[(\d+)\]$/
    max_value = $1.to_i
    provide[name] = rand(max_value)
  end
end
```

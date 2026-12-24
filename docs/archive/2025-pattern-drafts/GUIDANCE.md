# Guidance

Guidance is issued with e.g. `my_journey.proceed(my_next_guidance)`. It may contain:

- `provide`: a map of need/accept names to resources (objects) that satisfy those needs. The names correspond to keys from `waypoint[:needs]` and `waypoint[:accepts]` mappings. Names may use structured patterns that can be matched with regular expressions or glob patterns.
- `satisfy`: a map of symbolic values and tokens referenced in `waypoint[:conditions]` that have been evaluated; mapped to their current values or status. E.g. `{ "$current_time" => <timestamp>, "backup_001" => { status: "complete", success: true } }`
- `dispositions`: A list of cue dispositions, each containing the `token` (if provided when the cue was issued), `disposition` status (e.g. `success`, `skipped`, `started`, `failed`), and other relevant outcome information. Used to satisfy token-based needs declared by the Journey.
- `decision`: the chosen option when responding to `waypoint[:choices]`. For explicit choice maps, provide the choice key. For pattern-based choices, provide a value matching the pattern.
- `command`: a means to deliver out-of-band instructions to the Journey. Commands take precedence over other actions and ignore outstanding needs, conditions, etc. See [Out-of-Band Commands](./COMMANDS.md) for details.

## Providing Resources for Structured Needs

When a Journey declares needs with structured names, the Guide can provide resources by matching the exact names or using pattern matching logic:

### Direct Name Matching
```ruby
# Journey declares needs
waypoint[:needs] = {
  "user[42]" => { pattern: UserData, get: ->(args) { UserRepository.find(args[:id]) } },
  "random_number[100]" => { pattern: Integer, get: ->(args) { rand(args[:max]) } },
  "config[database.timeout]" => { pattern: Integer, default: 30 }
}

# Guide provides resources by exact name match
guidance = {
  provide: {
    "user[42]" => user_object,
    "random_number[100]" => 73,
    "config[database.timeout]" => 60
  }
}
```

### Pattern-Based Resource Provision

Guides may implement pattern matching to handle multiple similar needs efficiently:

```ruby
# Conceptual Guide logic for handling structured needs
def provide_resources(needs)
  resources = {}

  needs.each do |name, spec|
    case name
    when /^user\[(\d+)\]$/
      user_id = $1.to_i
      resources[name] = UserRepository.find(user_id)
    when /^random_number\[(\d+)\]$/
      max_value = $1.to_i
      resources[name] = rand(max_value)
    when /^config\[(.+)\]$/
      config_key = $1
      resources[name] = Configuration.get(config_key)
    else
      # Fall back to get callable or default if available
      if spec.is_a?(Hash) && spec[:get]
        args = parse_structured_name(name)
        resources[name] = spec[:get].call(args)
      elsif spec.is_a?(Hash) && spec[:default]
        resources[name] = spec[:default]
      end
    end
  end

  { provide: resources }
end
```

### Fallback Resource Resolution

When the Guide cannot provide a resource through normal guidance, the Journey's resource specification provides fallback mechanisms:

1. **`get` callable**: Invoked with parsed arguments from the structured name
2. **`default` value**: Used as final fallback
3. **Unmet need**: Journey reports the need as unsatisfied

```ruby
# Example of fallback resolution
waypoint[:needs] = {
  "cache[session_123]" => {
    pattern: SessionData,
    get: ->(args) {
      # args[:key] would be "session_123"
      CacheService.get(args[:key])
    },
    default: SessionData.new  # fallback if cache miss
  }
}

# If Guide doesn't provide "cache[session_123]", the Journey will:
# 1. Try the get callable: CacheService.get("session_123")
# 2. Fall back to default: SessionData.new
# 3. Report unmet need if both fail
```

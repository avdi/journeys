# Journey Objects Examples

This directory contains concrete Ruby examples demonstrating the Journey Objects pattern in action.

## Order Fulfillment Journey

The `order_fulfillment_journey.rb` file contains a realistic e-commerce order fulfillment process that showcases all the key Journey Objects concepts:

### Journey Features Demonstrated

**🎯 Cues and External Actions**
- Inventory checking with token-based coordination
- Payment processing with completion waiting
- Shipping arrangement with async operations
- Customer notifications (fire-and-forget)

**📋 Needs and Resource Patterns**
- Structured need names: `order[12345]`, `shipping_preference[12345]`
- Token-based results: `inventory_001.$result`, `payment_001.$result`
- Fallback mechanisms with `get` callables and `default` values
- Pattern validation using Ruby's `===` operator

**⏳ Conditions and State Waiting**
- Action completion waiting: `$actions[token].status >= '$complete'`
- Ordered state comparisons with `$success`, `$failure`, `$complete`
- Integration with cues for coordination patterns

**🤔 Choices and Decision Points**
- Payment failure handling with multiple options
- Human-readable descriptions for each choice
- Externalized decision-making to the Guide

**📊 Status Management**
- `:pending` - waiting for external resources/actions
- `:ready` - can proceed immediately  
- `:progress` - reporting natural breaking points
- `:setback` - recoverable problems with retry options
- `:failure` - non-recoverable problems

**🔧 Commands**
- `$snapshot` - serializable state capture
- `$cleanup` - resource disposal

### Business Process Flow

1. **Start** → Request order data
2. **Inventory Check** → Cue async inventory verification
3. **Wait for Inventory** → Condition-based waiting for completion
4. **Payment Processing** → Cue payment with retry logic
5. **Payment Failure Handling** → Choice-based decision making
6. **Shipping Arrangement** → Multiple resource coordination
7. **Customer Notification** → Fire-and-forget completion
8. **Complete** → Journey finishes

### Key Patterns Illustrated

**Fire-and-Forget Cues**
```ruby
waypoint[:cues] = [{ action: "send_notification", args: {...} }]
# Journey continues immediately
```

**Wait for Completion (Condition)**
```ruby
waypoint[:cues] = [{ action: "process_payment", token: "payment_001" }]
waypoint[:conditions] = ["$actions[payment_001].status >= '$complete'"]
# Journey waits until payment completes, but doesn't need the result
```

**Immediate Sync (Need)**
```ruby
waypoint[:cues] = [{ action: "check_inventory", token: "inventory_001" }]
waypoint[:needs] = { "inventory_001.$result" => InventoryResult }
# Journey waits for completion AND gets the results
```

**Future Sync Pattern**
```ruby
# Issue the cue and continue
waypoint[:cues] = [{ action: "start_backup", token: "backup_001" }]
# ... journey continues with other work ...
# Later, wait for completion and get results
waypoint[:conditions] = ["$actions[backup_001].status >= '$complete'"]
waypoint[:needs] = { "backup_001.$result" => BackupResult }
```

## Simple Guide Example

The `simple_guide_example.rb` file shows how a Guide orchestrates the Journey:

### Guide Responsibilities

**Resource Provision**
- Satisfies `needs` by providing required resources
- Handles structured names with pattern matching
- Uses fallback mechanisms (`get` callables, defaults)

**Condition Satisfaction**
- Tracks active cued operations and their status
- Provides system variables like `$current_time`
- Manages user-defined variables with journey scoping

**Cue Processing**
- Executes external actions (simulated with async operations)
- Tracks token-based operations for coordination
- Handles both sync and async patterns

**Decision Making**
- Interprets choice options and makes decisions
- Can be automated (as in example) or interactive
- Supports both explicit choices and pattern-based decisions

### Running the Example

```ruby
# Run the complete example
ruby examples/simple_guide_example.rb
```

This will simulate a complete order fulfillment process, showing:
- Resource requests and provision
- Async operation coordination
- Decision points and choices
- Progress reporting and error handling

### Example Output

```
🚀 Starting order fulfillment for order 12345
==================================================

📍 Waypoint: order_fulfillment[12345]
   Status: pending
   Notes: Starting fulfillment process for order 12345
   🔍 Providing resource: order[12345]

📍 Waypoint: order_fulfillment[12345]
   Status: pending
   Notes: Checking inventory availability for 2 items
   🎯 Processing cue: check_inventory
     ✅ Completed cue inventory_12345_1234567890: check_inventory -> SUCCESS
   ⏳ Checking condition: $actions[inventory_12345_1234567890].status >= '$complete'
     ✅ Action status: inventory_12345_1234567890 -> $success

📍 Waypoint: order_fulfillment[12345]
   Status: pending
   Notes: Inventory check completed, proceeding to payment
   🔍 Providing resource: inventory_12345_1234567890.$result

... (continues through the full process)

✅ Journey completed!
```

## Key Insights

This example demonstrates how Journey Objects achieve:

1. **Dependency Isolation** - All external dependencies are explicitly requested
2. **Testability** - Each step can be tested in isolation with mock resources
3. **Flexibility** - Different Guides can provide different implementations
4. **Observability** - Clear visibility into process state and progress
5. **Error Handling** - Structured approach to failures and recovery
6. **Async Coordination** - Clean patterns for managing external operations

The Journey never "pulls" what it needs - it always "asks" the Guide, making the entire process externally controllable and highly testable.

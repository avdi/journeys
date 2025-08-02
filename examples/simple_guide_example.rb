# Example: Simple Guide for Order Fulfillment Journey
#
# This demonstrates how a Guide orchestrates a Journey, providing resources,
# satisfying conditions, handling cues, and making decisions.

require_relative 'order_fulfillment_journey'

class SimpleOrderGuide
  def initialize
    @active_cues = {}  # Track active background operations
    @user_variables = {}  # Track user-defined variables
  end
  
  def run_journey(order_id)
    journey = OrderFulfillmentJourney.new(order_id)
    guidance = {}
    
    puts "🚀 Starting order fulfillment for order #{order_id}"
    puts "=" * 50
    
    while (waypoint = journey.proceed(guidance))
      puts "\n📍 Waypoint: #{waypoint[:path]}"
      puts "   Status: #{waypoint[:status]}"
      puts "   Notes: #{waypoint[:notes]}" if waypoint[:notes]
      
      guidance = handle_waypoint(waypoint)
      
      break if waypoint[:status] == :failure
    end
    
    puts "\n✅ Journey completed!"
  end
  
  private
  
  def handle_waypoint(waypoint)
    guidance = {}
    
    # Handle needs (provide resources)
    if waypoint[:needs]
      guidance[:provide] = satisfy_needs(waypoint[:needs])
    end
    
    # Handle cues (trigger external actions)
    if waypoint[:cues]
      process_cues(waypoint[:cues])
    end
    
    # Handle conditions (check external state)
    if waypoint[:conditions]
      guidance[:satisfy] = satisfy_conditions(waypoint[:conditions])
    end
    
    # Handle choices (make decisions)
    if waypoint[:choices]
      guidance[:decision] = make_decision(waypoint[:choices])
    end
    
    # Handle different statuses
    case waypoint[:status]
    when :progress
      puts "   📊 Progress: #{waypoint[:report][:message]}" if waypoint[:report]
    when :setback
      puts "   ⚠️  Setback: #{waypoint[:problem][:message]}" if waypoint[:problem]
      puts "   🔄 Retry possible: #{waypoint[:problem][:retry_possible]}" if waypoint[:problem]
    when :failure
      puts "   ❌ Failure: #{waypoint[:problem][:message]}" if waypoint[:problem]
    end
    
    guidance
  end
  
  def satisfy_needs(needs)
    resources = {}
    
    needs.each do |need_name, spec|
      puts "   🔍 Providing resource: #{need_name}"
      
      case need_name
      when /^order\[(\d+)\]$/
        order_id = $1.to_i
        resources[need_name] = create_mock_order(order_id)
        
      when /^inventory_\d+_\d+\.\$result$/
        resources[need_name] = create_mock_inventory_result(available: true)
        
      when /^shipping_preference\[(\d+)\]$/
        order_id = $1.to_i
        resources[need_name] = create_mock_shipping_preference
        
      else
        # Try using the spec's get callable or default
        if spec.is_a?(Hash) && spec[:get]
          begin
            args = parse_structured_name(need_name)
            resources[need_name] = spec[:get].call(args)
          rescue => e
            puts "     ⚠️  Failed to call get for #{need_name}: #{e.message}"
            resources[need_name] = spec[:default] if spec[:default]
          end
        elsif spec.is_a?(Hash) && spec[:default]
          resources[need_name] = spec[:default]
        end
      end
    end
    
    resources
  end
  
  def process_cues(cues)
    cues.each do |cue|
      puts "   🎯 Processing cue: #{cue[:action]}"
      
      if cue[:token]
        # Simulate async operation
        @active_cues[cue[:token]] = {
          action: cue[:action],
          started_at: Time.now,
          status: "$running"
        }
        
        # Simulate completion after a short delay
        Thread.new do
          sleep(0.1)  # Simulate processing time
          complete_cue(cue[:token], cue[:action])
        end
      else
        # Fire-and-forget cue
        puts "     🔥 Fire-and-forget: #{cue[:action]}"
      end
    end
  end
  
  def complete_cue(token, action)
    success = simulate_action_success(action)
    
    @active_cues[token] = {
      action: action,
      started_at: @active_cues[token][:started_at],
      finished_at: Time.now,
      status: success ? "$success" : "$failure",
      result: success ? "Action completed successfully" : "Action failed"
    }
    
    puts "     ✅ Completed cue #{token}: #{action} -> #{success ? 'SUCCESS' : 'FAILURE'}"
  end
  
  def satisfy_conditions(conditions)
    satisfaction = {}
    
    conditions.each do |condition|
      puts "   ⏳ Checking condition: #{condition}"
      
      if condition.include?("$actions[")
        # Extract token from condition like "$actions[backup_001].status >= '$complete'"
        if condition =~ /\$actions\[([^\]]+)\]/
          token = $1
          if @active_cues[token]
            satisfaction["$actions"] ||= {}
            satisfaction["$actions"][token] = @active_cues[token]
            puts "     ✅ Action status: #{token} -> #{@active_cues[token][:status]}"
          end
        end
      elsif condition.include?("$current_time")
        satisfaction["$current_time"] = Time.now
        puts "     🕐 Current time: #{Time.now}"
      else
        # Handle user-defined variables
        # For demo purposes, we'll just set some reasonable values
        if condition.include?("token_count")
          satisfaction["token_count"] = 0
        end
      end
    end
    
    satisfaction
  end
  
  def make_decision(choices)
    puts "   🤔 Decision required:"
    
    if choices.is_a?(Hash)
      # Explicit choices
      choices.each do |key, choice_info|
        description = choice_info["$description"] || choice_info[:description] || key
        puts "     #{key}: #{description}"
      end
      
      # For demo, make automatic decisions based on context
      case
      when choices.key?("retry_payment")
        decision = "retry_payment"  # Always retry payment once
      when choices.key?("continue")
        decision = "continue"
      else
        decision = choices.keys.first  # Pick first option
      end
      
    else
      # Pattern-based choice
      case choices.name
      when "Integer"
        decision = 42
      when "String"
        decision = "continue"
      else
        decision = "default"
      end
    end
    
    puts "     👉 Decision: #{decision}"
    decision
  end
  
  # Helper methods for creating mock data
  
  def create_mock_order(order_id)
    OrderData.new(
      order_id,
      [
        { id: 1, name: "Widget A", quantity: 2, price: 25.00 },
        { id: 2, name: "Widget B", quantity: 1, price: 15.00 }
      ],
      "customer_#{order_id}"
    )
  end
  
  def create_mock_inventory_result(available: true)
    if available
      InventoryResult.new(
        available: true,
        total_cost: 65.00,
        shortfall_details: nil
      )
    else
      InventoryResult.new(
        available: false,
        total_cost: nil,
        shortfall_details: { "Widget A" => { requested: 2, available: 1 } }
      )
    end
  end
  
  def create_mock_shipping_preference
    ShippingPreference.new(
      method: "express",
      address: "123 Main St, Anytown, USA",
      special_instructions: "Leave at door"
    )
  end
  
  def simulate_action_success(action)
    # Simulate different success rates for different actions
    case action
    when "check_inventory"
      rand < 0.95  # 95% success rate
    when "process_payment"
      rand < 0.85  # 85% success rate (payment can fail)
    when "arrange_shipping"
      rand < 0.98  # 98% success rate
    when "send_notification"
      rand < 0.99  # 99% success rate
    else
      rand < 0.9   # 90% default success rate
    end
  end
  
  def parse_structured_name(name)
    # Simple parser for structured names like "user[42]" or "config[database.timeout]"
    if name =~ /^([^[]+)\[([^\]]+)\](.*)$/
      base = $1
      params = $2
      suffix = $3
      
      # Try to parse parameters
      if params =~ /^(\w+)=(.+)$/
        { base: base, $1.to_sym => $2, suffix: suffix }
      elsif params =~ /^\d+$/
        { base: base, id: params.to_i, suffix: suffix }
      else
        { base: base, key: params, suffix: suffix }
      end
    else
      { base: name }
    end
  end
end

# Example usage
if __FILE__ == $0
  guide = SimpleOrderGuide.new
  guide.run_journey(12345)
end

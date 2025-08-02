# Example: Order Fulfillment Journey
# 
# This demonstrates a realistic business process using Journey Objects pattern.
# An e-commerce order goes through inventory check, payment processing, 
# shipping, and customer notification.

class OrderFulfillmentJourney
  attr_reader :order_id, :current_step, :inventory_token, :payment_token, :shipping_token
  
  def initialize(order_id)
    @order_id = order_id
    @current_step = :start
    @inventory_token = nil
    @payment_token = nil
    @shipping_token = nil
    @retry_count = 0
  end
  
  def proceed(guidance = {})
    # Handle commands first (they take precedence)
    if guidance[:command]
      return handle_command(guidance[:command])
    end
    
    case @current_step
    when :start
      start_fulfillment
    when :check_inventory
      check_inventory(guidance)
    when :await_inventory
      await_inventory_check(guidance)
    when :process_payment
      process_payment(guidance)
    when :await_payment
      await_payment_processing(guidance)
    when :handle_payment_failure
      handle_payment_failure(guidance)
    when :arrange_shipping
      arrange_shipping(guidance)
    when :await_shipping
      await_shipping_arrangement(guidance)
    when :notify_customer
      notify_customer(guidance)
    when :complete
      nil # Journey finished
    else
      raise "Unknown step: #{@current_step}"
    end
  end
  
  private
  
  def start_fulfillment
    @current_step = :check_inventory
    {
      status: :pending,
      path: "order_fulfillment[#{@order_id}]",
      needs: {
        "order[#{@order_id}]" => {
          pattern: OrderData,
          get: ->(args) { OrderRepository.find(args[:id]) },
          default: nil
        }
      },
      notes: "Starting fulfillment process for order #{@order_id}"
    }
  end
  
  def check_inventory(guidance)
    order = guidance.dig(:provide, "order[#{@order_id}]")
    return report_missing_need("order[#{@order_id}]") unless order
    
    @inventory_token = "inventory_#{@order_id}_#{Time.now.to_i}"
    @current_step = :await_inventory
    
    {
      status: :pending,
      path: "order_fulfillment[#{@order_id}]",
      cues: [{
        action: "check_inventory",
        token: @inventory_token,
        args: { order_id: @order_id, items: order.items }
      }],
      conditions: ["$actions[#{@inventory_token}].status >= '$complete'"],
      notes: "Checking inventory availability for #{order.items.count} items"
    }
  end
  
  def await_inventory_check(guidance)
    inventory_status = guidance.dig(:satisfy, "$actions", @inventory_token)
    
    unless inventory_status&.dig(:status) == "$success"
      return {
        status: :setback,
        path: "order_fulfillment[#{@order_id}]",
        problem: {
          type: "inventory_check_failed",
          message: "Inventory check did not complete successfully",
          retry_possible: true
        }
      }
    end
    
    @current_step = :process_payment
    {
      status: :pending,
      path: "order_fulfillment[#{@order_id}]",
      needs: {
        "#{@inventory_token}.$result" => {
          pattern: InventoryResult,
          get: ->(args) { InventoryService.get_result(args[:token]) },
          default: nil
        }
      },
      notes: "Inventory check completed, proceeding to payment"
    }
  end
  
  def process_payment(guidance)
    inventory_result = guidance.dig(:provide, "#{@inventory_token}.$result")
    return report_missing_need("#{@inventory_token}.$result") unless inventory_result
    
    unless inventory_result.available?
      @current_step = :complete
      return {
        status: :failure,
        path: "order_fulfillment[#{@order_id}]",
        problem: {
          type: "insufficient_inventory",
          message: "Not enough inventory to fulfill order",
          details: inventory_result.shortfall_details
        }
      }
    end
    
    @payment_token = "payment_#{@order_id}_#{Time.now.to_i}"
    @current_step = :await_payment
    
    {
      status: :pending,
      path: "order_fulfillment[#{@order_id}]",
      cues: [{
        action: "process_payment",
        token: @payment_token,
        args: { order_id: @order_id, amount: inventory_result.total_cost }
      }],
      conditions: ["$actions[#{@payment_token}].status >= '$complete'"],
      notes: "Processing payment for $#{inventory_result.total_cost}"
    }
  end
  
  def await_payment_processing(guidance)
    payment_status = guidance.dig(:satisfy, "$actions", @payment_token)
    
    case payment_status&.dig(:status)
    when "$success"
      @current_step = :arrange_shipping
      {
        status: :ready,
        path: "order_fulfillment[#{@order_id}]",
        notes: "Payment successful, proceeding to shipping"
      }
    when "$failure"
      @current_step = :handle_payment_failure
      {
        status: :ready,
        path: "order_fulfillment[#{@order_id}]",
        notes: "Payment failed, determining next steps"
      }
    else
      {
        status: :pending,
        path: "order_fulfillment[#{@order_id}]",
        conditions: ["$actions[#{@payment_token}].status >= '$complete'"],
        notes: "Still waiting for payment processing to complete"
      }
    end
  end
  
  def handle_payment_failure(guidance)
    @retry_count += 1
    
    if @retry_count >= 3
      @current_step = :complete
      return {
        status: :failure,
        path: "order_fulfillment[#{@order_id}]",
        problem: {
          type: "payment_failed_final",
          message: "Payment failed after #{@retry_count} attempts",
          retry_possible: false
        }
      }
    end
    
    {
      status: :pending,
      path: "order_fulfillment[#{@order_id}]",
      choices: {
        "retry_payment" => {
          "$description" => "Retry payment processing (attempt #{@retry_count + 1}/3)"
        },
        "cancel_order" => {
          "$description" => "Cancel the order due to payment failure"
        },
        "manual_review" => {
          "$description" => "Send to manual review for alternative payment"
        }
      },
      notes: "Payment failed, awaiting decision on next steps"
    }
  end
  
  def arrange_shipping(guidance)
    # Handle payment failure choice
    if guidance[:decision]
      case guidance[:decision]
      when "retry_payment"
        @current_step = :process_payment
        return { status: :ready, path: "order_fulfillment[#{@order_id}]" }
      when "cancel_order"
        @current_step = :complete
        return {
          status: :failure,
          path: "order_fulfillment[#{@order_id}]",
          problem: { type: "order_cancelled", message: "Order cancelled due to payment issues" }
        }
      when "manual_review"
        @current_step = :complete
        return {
          status: :progress,
          path: "order_fulfillment[#{@order_id}]",
          report: { type: "manual_review_required", message: "Order sent for manual payment review" }
        }
      end
    end
    
    @shipping_token = "shipping_#{@order_id}_#{Time.now.to_i}"
    @current_step = :await_shipping
    
    {
      status: :pending,
      path: "order_fulfillment[#{@order_id}]",
      cues: [{
        action: "arrange_shipping",
        token: @shipping_token,
        args: { order_id: @order_id }
      }],
      needs: {
        "shipping_preference[#{@order_id}]" => {
          pattern: ShippingPreference,
          get: ->(args) { CustomerService.get_shipping_preference(args[:order_id]) },
          default: ShippingPreference.new(method: "standard")
        }
      },
      conditions: ["$actions[#{@shipping_token}].status >= '$complete'"],
      notes: "Arranging shipping for the order"
    }
  end
  
  def await_shipping_arrangement(guidance)
    shipping_status = guidance.dig(:satisfy, "$actions", @shipping_token)
    shipping_pref = guidance.dig(:provide, "shipping_preference[#{@order_id}]")
    
    unless shipping_status&.dig(:status) == "$success"
      return {
        status: :setback,
        path: "order_fulfillment[#{@order_id}]",
        problem: {
          type: "shipping_arrangement_failed",
          message: "Could not arrange shipping",
          retry_possible: true
        }
      }
    end
    
    @current_step = :notify_customer
    {
      status: :ready,
      path: "order_fulfillment[#{@order_id}]",
      notes: "Shipping arranged with #{shipping_pref&.method || 'standard'} delivery"
    }
  end
  
  def notify_customer(guidance)
    @current_step = :complete
    
    {
      status: :pending,
      path: "order_fulfillment[#{@order_id}]",
      cues: [{
        action: "send_notification",
        args: {
          order_id: @order_id,
          type: "fulfillment_complete",
          tracking_info: true
        }
      }],
      notes: "Order fulfillment complete, notifying customer"
    }
  end
  
  def handle_command(command)
    case command
    when "$snapshot"
      {
        status: (@current_step == :complete ? :ready : :pending),
        path: "order_fulfillment[#{@order_id}]",
        command_result: {
          "$snapshot" => true,
          "snapshot" => {
            order_id: @order_id,
            current_step: @current_step,
            inventory_token: @inventory_token,
            payment_token: @payment_token,
            shipping_token: @shipping_token,
            retry_count: @retry_count
          }
        }
      }
    when "$cleanup"
      # Clean up any resources
      {
        status: (@current_step == :complete ? :ready : :pending),
        path: "order_fulfillment[#{@order_id}]",
        command_result: {
          "$cleanup" => true,
          "cleaned_resources" => ["database_connections", "temp_files"]
        }
      }
    else
      raise "Unknown command: #{command}"
    end
  end
  
  def report_missing_need(need_name)
    {
      status: :setback,
      path: "order_fulfillment[#{@order_id}]",
      problem: {
        type: "missing_required_resource",
        message: "Required resource '#{need_name}' was not provided",
        retry_possible: true
      }
    }
  end
end

# Supporting classes (would be defined elsewhere in a real application)
class OrderData
  attr_reader :id, :items, :customer_id
  
  def initialize(id, items, customer_id)
    @id = id
    @items = items
    @customer_id = customer_id
  end
end

class InventoryResult
  attr_reader :available, :total_cost, :shortfall_details
  
  def initialize(available:, total_cost: nil, shortfall_details: nil)
    @available = available
    @total_cost = total_cost
    @shortfall_details = shortfall_details
  end
  
  def available?
    @available
  end
end

class ShippingPreference
  attr_reader :method, :address, :special_instructions
  
  def initialize(method:, address: nil, special_instructions: nil)
    @method = method
    @address = address
    @special_instructions = special_instructions
  end
end

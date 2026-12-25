# Stands in for a print shop's API. A job is done once the turnaround time has passed.
# A job sent again with the idempotency key of an earlier one answers with that job.
# A subclass is another shop: it keeps its own jobs and has its own outages.
class PrintVendor
  class Error < StandardError; end
  class Unavailable < Error; end
  class Rejected < Error; end

  PAGES_PER_SHEET = 4

  def self.table_name_prefix
    "print_vendor_"
  end

  class Job < ApplicationRecord
  end

  def self.jobs
    Job.where(vendor: name)
  end

  class << self
    def submit(order_reference:, items:, idempotency_key: nil)
      check_availability
      raise Rejected, "Page counts must be multiples of #{self::PAGES_PER_SHEET}" unless items.all? { |item| printable?(item) }

      earlier = idempotency_key && find_job(idempotency_key)
      return earlier if earlier

      jobs.create!(
        reference: "pj_#{SecureRandom.hex(6)}", order_reference: order_reference, idempotency_key: idempotency_key
      ).reference
    end

    def find_job(idempotency_key)
      jobs.find_by(idempotency_key: idempotency_key)&.reference
    end

    def status(job_id)
      check_availability
      job = jobs.find_by!(reference: job_id)
      return :rejected if job.rejected?

      progress(Time.current - job.created_at)
    end

    def reject(job_id)
      jobs.find_by!(reference: job_id).update!(rejected: true)
    end

    def simulate_outage(calls: 1)
      SimulatedOutage.start(name.underscore, calls: calls)
    end

    def turnaround
      Rails.configuration.x.print_vendor.turnaround
    end

    private

    def check_availability
      raise Unavailable, "The print vendor is not responding" if SimulatedOutage.strikes?(name.underscore)
    end

    def printable?(item)
      (item.fetch(:page_count) % self::PAGES_PER_SHEET).zero?
    end

    def progress(elapsed)
      if elapsed >= turnaround then :done
      elsif elapsed >= turnaround / 2 then :printing
      else :queued
      end
    end
  end
end

module Jobs
  def work_off_due_jobs
    nil while perform_enqueued_jobs(at: Time.current).positive?
  end
end

RSpec.configure { |config| config.include Jobs }

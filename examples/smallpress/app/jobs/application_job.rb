class ApplicationJob < ActiveJob::Base
  retry_on StandardError, attempts: 5, wait: :polynomially_longer
end

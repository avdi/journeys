module Smallpress::Journeying
  extend ActiveSupport::Concern

  included do
    include Journeys::Journey

    need(:now) { Time.current }
    companion(:orders, queries: %i[find]) { Order }

    charter
  end
end

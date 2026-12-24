# frozen_string_literal: true

require "securerandom"

module Journeys
  module Journey
    # Mints the instance of a fresh ask (ADR-0038): a random v4 UUID, whose
    # 122 random bits make a collision negligible without any persisted state,
    # so no retry, resume or other process is handed an instance an earlier
    # ask had. It derives from nothing, the name included. Its hyphens keep it
    # from being all digits, which the address grammar reserves for Integers.
    class UuidMinter
      # :reek:UtilityFunction — a random instance needs nothing from the name or the minter.
      def mint(_name) = SecureRandom.uuid
    end
  end
end

# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      class ImplicitWorld < Base
        # The cop's configuration, read once: the journey modules and
        # superclasses, the telltales of every category and the held
        # allowances. Every list adds to the built-in one. A configuration
        # the cop cannot read raises, naming the entry to fix.
        class Settings
          CATEGORIES =
            %w[Randomness Time Environment Files Network Globals Sql].freeze

          # The framework's own modules: a class including `Journey` or
          # `Journeys::Durable` directly is a journey. An application names
          # the modules its journeys include in `JourneyModules`.
          DEFAULT_JOURNEY_MODULES = %w[Journey Durable].freeze

          DEFAULT_TELLTALES = {
            "Randomness" => ["rand", "srand", "Kernel.rand", "Kernel.srand",
                             "Random", "SecureRandom", "Digest::UUID.uuid_v4",
                             ".sample", ".shuffle", ".shuffle!"],
            "Time" => ["Time.now", "Time.current", "Time.zone.now",
                       "Date.today", "Date.current", "Date.yesterday",
                       "Date.tomorrow", "DateTime.now", "DateTime.current",
                       "Process.clock_gettime", "sleep", "Kernel.sleep",
                       "Timeout.timeout", "Journeys.clock", "Journeys.now",
                       ".ago()", ".from_now()", ".since()", ".until()"],
            "Environment" => ["ENV", "Rails.env", "Rails.application",
                              "Rails.configuration", "Rails.cache",
                              "Rails.root", "Dir.pwd", "Process.pid",
                              "Socket.gethostname", "$stdin", "gets"],
            "Files" => ["File.read", "File.write", "File.exist?", "File.open",
                        "File.readlines", "File.foreach", "Dir.glob", "Dir[]",
                        "IO.popen", "IO.read", "Open3", "system",
                        "Kernel.system", "``"],
            "Network" => ["Net::HTTP", "URI.open", "TCPSocket", "UDPSocket"],
            "Globals" => ["Thread.current", "Fiber[]", "Fiber[]="],
            "Sql" => ["RANDOM"]
          }.freeze

          CONSTANT_NAME = /\A[A-Z]\w*\z/

          ERRORS = {
            unknown_category:
              "Journey/ImplicitWorld: unknown category `%<key>s` in %<list>s.",
            not_a_constant:
              "Journey/ImplicitWorld: `%<entry>s` in %<key>s is not a " \
              "constant name.",
            not_a_row_stamp:
              "Journey/ImplicitWorld: RowStamps entry `%<entry>s` must be " \
              "written `.method`, a method called on any receiver."
          }.freeze

          attr_reader :journey_modules, :journey_superclasses, :telltales, :allowances

          def initialize(cop_config)
            @cop_config = cop_config
            @journey_modules =
              constant_names("JourneyModules", DEFAULT_JOURNEY_MODULES)
            @journey_superclasses = constant_names("JourneySuperclasses", [])
            @telltales = CATEGORIES.flat_map { telltales_of(_1) } + row_stamps
            @allowances = Held::Allowances.new(@cop_config["Held"], cop_name: "Journey/ImplicitWorld",
                                                                    categories: CATEGORIES)
          end

          private

          def constant_names(key, defaults)
            names = defaults | Array(@cop_config[key])
            stray = names.find { !CONSTANT_NAME.match?(_1.to_s) } and
              refuse(:not_a_constant, entry: stray, key:)
            names
          end

          def telltales_of(category)
            added = Array(added_telltales[category])
            (DEFAULT_TELLTALES.fetch(category) | added)
              .map { Telltale.parse(_1, category) }
          end

          def added_telltales = @added_telltales ||= by_category("Telltales")

          def row_stamps
            (Telltale::RowStamp::BUILT_IN | Array(@cop_config["RowStamps"])).map do |entry|
              Telltale::RowStamp.read(entry, "Time") or
                refuse(:not_a_row_stamp, entry:)
            end
          end

          def by_category(key)
            lists = @cop_config[key].to_h
            unknown = (lists.keys - CATEGORIES).first and
              refuse(:unknown_category, key: unknown, list: key)
            lists
          end

          def refuse(kind, **facts) = raise Held::Unreadable, ERRORS[kind] % facts
        end
      end
    end
  end
end

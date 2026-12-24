# frozen_string_literal: true

module Journeys
  module Journey
    # The guide registry and the rules for engaging one (ADR-0015).
    #
    # A guide is crosscutting behavior that *changes flow*, as against a
    # listener, which only describes: a journey wrapping another journey, built
    # from a **maker** rather than a built child, because re-creation is what a
    # modifier like `retries:` is usually for.
    #
    # A keyword the driving verbs do not claim for themselves is a **guide
    # lookup**, and its value is splatted into the guide's construction — which
    # is what lets `retries: 3` and
    # `retries: { times: 3, wait: 300, backoff: :exponential }` be the same
    # feature read at two levels of detail. Holding the registry and the rules
    # for reading a value into a constructor in one place is what keeps that
    # open-ended keyword space safe to grow.
    module Guides
      class << self
        def registry = @registry ||= {}

        # A class is the ordinary registration and gets the splat rules below; a
        # block is the escape hatch for a guide that wants to read its value
        # itself.
        # :reek:ControlParameter — the two registration forms are the point.
        def register(name, klass = nil, &block)
          registry[name.to_sym] = block || ->(make_child, value) { engage(klass, make_child, value) }
        end

        # Peels the guides a call site engaged out of the keywords bound for the
        # child's constructor, resolving each against its value. A keyword that
        # names no guide is left alone, which is how an ordinary constructor
        # keyword gets through.
        def peel(kwargs, target)
          engaged = kwargs.filter_map {|name, _value|
            found = maker(name)
            [name, found] if found
          }
          return [[], kwargs] if engaged.empty?

          wrapped = engaged.map {|name, found|
            reject_collision(name, target)
            value = kwargs[name]
            ->(make_child) { found.call(make_child, value) }
          }
          [wrapped, kwargs.except(*engaged.map(&:first))]
        end

        # What would wrap a child under this keyword, or nothing if the keyword
        # names no guide — which is how an ordinary constructor keyword
        # survives. The registry first, then the framework's own naming
        # convention, so what this framework ships is reachable with nothing
        # registered at all while an application still gets a registry for names
        # that are not constants.
        def maker(name)
          registered = registry[name]
          return registered if registered

          klass = Journey.by_name(name, :Guide)
          ->(make_child, value) { engage(klass, make_child, value) } if klass
        end

        # How a call site's value reaches a guide's constructor. A guide class
        # may own the coercion by answering `journey_guide_options` — the
        # project's conversion-function pattern, which is what lets `retries: 3`
        # mean `times: 3` without this layer guessing. Failing that: a Hash
        # splats as keywords, an Array as positional arguments, anything else is
        # one argument.
        # :reek:ManualDispatch — the optional hook is precisely what is being asked.
        def engage(klass, make_child, value)
          return klass.new(make_child, **klass.journey_guide_options(value)) if
            klass.respond_to?(:journey_guide_options)
          return klass.new(make_child, **value) if value.is_a?(Hash)
          return klass.new(make_child, *value) if value.is_a?(Array)

          klass.new(make_child, value)
        end

        private

        # A guide keyword shadows a constructor keyword of the same name in the
        # class form, which is the open-ended version of a cost ADR-0013 already
        # accepted for the outfit's closed set. Making it an error rather than a
        # silent theft is what keeps the set safe to grow. A `**rest`
        # constructor cannot be protected this way and is the documented blind
        # spot.
        def reject_collision(name, target)
          return unless target.is_a?(Class)
          return unless target.instance_method(:initialize).parameters
            .any? {|kind, param| param == name && KEYWORD_PARAMETERS.include?(kind) }

          raise ArgumentError,
                "guide #{name.inspect} shadows a constructor keyword of #{target} — build the " \
                "child yourself and excurse it, so the keyword reaches the constructor"
        end
      end
    end
  end
end

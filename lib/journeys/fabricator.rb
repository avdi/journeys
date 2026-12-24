# frozen_string_literal: true

module Journeys
  module Journey
    # The methods a declaration authors on the declaring class (ADR-0025), and the
    # one rule they all answer to: **generation never clobbers a method somebody
    # wrote.** A silent skip would hide the bug of a hand-written method
    # shadowing what the author expected to be generated, so every collision
    # raises at declaration time, naming the macro that refused and the form that
    # is still open to the author.
    #
    # It holds the class it writes to, which is what turns six near-identical
    # guards into one question asked six times with six different diagnoses. The
    # macros in `Journey::ClassMethods` keep what only they can do — parse a
    # declaration's arguments — and hand the authoring here.
    class Fabricator
      def initialize(klass:) = @klass = klass

      # Whether the class already answers this name, however it was declared:
      # a generated method may not take a name any visibility already holds.
      # :reek:FeatureEnvy — asking the class what it already answers is the job.
      def defines?(name)
        klass = @klass
        klass.method_defined?(name) ||
          klass.private_method_defined?(name) ||
          klass.protected_method_defined?(name)
      end

      # The block form captures a body, so it names exactly one stage — two names
      # over one block would leave the second silently sharing the first's
      # implementation, which is not a declaration anybody means to make.
      # :reek:FeatureEnvy — the guard weighs the macro's `names` argument.
      def stage_body(names, macro: :stage, &body)
        raise ArgumentError, "a stage block declares exactly one name, not #{names.inspect}" unless
          names.one?

        raw_body(names.first, macro, &body)
      end

      # `excursion def name!(…)` wrote the raw body already; the block form
      # authors it, so the raw form is directly callable — which is what a unit
      # spec wants — in either spelling.
      def raw_body(name, macro, &)
        refuse_collision(name, "#{macro} refuses to clobber it")
        conceal(name, &)
        name
      end

      # Layer 2 (ADR-0002): every name newly registered by `stage`/`diversion`
      # (including one composed with `excursion`, which routes through this same
      # registration) gets at_<name>?/past_<name>? sugar over the parameterized
      # predicates. System stages (:embark/:arrive) never pass through
      # here — they're baked into #itinerary directly, not registered — so they
      # get no generated forms; the parameterized predicates already cover them.
      def stage_predicates(name)
        at_name = :"at_#{name}?"
        past_name = :"past_#{name}?"
        refusal = "stage/diversion predicate generation refuses to clobber it"
        refuse_collision(at_name, refusal)
        refuse_collision(past_name, refusal)
        @klass.class_eval do
          define_method(at_name) { at?(name) }
          define_method(past_name) { past?(name) }
          public at_name, past_name
        end
      end

      # The mediated entry point is the declared name itself. Private, because a
      # stage body calls it on `self` and nothing outside should reach past the
      # seam except through the deliberate bypass the bang method is.
      def enactment_entry_point(key)
        refuse_collision(key, "enact refuses to clobber it")
        conceal(key) {|*args, **kwargs| enact(key, *args, **kwargs) }
      end

      # A transact's mediated entry point: the declared name, answering what
      # the effect answered or what the ledger recorded for it (ADR-0041).
      def transact_entry_point(key)
        refuse_collision(key, "transact refuses to clobber it")
        conceal(key) {|*args, **kwargs| transact(key, *args, **kwargs) }
      end

      # The mediated entry point a declared receive generates: claim what the
      # declaration named — parking if it has not arrived — then run the raw
      # handler over it, so a body never even starts on mail that does not match.
      def receive_wrapper(key)
        refuse_collision(key, "enact refuses to clobber it")
        @klass.define_method(key) do
          entry = journey_declarations.receive_declaration(key)
          mail = receive(matching: entry.matching)
          handler = entry.handler
          handler ? instance_exec(mail, &handler) : __send__(:"#{key}!", mail)
        end
      end

      # A declaration does not look like a definition, so clobbering a
      # hand-written method here would be the least visible surprise of the lot
      # (ADR-0007). Nothing legitimate is lost: the default rung is fixed at
      # `key!`, so a bare `key` is never consulted as one.
      def need_accessor(key)
        refuse_collision(key, "need refuses to clobber it — the default form is #{key}!")
        conceal(key) { need(key) }
      end

      # A companion's reader (ADR-0037) and, for an optional one, its `name?`.
      # Both names are checked before either is authored, so a refusal leaves
      # nothing behind. The predicate asks the reader, which may run the
      # companion's block: whether there is one is a question only the answer
      # settles.
      # :reek:ControlParameter — `optional:` decides whether a predicate exists.
      # :reek:NilCheck — an optional companion that resolved to nothing is nil.
      def companion_readers(key, optional:)
        predicate = :"#{key}?"
        authored = optional ? [key, predicate] : [key]
        authored.each {|name| refuse_collision(name, "companion refuses to clobber it") }
        conceal(key) { journey_companion(key) }
        conceal(predicate) { journey_companion_present?(key) } if optional
      end

      # `excursion` authors a name again, so it must not silently clobber one
      # somebody wrote. Private, like every other generated entry point — a stage
      # body calls it on `self`, and the way in from outside is the bang.
      def excursion_driver(key)
        refuse_collision(key, "excursion refuses to clobber it — the body form is #{key}!")
        conceal(key) {|*args, **kwargs| journey_drive_excursion(key, args, kwargs) }
      end

      # Names an anonymous class on the class that declared it, so telemetry, a
      # backtrace, and a stored type all have a real constant to read. A class
      # that already has a name is left exactly as it is.
      def name_child_class(name, klass)
        return klass if klass.name

        @klass.const_set(Journey.constant_name(name), klass)
      end

      private

      def refuse_collision(name, refusal)
        return unless defines?(name)

        raise StageError, "#{name} already defined on #{@klass}; #{refusal}"
      end

      def conceal(name, &body)
        @klass.class_eval do
          define_method(name, &body)
          private name
        end
        name
      end
    end
  end
end

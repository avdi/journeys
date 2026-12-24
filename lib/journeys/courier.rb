# frozen_string_literal: true

module Journeys
  module Journey
    # The Outfit's mail component (ADR-0019) — the figure the travel metaphor was
    # waiting for: the one who carries letters between travelers, knows the
    # routes the travelers don't, and holds mail for a traveler who hasn't come
    # to the counter yet. It mints handles, accepts posted mail, holds what
    # nobody has claimed, and hands over what matches.
    #
    # **One courier per tree, as a scope.** It sits beside the listener list on
    # the scopes side of "choices fix at derivation, scopes are shared" (ADR-0013),
    # because mail between a parent and its detached children only works if their
    # outfits reach the same courier, and undelivered mail is live state. That
    # makes replacing it at a derivation meaningful rather than routine: it draws
    # a **postal boundary**, a subtree whose mail cannot reach outside and cannot
    # be reached.
    #
    # This one is plain and in-memory, and the null kit carries it rather than a
    # null object: a null courier would make `post` a silent drop, and a silent
    # drop is the one behavior no courier is allowed.
    #
    # **What is not here is the point.** The freight rule, the transactional
    # claim, the park, and the events live in the framework's own chokepoints, so
    # a degenerate courier cannot relax a rule by being lazily written (ADR-0019).
    # What a courier owes is delivery: hold mail, hand over what matches, and
    # keep the deputy chain.
    #
    # :reek:TooManyInstanceVariables — one per thing a counter holds: queues,
    # provisional claims, the deputy chain, and closed handles.
    class Courier
      # What was claimed, and from whose queue — the queue because returning a
      # claim on a snag must put it back where a re-entered stage will find
      # it, and the matcher because the `:mail_received` event names the
      # appetite the mail answered.
      Claim = Data.define(:mail, :queue, :matching)

      NO_MAIL = Object.new.freeze

      def initialize
        @handles = {}.compare_by_identity
        @queues = Hash.new {|queues, handle| queues[handle] = [] }
        @staged = Hash.new {|staged, handle| staged[handle] = [] }
        @principals = {}
        @closed = []
      end

      # :reek:FeatureEnvy — a handle is named after the journey it names.
      def handle_for(journey)
        @handles[journey] ||= Handle.new(Journey.class_label(journey.class))
      end

      # Accepts for delivery. Never blocks and never raises on the state of the
      # recipient (ADR-0019): a `post` that could raise on a full queue or a dead
      # journey would couple the sender to topology it cannot see and was never
      # handed — the sender holds a handle, not a promise. Mail for a closed
      # handle is held as unclaimed rather than dropped, and the chokepoint says
      # so through `:mail_unclaimed`.
      def post(mail, to:)
        @queues[to] << mail
        nil
      end

      # Hands over the first matching piece, or `NO_MAIL`. The claim is
      # **provisional**: it is staged against the claiming handle until the stage
      # that made it commits (ADR-0019), which is what keeps a stage that receives
      # and then snags from consuming mail its retry would wait forever for.
      # :reek:NilCheck — nothing found and mail that *is* nil are different
      # answers, and only the first is NO_MAIL.
      def claim(matching:, by:)
        found = queues_for(by).lazy.filter_map {|handle| take(handle, matching) }.first
        return NO_MAIL if found.nil?

        @staged[by] << found.with(matching:)
        found.mail
      end

      # The peek: would a claim succeed? Asking is never taking (ADR-0020), so this
      # reads the queues and leaves them exactly as they were.
      def mail?(matching:, by:)
        queues_for(by).any? {|handle| @queues[handle].any?(matching) }
      end

      # Settles this step's provisional claims: committed with the stage, or
      # returned to the *front* of the queue they came from on every other
      # outcome — a snag, a failure, and a wait, which is the one where
      # nothing went wrong (ADR-0019).
      # :reek:BooleanParameter :reek:ControlParameter — `committed:` is the
      # outcome, and settling is the one operation with two directions.
      def settle(by:, committed:)
        staged = @staged.delete(by) || []
        staged.reverse_each {|claim| @queues[claim.queue].unshift(claim.mail) } unless committed
        staged
      end

      # Bookkeeping for the stack-delegation rule (ADR-0019): while a parent is
      # blocked driving a child, the child checks the parent's mail, because it
      # is doing the parent's work in its stead. Kept here, keyed by handles,
      # rather than read off the ambient journey stack — a courier answers
      # delivery questions for many concurrent chains at once, and a handle-keyed
      # chain is plain shared data any delivery scheme can hold.
      def deputize(deputy, principal:)
        (@principals[deputy] ||= []) << principal
        nil
      end

      def relieve(deputy)
        chain = @principals[deputy]
        chain&.pop
        @principals.delete(deputy) if chain && chain.empty?
        nil
      end

      # The journey is over. Its handle stops being a delivery target, and
      # whatever is still held for it is unclaimed — held and announced by the
      # chokepoint that closes it, never silently dropped (ADR-0019).
      def close(handle)
        @closed << handle unless closed?(handle)
        @staged.delete(handle)
        @queues[handle]
      end

      def closed?(handle) = @closed.include?(handle)

      def held_for(handle) = @queues[handle].dup

      private

      # Own mail first, then each ancestor's, nearest-first (ADR-0019): mail
      # addressed to you by name beats mail you are merely covering.
      def queues_for(handle) = [handle] + (@principals[handle] || []).reverse

      # :reek:FeatureEnvy — taking from a queue is inherently about the queue.
      def take(handle, matching)
        queue = @queues[handle]
        index = queue.index {|mail| matching === mail }
        return nil unless index

        Claim.new(mail: queue.delete_at(index), queue: handle, matching: nil)
      end
    end
  end
end

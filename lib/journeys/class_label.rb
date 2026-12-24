# frozen_string_literal: true

module Journeys
  module Journey
    MEMORY_ADDRESS = /0x\h+/
    ORIGIN = :@journey_class_origin
    private_constant :MEMORY_ADDRESS, :ORIGIN

    # How a class says what it is in an exception message, a telemetry payload,
    # or a handle.
    #
    # `Class#to_s` on an anonymous class *is* its memory address, so `name ||
    # to_s` saves nothing: an error tracker groups by message, and a fresh
    # address per instance opens a fresh issue for every occurrence of one
    # fault — so "is this happening a lot?" becomes unanswerable exactly when
    # it starts happening a lot. The address is also a pointer travelling to a
    # third party.
    #
    # An anonymous class answers with the nearest named thing in its ancestry
    # and the site it was written at instead: the same two strings in every
    # process, and both of them say something.
    #
    # `name` first, because `to_s` never consults a `def self.name` override,
    # and for a spec probe or a generated excursion child that override is the
    # whole of its identity.
    #
    # A label is for a message, a payload or a handle. It is never a key: a
    # resume key, a stored type and a `wake_key` all have to be *resolvable* in
    # the process that reads them back, which is a stronger demand than being
    # stable to read — `def self.name = "Probe"` satisfies this label and
    # `constantize`s to nothing. Those sites keep `.name` on purpose
    # (`ActiveJobLaunchStrategy`, `JourneyJob`, `Sweep`).
    def self.class_label(klass) = stable_name(klass) || anonymous_class_label(klass)

    # The needs `klass` declares (ADR-0005), by name: none for anything that
    # is no journey class.
    def self.declared_needs(klass) = klass.is_a?(Module) && klass < self ? klass.journey_needs : {}

    # A name Ruby derived from an enclosing anonymous class quotes that class's
    # address — ActiveRecord's generated attribute and association modules are
    # named this way on an anonymous model subclass — so having a name is not
    # the same as having a stable one.
    def self.stable_name(mod)
      name = mod.name
      name if name.is_a?(String) && !name.match?(MEMORY_ADDRESS)
    end

    # Where a runtime-built journey class was written. Ruby gives a `Class` no
    # source location of its own, so the constructor that builds an unnamed one
    # records the block it was handed. It rides on the class as a class-level
    # ivar, which a subclass does not inherit — so a subclass of an unnamed
    # journey says only which family it belongs to rather than claiming a site
    # somebody else's body was written at.
    def self.record_class_origin(klass, source_location)
      klass.instance_variable_set(ORIGIN, source_label(source_location))
      klass
    end

    # Frozen, because a `Handle` carries this label inside mail and the postbox
    # refuses freight that is not `Ractor.shareable?` (ADR-0019).
    private_class_method def self.anonymous_class_label(klass)
      ["anonymous #{named_ancestor(klass)}", klass.instance_variable_get(ORIGIN)]
        .compact.join("@").freeze
    end

    # A source location as a message or telemetry attribute says it: the file's
    # basename rather than its whole path, because this is a grouping key, and
    # an absolute path files a developer's box apart from the container running
    # the same line of code — and discloses a deploy layout to a third party
    # while it is at it.
    def self.source_label(source_location)
      file, line = source_location
      "#{File.basename(file)}:#{line}".freeze if file
    end

    # Every Class has `Object` in its ancestry; the fallback is for an anonymous
    # Module, whose ancestry is only itself.
    private_class_method def self.named_ancestor(klass)
      klass.ancestors.lazy.filter_map { stable_name(_1) }.first || klass.class.name
    end

    # The last namespace segment of a class/module name or label — hand-rolled
    # for the reason `constant_name` is (ADR-0023): framework code on the far
    # side of the boundary does not reach for Rails to parse a name.
    def self.demodulize(name) = name.to_s.split("::").last

    # A CamelCase name or label as `snake_case`, the other hand-rolled half of
    # the same naming vocabulary — the same substitution ActiveSupport's
    # `String#underscore` makes, kept here because this is the one place in
    # the framework that needs it.
    def self.underscore(name)
      name.to_s
        .gsub(/([A-Z\d]+)([A-Z][a-z])/, '\1_\2')
        .gsub(/([a-z\d])([A-Z])/, '\1_\2')
        .tr("-", "_")
        .downcase
    end
  end
end

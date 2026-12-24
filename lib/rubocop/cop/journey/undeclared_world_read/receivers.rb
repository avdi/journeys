# frozen_string_literal: true

module RuboCop
  module Cop
    module Journey
      class UndeclaredWorldRead < Base
        # Decides which calls read the world: a read verb sent to a companion
        # or a record. The cop's class doc states the receivers and why.
        class Receivers
          extend NodePattern::Macros

          COLLABORATOR_SUFFIX = /_(repository|store|adapter|policy)\z/
          MAKER = /_maker\z/
          RELATION_BUILDERS = %i[where order reorder joins left_joins includes preload eager_load
                                 not limit offset group having distinct select merge unscope all
                                 unscoped readonly lock].freeze

          def_node_matcher :companion_declaration, "(send nil? :companion (sym $_) ...)"
          def_node_matcher :made_collaborator?, "(send (send nil? #maker?) :call ...)"

          def initialize(settings)
            @record_verbs = settings.record_verbs
            @companion_verbs = settings.companion_verbs
            @not_records = settings.not_records
            @declared = {}.compare_by_identity
          end

          # `:companion`, `:record`, or nil when the call reads nothing.
          def read_kind(node, owner)
            return unless node.call_type?

            receiver = node.receiver
            verb = node.method_name.to_s
            if @companion_verbs.include?(verb) && companion?(receiver, owner) then :companion
            elsif @record_verbs.include?(verb) && relation?(receiver) then :record
            end
          end

          # Whether a call further along the chain is itself a read, so that
          # a chain is reported once, at its outermost read.
          def read_by_outer_call?(node, owner)
            outer = node.parent
            outer&.call_type? && outer.receiver.equal?(node) &&
              (read_kind(outer, owner) || read_by_outer_call?(outer, owner))
          end

          private

          def maker?(name) = MAKER.match?(name)

          def companion?(receiver, owner)
            return false unless receiver&.call_type?

            made_collaborator?(receiver) || (bare_name?(receiver) && collaborator?(
              receiver.method_name, owner
            ))
          end

          # :reek:NilCheck — a bare name is a call written without a receiver.
          def bare_name?(call) = call.receiver.nil? && !call.arguments?

          def collaborator?(name, owner)
            COLLABORATOR_SUFFIX.match?(name) || declared_companions(owner).include?(name)
          end

          def declared_companions(owner)
            @declared[owner] ||= owner.each_descendant(:send).filter_map { companion_declaration(_1) }
          end

          # A record class, or a relation narrowed from one.
          def relation?(node)
            return record?(node) if node&.const_type?

            node&.call_type? && RELATION_BUILDERS.include?(node.method_name) && relation?(node.receiver)
          end

          # :reek:FeatureEnvy — a record is decided by its constant's name.
          def record?(const)
            const.short_name.to_s.match?(/[a-z]/) && @not_records.none?(const.const_name)
          end
        end
      end
    end
  end
end

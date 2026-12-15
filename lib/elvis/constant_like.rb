# frozen_string_literal: true

module Elvis
  module ConstantLike
    def self.included(mod)
      mod.extend ClassMethods
    end

    def self.extended(mod)
      mod.extend ClassMethods
    end

    module ClassMethods
      const_set("BUILTIN_IDS", []) unless const_defined?("BUILTIN_IDS")

      def find_or_create_by!(attributes, &)
        res = find_by(id: attributes[:id])

        return res if res.present?

        res = create!(attributes, &)
        const_set("MUST_RESET_PK_SEQUENCE", true) unless const_defined?("MUST_RESET_PK_SEQUENCE")
        res
      end

      def reset_pk_sequence
        return unless const_defined?("MUST_RESET_PK_SEQUENCE")

        ActiveRecord::Base.connection.reset_pk_sequence!(table_name)
        remove_const("MUST_RESET_PK_SEQUENCE")
      end

      def self.extended(mod)
        mod.include InstanceMethods
      end
    end

    module InstanceMethods
      # rubocop:disable Naming/PredicateMethod -- serialized verbatim as the JSON key "built_in"
      # via `as_json(methods: [:built_in])` on ActivityApplicationStatus (in
      # activity_application_parameters_controller.rb) and read as `props.original.built_in` by
      # frontend/components/parameters/ActivityApplications/ApplicationStatusTable.jsx. Also
      # shadowed on including models that have a real `built_in` DB column (PaymentMethod,
      # PaymentStatus, DuePaymentStatus), where Rails' own column-backed `built_in`/`built_in?`
      # accessors already take precedence -- renaming the mixin alone would be inconsistent with
      # those, and renaming everywhere would require a paired frontend change.
      def built_in
        self.class::BUILTIN_IDS.include?(id)
      end
      # rubocop:enable Naming/PredicateMethod
    end
  end
end

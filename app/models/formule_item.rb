# frozen_string_literal: true

class FormuleItem < ApplicationRecord
  belongs_to :formule
  belongs_to :item, polymorphic: true

  validates :item_type, inclusion: { in: %w[ActivityRef ActivityRefKind] }

  def self.class_name_gender
    :M
  end

  # rubocop:disable Naming/PredicatePrefix, Naming/PredicateMethod -- serialized verbatim as the
  # JSON key "is_for_kind" via `as_json(methods: %i[is_for_kind])` in formules_controller.rb and
  # read as `i.is_for_kind` by frontend/components/formules/EditFormule.jsx; renaming would
  # require a paired frontend change out of scope for this mechanical batch.
  def is_for_kind
    item_type == ActivityRefKind.name
  end
  # rubocop:enable Naming/PredicatePrefix, Naming/PredicateMethod
end

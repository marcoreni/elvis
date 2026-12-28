# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the dead short-password check in RegistrationsController#validate_user_fields
# (app/controllers/registrations_controller.rb) -- see docs/KnownIssues.md history (entry removed by
# the commit that fixed this). `request.fullpath == "/u"` can never distinguish flows: every signup,
# whatever the caller, POSTs to the same "/u" route (`devise_for :users, path: "u"` mounts
# registrations#create there and nowhere else), so the real signal for "skip the password
# requirement" is the `has_mdp` flag the admin/parent-initiated flow
# (activityApplications/Wizard.jsx) sends, not the request path.
RSpec.describe RegistrationsController, type: :controller do
  describe "#validate_user_fields" do
    def build_record(password:)
      User.new(
        first_name: "Jane",
        last_name: "Doe",
        email: "jane.doe.#{SecureRandom.hex(4)}@example.com",
        password: password,
        birthday: Date.new(2000, 1, 1),
        sex: "F"
      )
    end

    it "rejects a too-short password on the normal (has_mdp false) path, via its own :base message" do
      record = build_record(password: "short1")

      validated = controller.send(:validate_user_fields, record, false)

      expect(validated).to be false
      expect(record.errors[:base]).to include(I18n.t("views.registrations.create.errors.missing_fields"))
    end

    it "rejects a blank password on the normal (has_mdp false) path" do
      record = build_record(password: "")

      validated = controller.send(:validate_user_fields, record, false)

      expect(validated).to be false
      expect(record.errors[:base]).to include(I18n.t("views.registrations.create.errors.missing_fields"))
    end

    it "does not reject a short/blank password when has_mdp is true (admin/parent-created flows)" do
      record = build_record(password: "short1")

      validated = controller.send(:validate_user_fields, record, true)

      # Not rejected by this custom check -- the :base message must not be added.
      expect(record.errors[:base]).to be_empty

      # It may still be rejected separately by Devise's own model-level :validatable password
      # length validation (config.password_length = 8..128) once `record.valid?`/`record.save`
      # runs -- that's a different, independent gate from the one under test here.
      record.valid?
      expect(record.errors[:password]).to be_present
      expect(validated).to be true
    end
  end
end

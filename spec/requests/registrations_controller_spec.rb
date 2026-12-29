# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the `ActiveModel::Errors#<<` -> `#add` deprecation fix in
# RegistrationsController#validate_user_fields (app/controllers/registrations_controller.rb).
# `errors.add(:base, message)` must behave the same as the old `errors[:base] << message`: the
# message ends up under :base and signup is rejected with the existing JSON error shape.
RSpec.describe "User registration", type: :request do
  include Devise::Test::IntegrationHelpers

  describe "POST /u" do
    it "rejects a signup missing a required field, with the message reported under :base" do
      # has_mdp: true now requires an authenticated caller (see
      # registrations_has_mdp_coercion_spec.rb) -- sign in so this test still exercises the
      # validate_user_fields/:base-error path it's named for, not the newer 401 boundary.
      sign_in FactoryBot.create(:user, email: "registrations-spec-caller@example.com", is_admin: true)

      # as: :json, matching how the real app sends this request (frontend/tools/api.ts
      # always POSTs Content-Type: application/json) -- a plain params: hash would
      # form-encode and stringify `true` to "true", misrepresenting what this endpoint
      # actually receives from its real caller.
      post "/u", params: {
        has_mdp: true,
        user: {
          first_name: "Jane",
          last_name: "Doe",
          email: "", # missing required field triggers validate_user_fields
          password: "longenough1",
          password_confirmation: "longenough1",
          birthday: "2000-01-01",
          sex: "F"
        }
      }, as: :json

      expect(response).to have_http_status(406)
      json = JSON.parse(response.body)
      expect(json["errors"]["base"]).to include(I18n.t("views.registrations.create.errors.missing_fields"))
    end
  end
end

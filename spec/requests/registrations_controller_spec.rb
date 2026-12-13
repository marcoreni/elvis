# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the `ActiveModel::Errors#<<` -> `#add` deprecation fix in
# RegistrationsController#validate_user_fields (app/controllers/registrations_controller.rb).
# `errors.add(:base, message)` must behave the same as the old `errors[:base] << message`: the
# message ends up under :base and signup is rejected with the existing JSON error shape.
RSpec.describe "User registration", type: :request do
  describe "POST /u" do
    it "rejects a signup missing a required field, with the message reported under :base" do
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
      }

      expect(response).to have_http_status(406)
      json = JSON.parse(response.body)
      expect(json["errors"]["base"]).to include(I18n.t("views.registrations.create.errors.missing_fields"))
    end
  end
end

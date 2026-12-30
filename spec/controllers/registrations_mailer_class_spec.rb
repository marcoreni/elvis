# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the fix removing the Devise::Mailer bypass described (and now removed)
# in docs/KnownIssues.md: RegistrationsController#create's admin/parent-created-user branch
# (`has_mdp: true`) must send its confirmation email through the app's own DeviseMailer, not the
# gem's base Devise::Mailer, so the from address is set by DeviseMailer's own override rather than
# relying solely on the global EmailConfigInterceptor fallback.
RSpec.describe RegistrationsController, type: :controller do
  before { @request.env["devise.mapping"] = Devise.mappings[:user] }

  # DeviseMailer#confirmation_instructions reads School.first.name for the mail subject, and
  # needs a non-blank "from" to deliver at all (the real-world default_from Parameter, seeded by
  # db/seeds.rb in every deployed environment).
  let!(:school) { School.create!(name: "École de Test") }
  let!(:default_from_parameter) do
    Parameter.create!(
      label: "app.application_mailer.default_from",
      value_type: "string",
      value: "no-reply@registrations-mailer-class-spec.example.com"
    )
  end

  def user_params(overrides = {})
    suffix = SecureRandom.hex(4)
    {
      first_name: "Jane#{suffix}",
      last_name: "Doe#{suffix}",
      email: "jane.doe.#{suffix}@example.com",
      birthday: "2000-01-01",
      sex: "F"
    }.merge(overrides)
  end

  describe "POST /u -- admin/parent-created-user branch (has_mdp: true)" do
    it "sends the confirmation email through DeviseMailer, not Devise::Mailer" do
      sign_in FactoryBot.create(:user, email: "admin-#{SecureRandom.hex(4)}@example.com", is_admin: true)

      expect(Devise::Mailer).not_to receive(:confirmation_instructions)
      expect(DeviseMailer).to receive(:confirmation_instructions).and_call_original

      post :create, params: {
        has_mdp: true,
        user: user_params(password: "", password_confirmation: "")
      }, as: :json

      expect(response).to have_http_status(:created)
    end

    it "delivers the confirmation email with the app-configured from address, set by " \
       "DeviseMailer itself (not only the global delivery interceptor)" do
      sign_in FactoryBot.create(:user, email: "admin-#{SecureRandom.hex(4)}@example.com", is_admin: true)

      post :create, params: {
        has_mdp: true,
        user: user_params(password: "", password_confirmation: "")
      }, as: :json

      expect(response).to have_http_status(:created)
      mail = ActionMailer::Base.deliveries.last
      expect(mail.from).to eq(["no-reply@registrations-mailer-class-spec.example.com"])
    end
  end
end

# frozen_string_literal: true

require "rails_helper"

# Regression coverage for a raw-Ruby-truthiness bug in RegistrationsController#create
# (app/controllers/registrations_controller.rb): `has_mdp` used to be read straight off
# `params` with no boolean coercion. `POST /u` is public/unauthenticated (devise_for :users,
# path: "u"), so an attacker can send `has_mdp` as the literal string "false" -- form-encoded,
# or as a JSON *string* instead of a JSON boolean -- which is truthy in Ruby (only nil/false
# are falsy). That skipped the password-length check `validate_user_fields` wires to `has_mdp`
# and routed into the admin/parent-created-user branch (no password required, resource.save +
# sign_in), letting a normal public signup create and auto-login a blank-password account.
#
# By the time either transport (form-encoded body, or a JSON body carrying a JSON string) reaches
# the controller, Rails' own param parsing has already produced the identical Ruby value --
# `params[:has_mdp] == "false"` (a String) -- so one controller-level repro covers both; see
# docs/KnownIssues.md / the PR description for the over-the-wire distinction.
#
# A controller spec (render_views: false by default) is used instead of a request spec: the
# has_mdp-false failure path renders through the Devise registration view, which needs
# Shakapacker assets this suite does not build (same reasoning as
# spec/controllers/sessions_controller_i18n_errors_spec.rb).
RSpec.describe RegistrationsController, type: :controller do
  before { @request.env["devise.mapping"] = Devise.mappings[:user] }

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

  describe "POST /u -- attack: has_mdp sent as a string instead of a real boolean" do
    ["false", "False", "no", "0", "", "true-ish", "anything"].each do |value|
      it "treats #{value.inspect} as falsy: the password check still fires and no account is created" do
        email = user_params[:email]

        post :create, params: {
          has_mdp: value,
          user: user_params(email: email, password: "", password_confirmation: "")
        }

        expect(User.exists?(email: email)).to be false
        expect(controller.send(:resource).errors[:base])
          .to include(I18n.t("views.registrations.create.errors.missing_fields"))
      end
    end
  end

  describe "POST /u -- attack: has_mdp sent as a nested params Hash instead of a scalar" do
    it "is treated as falsy (safe default): the password check still fires and no account is created" do
      email = user_params[:email]

      post :create, params: {
        has_mdp: { x: "y" },
        user: user_params(email: email, password: "", password_confirmation: "")
      }

      expect(User.exists?(email: email)).to be false
      expect(controller.send(:resource).errors[:base])
        .to include(I18n.t("views.registrations.create.errors.missing_fields"))
    end

    it "is treated as falsy even when the nested params Hash is empty" do
      email = user_params[:email]

      post :create, params: {
        has_mdp: {},
        user: user_params(email: email, password: "", password_confirmation: "")
      }

      expect(User.exists?(email: email)).to be false
      expect(controller.send(:resource).errors[:base])
        .to include(I18n.t("views.registrations.create.errors.missing_fields"))
    end
  end

  describe "POST /u -- legitimate callers keep working after the coercion fix" do
    it "still allows the admin/parent-created flow (has_mdp: true as a real boolean, no password)" do
      email = user_params[:email]

      # Pre-existing, unrelated issue (see docs/KnownIssues.md): this branch calls
      # `Devise::Mailer.confirmation_instructions` directly instead of the app's `DeviseMailer`
      # subclass, which can raise if the "app.application_mailer.default_from" Parameter is
      # blank in this test env. Stub it out -- it's orthogonal to what this test checks.
      allow(Devise::Mailer).to receive(:confirmation_instructions).and_return(double(deliver_now: true))

      # as: :json, matching how the real app sends this request (frontend/tools/api.ts
      # always POSTs Content-Type: application/json) -- a plain params: hash here would
      # go through Rails' test-param encoding, which stringifies `true` to "true" even in
      # a controller spec, misrepresenting what the real endpoint actually receives.
      post :create, params: {
        has_mdp: true,
        user: user_params(email: email, password: "", password_confirmation: "")
      }, as: :json

      expect(response).to have_http_status(:created)
      user = User.find_by(email: email)
      expect(user).to be_present
      expect(user.encrypted_password).to be_blank
    end

    it "still allows a normal public signup with a real password (has_mdp omitted)" do
      email = user_params[:email]

      post :create, params: {
        user: user_params(email: email, password: "longenough1", password_confirmation: "longenough1")
      }

      expect(User.exists?(email: email)).to be true
    end

    it "still rejects a too-short password on the normal (has_mdp omitted) path" do
      email = user_params[:email]

      post :create, params: {
        user: user_params(email: email, password: "short1", password_confirmation: "short1")
      }

      expect(User.exists?(email: email)).to be false
      expect(controller.send(:resource).errors[:base])
        .to include(I18n.t("views.registrations.create.errors.missing_fields"))
    end
  end
end

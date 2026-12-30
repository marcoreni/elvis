# frozen_string_literal: true

require "rails_helper"

# Regression coverage for RegistrationsController#create's `has_mdp` check -- see the
# comment at app/controllers/registrations_controller.rb's `has_mdp = (params&.[](:has_mdp)
# == true)` line for the invariant this enforces and why.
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
    # Two representative values, not every FALSE_VALUES-adjacent string: the fix is exact
    # equality to the literal `true`, so every non-`true` string (whatever it looks like)
    # takes the identical code path -- "false" (the classic case) and "true" (the string,
    # not the boolean -- the case that would have broken under the fix's own prior,
    # coercion-based attempt) are enough to prove the invariant.
    %w[false true].each do |value|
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
  end

  describe "POST /u -- authorization boundary on the has_mdp: true (admin/parent-created-user) branch" do
    # RegistrationsController extends Devise::RegistrationsController, so ApplicationController's
    # `authenticate_user!` before_action is a no-op here (Devise::Controllers::Helpers only
    # forces it when `force: true` is passed, e.g. authenticate_scope! for edit/update/destroy --
    # create isn't one of those). The has_mdp: true branch must therefore enforce its own
    # current_user check; this proves an anonymous caller can't reach it even with a genuinely
    # correct boolean.
    it "rejects an anonymous (no current_user) request with has_mdp: true: 401, no account created" do
      email = user_params[:email]

      post :create, params: {
        has_mdp: true,
        user: user_params(email: email, password: "", password_confirmation: "")
      }, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(User.exists?(email: email)).to be false
    end
  end

  describe "POST /u -- legitimate callers keep working after the coercion fix" do
    it "still allows the admin/parent-created flow (has_mdp: true as a real boolean, no password) " \
       "when the caller is authenticated" do
      email = user_params[:email]
      sign_in FactoryBot.create(:user, email: "admin-#{SecureRandom.hex(4)}@example.com", is_admin: true)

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

      # Regression coverage for the `User#flip_flags` bug (docs/KnownIssues.md, now fixed): this
      # branch's own `resource.first_connection = has_mdp; resource.has_verified_infos = !has_mdp`
      # must actually persist, through the full request -- including the `bypass_sign_in(resource)`
      # call right after save, which (unlike a plain `sign_in`) does not re-trigger Devise's
      # trackable `before_save` and flip the pair right back.
      expect(user.first_connection).to be true
      expect(user.has_verified_infos).to be false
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

# frozen_string_literal: true

require "rails_helper"

# Regression coverage for docs/KnownIssues.md "Hardcoded French error strings bypass I18n in
# several controllers" (logged in PR #178, fixed here): SessionsController#create hardcoded the
# bad-login message in French. A controller spec (render_views: false by default) is used instead
# of a request spec because SessionsController's HTML failure path renders through the Devise
# layout, which needs Shakapacker assets this suite does not build.
RSpec.describe SessionsController, type: :controller do
  before { @request.env["devise.mapping"] = Devise.mappings[:user] }

  describe "#create with a wrong password" do
    let!(:user) { FactoryBot.create(:user, email: "i18n-errors-sessions@example.com", password: "fake_password") }

    %w[fr en].each do |lng|
      it "adds the #{lng} message to resource.errors[:login]" do
        request.cookies[:locale] = lng

        post :create, params: { user: { login: user.email, password: "wrongpassword" } }

        expect(controller.send(:resource).errors[:login])
          .to eq([I18n.t("views.sessions.create.errors.invalid_login_suffix", locale: lng)])
      end
    end

    it "has genuinely distinct fr/en copy (catches a copy-paste locale bug)" do
      expect(I18n.t("views.sessions.create.errors.invalid_login_suffix", locale: "fr"))
        .not_to eq(I18n.t("views.sessions.create.errors.invalid_login_suffix", locale: "en"))
    end
  end
end

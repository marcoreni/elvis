# frozen_string_literal: true

require "rails_helper"

# Regression coverage: PaymentsController#show (GET /payments/summary/:id) had zero authorization
# check -- any logged-in user could view ANY other user's full payment/financial summary by
# changing :id in the URL. #index already called authorize!, #show did not.
#
# Fix: authorize! :manage, user (the User being viewed), backed by the existing Ability rules
# `can :manage, User, id: user.id` / `id: family_ids` / `id: attached_account_ids` (self, family,
# attached accounts) plus the admin `can :manage, :all` -- the same ownership pattern already used
# for viewing a user's own profile (UsersController#show's `authorize! :read, @user`).
RSpec.describe "GET /payments/summary/:id authorization", type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let!(:season) do
    Season.create!(
      label: "Saison payments show authz spec",
      start: 3.days.from_now.beginning_of_day,
      end: 10.days.from_now.end_of_day,
      opening_date_for_applications: 30.days.ago,
      opening_date_for_new_applications: 25.days.ago,
      closing_date_for_applications: 10.days.from_now,
      is_current: true
    )
  end

  let(:admin) do
    FactoryBot.create(:user, email: "payments-show-authz-admin@example.com", is_admin: true)
  end
  let(:viewer) do
    FactoryBot.create(:user, email: "payments-show-authz-viewer@example.com",
                             first_name: "Viewer", last_name: "PaymentsShowAuthzSpec")
  end
  let(:family_member) do
    FactoryBot.create(:user, email: "payments-show-authz-family@example.com",
                             first_name: "Family", last_name: "PaymentsShowAuthzSpec")
  end
  let(:unrelated_user) do
    FactoryBot.create(:user, email: "payments-show-authz-unrelated@example.com",
                             first_name: "Unrelated", last_name: "PaymentsShowAuthzSpec")
  end

  let!(:family_link) do
    FamilyMemberUser.create!(user: viewer, member: family_member, season: season, link: "fille",
                             is_paying_for: false)
  end

  # #show's format.html branch renders app/views/payments/show.html.erb through the app layout,
  # which needs a compiled Shakapacker manifest -- unavailable in this environment (no node_modules
  # / asset build). Authorization happens before that render, so these examples stub it the same
  # way spec/requests/i18n_hardcoded_french_manual_qa_spec.rb already does for #show's PDF branch:
  # the full controller action (including authorize! and the data-gathering it gates) still runs
  # for real, only the final view render is replaced with a plain 200.
  def stub_render_with_ok
    allow_any_instance_of(PaymentsController).to receive(:render) do |controller, *|
      controller.head :ok
    end
  end

  it "lets a user view their own payment summary" do
    stub_render_with_ok
    sign_in viewer
    get "/payments/summary/#{viewer.id}"
    expect(response).to have_http_status(:ok)
  end

  it "lets a user view a family member's payment summary" do
    stub_render_with_ok
    sign_in viewer
    get "/payments/summary/#{family_member.id}"
    expect(response).to have_http_status(:ok)
  end

  it "rejects a user requesting an unrelated user's payment summary" do
    sign_in viewer
    get "/payments/summary/#{unrelated_user.id}"
    # CanCan::AccessDenied's format.html branch (ApplicationController) redirects rather than
    # rendering a 403 body -- consistent with every other HTML-format authorize! failure in this
    # app (see e.g. ActivityController's and UsersController's redirect_to root_url on denial).
    expect(response).to have_http_status(:found)
    expect(response).to redirect_to(main_app.root_url)
    follow_redirect!
    expect(response.body).not_to include(unrelated_user.first_name)
  end

  it "rejects a user requesting an unrelated user's payment summary (JSON)" do
    sign_in viewer
    get "/payments/summary/#{unrelated_user.id}", as: :json
    expect(response).to have_http_status(:forbidden)
    expect(response.body).not_to include(unrelated_user.first_name)
  end

  it "lets an admin view anyone's payment summary" do
    stub_render_with_ok
    sign_in admin
    get "/payments/summary/#{unrelated_user.id}"
    expect(response).to have_http_status(:ok)
  end
end

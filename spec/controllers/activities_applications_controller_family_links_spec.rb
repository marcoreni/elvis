# frozen_string_literal: true

require "rails_helper"

# Regression coverage for PR #229's follow-up fix: cd73e9d2 added
# FamilyMemberUsers.validate_member_ids! to close an account-takeover gap (an authenticated,
# non-admin caller submitting an arbitrary pre-existing unrelated user's id in a nested
# family[].id/family_links_with_user[].id, which went straight to User.find + overwritten and
# saved). That fix broke this controller's own main legitimate flow: #create's
# family_links_with_user loop backfills a brand-new family member's `family_link[:id]` with the
# just-created `tmp_user.id` (attached_to_id: @user.id) BEFORE calling
# FamilyMemberUsers.add_family_member_with_confirmation, so validate_member_ids! rejected it --
# no FamilyMemberUser link exists yet at that point, and the id doesn't belong to current_user
# either. See docs/KnownIssues.md / PR #229 review for the full history.
RSpec.describe ActivitiesApplicationsController, type: :controller do
  include Devise::Test::ControllerHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:parent) do
    FactoryBot.create(:user, email: "family-links-create-parent@example.com", first_name: "Parent",
                             last_name: "Dupont")
  end
  let(:season) do
    Season.create!(
      label: "2025-2026",
      start: DateTime.new(2025, 9, 1), end: DateTime.new(2026, 6, 30),
      opening_date_for_applications: DateTime.new(2025, 7, 1),
      opening_date_for_new_applications: DateTime.new(2025, 8, 1),
      closing_date_for_applications: DateTime.new(2025, 10, 1),
      is_current: true
    )
  end

  # Same defensive re-find as activities_applications_controller_consent_docs_spec.rb: this
  # memoized constant can hold a since-rolled-back id depending on spec run order.
  let!(:treatment_pending_status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end

  before { sign_in parent }

  # Minimal params to reach #create's family_links_with_user loop and complete the action
  # successfully (personSelection: "myself", no activities/formulas/packs selected) -- same
  # shape as activities_applications_controller_consent_docs_spec.rb's create_with_consent_docs.
  def create_with_family_link(family_link_overrides)
    post :create, params: {
      application: {
        personSelection: "myself",
        user: { id: parent.id },
        infos: {
          id: parent.id,
          family_links_with_user: [
            {
              id: nil,
              first_name: "Child",
              last_name: "Dupont",
              email: "family-links-create-child@example.com",
              birthday: "2015-01-01",
              link: "enfant",
              is_inverse: true,
              attach_to_user: false,
              initial_is_inverse: nil,
              telephones: [],
              addresses: [],
              is_accompanying: false,
              is_paying_for: false,
              is_legal_referent: false,
              is_to_call: false
            }.merge(family_link_overrides)
          ]
        },
        season_id: season.id,
        intervals: [],
        selectedActivities: [],
        practicedInstruments: [],
        selectedPacks: {},
        applicationChangeAnswers: {}
      }
    }, as: :json
  end

  it "lets a non-admin add a brand-new family member (the main legitimate flow)" do
    expect do
      create_with_family_link({})
    end.to change(FamilyMemberUser.unscoped, :count).by(1)

    expect(response).to have_http_status(:ok)

    # The controller's own tmp_user creation (ActivitiesApplicationsController#create) always
    # sets attached_to_id: @user.id for a brand-new family member, regardless of
    # family_link[:attach_to_user] -- this is the exact signal validate_member_ids! relies on to
    # distinguish "a dependent just created by this request" from "an arbitrary existing account".
    child = User.find_by!(first_name: "Child", last_name: "Dupont")
    expect(child.attached_to_id).to eq(parent.id)

    row = FamilyMemberUser.unscoped.order(:id).last
    expect([row.user_id, row.member_id]).to contain_exactly(parent.id, child.id)
  end

  it "rejects an arbitrary pre-existing unrelated user's id with a 403, not a 500" do
    victim = FactoryBot.create(
      :user, email: "family-links-create-victim@example.com", first_name: "Victim", last_name: "Real",
             birthday: "1990-01-01"
    )
    victim_original_attributes = victim.reload.attributes

    expect do
      create_with_family_link(
        id: victim.id,
        email: "attacker-controlled@evil.example",
        first_name: "Pwned",
        last_name: "Account"
      )
    end.not_to change(FamilyMemberUser.unscoped, :count)

    expect(response).to have_http_status(:forbidden)
    expect(JSON.parse(response.body)).to include("message")

    victim.reload
    expect(victim.email).to eq(victim_original_attributes["email"])
    expect(victim.first_name).to eq(victim_original_attributes["first_name"])
    expect(victim.last_name).to eq(victim_original_attributes["last_name"])
  end
end

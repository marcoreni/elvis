# frozen_string_literal: true

require "rails_helper"

# Regression coverage for a code-review finding on PR #229 (round 4): #create's
# `personSelection == "myself"` branch resolved `@user` from the separate, unauthorized
# `params[:application][:user][:id]` field instead of `current_user`, while `authorize!` only
# ever checked `params[:application][:infos][:id]`. An attacker could send `personSelection:
# "myself"`, `infos: { id: <own id> }` (passes authorize!, since it's their own id), and
# `user: { id: <victim's id> }` -- @user resolved to the victim, who was then saved with the
# attacker-controlled infos data (birthday/sex/handicap/etc, see lines below `@user.save!`),
# a full account takeover with no family relationship to the victim at all.
#
# Fix: "myself" now always resolves (and authorizes) against `current_user`, never a
# client-submitted id.
RSpec.describe ActivitiesApplicationsController, type: :controller do
  include Devise::Test::ControllerHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:attacker) do
    FactoryBot.create(:user, email: "myself-identity-attacker@example.com", first_name: "Attacker",
                             last_name: "Evil", birthday: "1980-01-01")
  end
  let(:victim) do
    FactoryBot.create(:user, email: "myself-identity-victim@example.com", first_name: "Victim",
                             last_name: "Real", birthday: "1990-01-01")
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

  # Same defensive re-find as the other activities_applications_controller specs: this
  # memoized constant can hold a since-rolled-back id depending on spec run order.
  let!(:treatment_pending_status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end

  before { sign_in attacker }

  def create_as_myself(infos_overrides: {}, user_id: attacker.id)
    post :create, params: {
      application: {
        personSelection: "myself",
        user: { id: user_id },
        infos: {
          id: attacker.id,
          birthday: "2000-06-15",
          sex: "M",
          handicap_description: "",
          checked_gdpr: true,
          checked_image_right: false,
          checked_newsletter: false,
          is_paying: true,
          identification_number: ""
        }.merge(infos_overrides),
        season_id: season.id,
        intervals: [],
        selectedActivities: [],
        practicedInstruments: [],
        selectedPacks: {},
        applicationChangeAnswers: {}
      }
    }, as: :json
  end

  it "never resolves @user to an arbitrary victim id smuggled in params[:application][:user][:id]" do
    victim_original_attributes = victim.reload.attributes

    create_as_myself(user_id: victim.id)

    expect(response).to have_http_status(:ok)

    # The victim, who has no family relationship to the attacker, must be completely untouched.
    victim.reload
    expect(victim.email).to eq(victim_original_attributes["email"])
    expect(victim.first_name).to eq(victim_original_attributes["first_name"])
    expect(victim.last_name).to eq(victim_original_attributes["last_name"])
    expect(victim.birthday.to_s).to eq(victim_original_attributes["birthday"].to_s)
    expect(victim.sex).to eq(victim_original_attributes["sex"])
  end

  it "applies the submitted infos to current_user (the actual 'myself'), not the smuggled id" do
    create_as_myself(user_id: victim.id)

    expect(response).to have_http_status(:ok)

    attacker.reload
    expect(attacker.birthday.to_s).to eq(Date.new(2000, 6, 15).to_s)
    expect(attacker.sex).to eq("M")
  end
end

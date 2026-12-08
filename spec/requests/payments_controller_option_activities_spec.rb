# frozen_string_literal: true

require "rails_helper"

# Regression coverage for docs/KnownIssues.md "Payment summary builder: option activities crash
# it, and the dedup guard never fires". In PaymentsController#generate_data_for_payment_summary_table's
# @options loop:
#   - `taken_desired.push(des.id)` called `.id` on a Hash (`des` is read everywhere else via
#     string keys) -> NoMethodError for any payer with an option activity whose desired activity
#     is present.
#   - `const formattedOption = {` was leftover JS syntax, invalid Ruby -> NoMethodError.
#   - `taken`/`taken_desired` read `data`'s symbol-keyed hashes (`data.push({ id: ..., activityId:
#     ..., ... })`) via string keys, so both arrays were always `[nil, nil, ...]` and the dedup
#     guards never actually skipped anything.
# Exercised through POST /payments/send_upcoming_payment_mail, the simplest real path that calls
# generate_data_for_payment_summary_table (no PDF rendering involved).
RSpec.describe "Payments#send_upcoming_payment_mail / option activities", type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:location) { Location.create!(label: "Batiment option activities spec") }
  let(:room) { Room.create!(label: "Salle option activities spec", location: location) }
  let(:activity_ref_kind) { FactoryBot.create(:activity_ref_kind) }
  let(:main_activity_ref) { FactoryBot.create(:activity_ref, activity_ref_kind: activity_ref_kind, label: "Piano") }
  let(:option_activity_ref) { FactoryBot.create(:activity_ref, activity_ref_kind: activity_ref_kind, label: "Solfège") }

  let(:season) do
    Season.create!(
      label: "Saison option activities spec",
      start: 3.days.from_now.beginning_of_day,
      end: 10.days.from_now.end_of_day,
      opening_date_for_applications: 30.days.ago,
      opening_date_for_new_applications: 25.days.ago,
      closing_date_for_applications: 1.day.ago
    )
  end

  let(:time_interval) do
    start_time = (season.start + 1.day).change(hour: 10, min: 0)
    TimeInterval.create!(start: start_time, end: start_time + 1.hour, kind: "c", is_validated: true)
  end

  let(:option_activity) do
    Activity.create!(time_interval: time_interval, activity_ref: option_activity_ref, room: room, location: location)
  end

  let(:pricing_category) { PricingCategory.create!(name: "Tarif option activities spec", is_a_pack: false) }

  let!(:activity_ref_pricing) do
    ActivityRefPricing.create!(
      activity_ref: option_activity_ref,
      price: 120.0,
      pricing_category: pricing_category,
      from_season: season
    )
  end

  let(:admin) do
    FactoryBot.create(:user, email: "option-activities-admin@example.com", is_admin: true,
                             first_name: "Admin", last_name: "OptionActivitiesSpec")
  end
  let(:payer) do
    FactoryBot.create(:user, email: "option-activities-payer@example.com",
                             first_name: "Payer", last_name: "OptionActivitiesSpec")
  end

  let!(:activity_application_status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end

  let!(:activity_application) do
    ActivityApplication.create!(user: payer, season: season, activity_application_status: activity_application_status)
  end

  let!(:desired_activity) do
    DesiredActivity.create!(
      activity_ref: main_activity_ref,
      activity_application: activity_application,
      pricing_category: pricing_category
    )
  end

  let!(:option) { Option.create!(activity: option_activity, desired_activity: desired_activity) }

  before { sign_in admin }

  def capture_generated_data_for(user:, season:)
    captured_args = nil
    subscription_id = EventHandler.notification.upcoming_payment.subscribe do |sender:, args:|
      captured_args = args
    end

    begin
      post "/payments/send_upcoming_payment_mail", params: { user_id: user.id, season_id: season.id }
    ensure
      EventHandler.notification.upcoming_payment.unsubscribe(subscription_id)
    end

    captured_args[:generatedDataForPaymentSummary]
  end

  it "does not raise for a payer with an option activity whose desired activity is present" do
    expect do
      post "/payments/send_upcoming_payment_mail", params: { user_id: payer.id, season_id: season.id }
    end.not_to raise_error

    expect(response).to have_http_status(:ok)
  end

  it "dedups option entries so two options on the same desired activity only yield one row" do
    other_option_activity = Activity.create!(
      time_interval: time_interval, activity_ref: option_activity_ref, room: room, location: location
    )
    Option.create!(activity: other_option_activity, desired_activity: desired_activity)

    data = capture_generated_data_for(user: payer, season: season)

    expect(response).to have_http_status(:ok)

    option_rows = data.select { |d| d[:isOption] }
    expect(option_rows.size).to eq(1)
    expect(option_rows.first[:id]).to eq(desired_activity.id)
  end

  it "skips an option whose target activity already has a confirmed (non-option) registration" do
    # Separate DesiredActivity, already validated onto option_activity directly (not through an
    # Option) -- this is what populates `data`/`taken` before the @options loop even starts.
    confirmed_desired_activity = DesiredActivity.create!(
      activity_ref: option_activity_ref,
      activity_application: activity_application,
      pricing_category: pricing_category,
      activity: option_activity,
      is_validated: true
    )
    Student.create!(user: payer, activity: option_activity)

    data = capture_generated_data_for(user: payer, season: season)

    expect(response).to have_http_status(:ok)
    expect(data.none? { |d| d[:isOption] }).to be(true)
    expect(data.any? do |d|
      d[:id] == confirmed_desired_activity.id && d[:activityId] == option_activity.id
    end).to be(true)
  end
end

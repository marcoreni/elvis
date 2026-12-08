# frozen_string_literal: true

require "rails_helper"

# Regression coverage for docs/KnownIssues.md "Dead formula branch in the payment summary
# builder". In PaymentsController#generate_data_for_payment_summary_table's `formula_activities`
# block:
#   - The guard read `des["formula_id"]`, a key nothing ever sets -- the real field, set on
#     ActivityApplication by activities_applications_controller.rb, is `formule_id`, nested under
#     `des["activity_application"]`.
#   - Even with a matching id, the branch called `Formula.find` -- no such constant exists, the
#     model is `Formule`.
#   - `calculate_formula_price` read `formula.fixed_price`/`formula.price`/`formula.discount_percent`,
#     none of which are columns on `formules` -- the real per-season/pricing-category price lives
#     on `FormulePricing`.
# Exercised through POST /payments/send_upcoming_payment_mail, the same real path used by the
# sibling option-activities regression spec.
RSpec.describe "Payments#send_upcoming_payment_mail / formula activities", type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:location) { Location.create!(label: "Batiment formula activities spec") }
  let(:room) { Room.create!(label: "Salle formula activities spec", location: location) }
  let(:activity_ref_kind) { FactoryBot.create(:activity_ref_kind) }
  let(:activity_ref) { FactoryBot.create(:activity_ref, activity_ref_kind: activity_ref_kind, label: "Violon") }

  let(:season) do
    Season.create!(
      label: "Saison formula activities spec",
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

  let(:activity) do
    Activity.create!(time_interval: time_interval, activity_ref: activity_ref, room: room, location: location)
  end

  let(:pricing_category) { PricingCategory.create!(name: "Tarif formula activities spec", is_a_pack: false) }

  let!(:formule) do
    f = Formule.new(name: "Duo Instrumental", number_of_items: 1)
    f.formule_items.build(item: activity_ref)
    f.save!
    f
  end

  let!(:formule_pricing) do
    FormulePricing.create!(formule: formule, pricing_category: pricing_category, from_season: season, price: 300.0)
  end

  let(:admin) do
    FactoryBot.create(:user, email: "formula-activities-admin@example.com", is_admin: true,
                             first_name: "Admin", last_name: "FormulaActivitiesSpec")
  end
  let(:payer) do
    FactoryBot.create(:user, email: "formula-activities-payer@example.com",
                             first_name: "Payer", last_name: "FormulaActivitiesSpec")
  end

  let!(:activity_application_status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end

  let!(:activity_application) do
    ActivityApplication.create!(
      user: payer, season: season, activity_application_status: activity_application_status, formule_id: formule.id
    )
  end

  let!(:desired_activity) do
    DesiredActivity.create!(
      activity_ref: activity_ref,
      activity_application: activity_application,
      pricing_category: pricing_category,
      activity: activity,
      is_validated: true
    )
  end

  let!(:student) { Student.create!(user: payer, activity: activity) }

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

  it "does not raise for a payer with a formula-discounted activity" do
    expect do
      post "/payments/send_upcoming_payment_mail", params: { user_id: payer.id, season_id: season.id }
    end.not_to raise_error

    expect(response).to have_http_status(:ok)
  end

  it "groups the activity under a formula row with the real FormulePricing price" do
    data = capture_generated_data_for(user: payer, season: season)

    expect(response).to have_http_status(:ok)

    formula_row = data.find { |d| d[:isFormula] }
    expect(formula_row).not_to be_nil
    expect(formula_row[:formulaId]).to eq(formule.id)
    expect(formula_row[:due_total]).to eq(300.0)
    expect(formula_row[:unitPrice]).to eq(300.0)
    expect(formula_row[:activity]).to eq(
      I18n.t("models.formule.label", formula: formule.name, name: payer.full_name)
    )

    item_row = data.find { |d| d[:isFormulaItem] }
    expect(item_row).not_to be_nil
    expect(item_row[:formulaId]).to eq(formule.id)
    expect(item_row[:due_total]).to eq(0)
    expect(item_row[:id]).to eq(desired_activity.id)
  end

  it "falls back to a price of 0 when no FormulePricing matches the season/pricing category" do
    formule_pricing.destroy!

    data = capture_generated_data_for(user: payer, season: season)

    expect(response).to have_http_status(:ok)
    formula_row = data.find { |d| d[:isFormula] }
    expect(formula_row[:due_total]).to eq(0)
  end
end

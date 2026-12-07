# frozen_string_literal: true

require "rails_helper"

# Coverage for DELETE /season/:id/holidays (SeasonsController#delete_holidays).
#
# Regression spec for the bug logged in docs/KnownIssues.md: the action used to match
# `Holiday.where(label:, date:)` globally (no `@season` scoping), and reported success/failure via
# `holidays.empty?` checked *after* `destroy_all` -- which `reset`s the relation's cache, so that
# check always re-queries and returns the same (empty) result regardless of whether anything was
# actually deleted.
RSpec.describe "DELETE /season/:id/holidays", type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:admin) { FactoryBot.create(:user, email: "season-delete-holidays-admin@example.com", is_admin: true) }

  def build_season(label: "2025-2026")
    Season.create!(
      label: label,
      start: 2.years.ago, end: 1.year.from_now,
      opening_date_for_applications: 3.years.ago,
      opening_date_for_new_applications: 30.months.ago,
      closing_date_for_applications: 6.months.from_now,
      is_current: false
    )
  end

  let(:season) { build_season }

  before { sign_in admin }

  def create_holiday_range(season, label:, start:, finish:)
    (start..finish).each { |date| season.holidays.create!(date: date, label: label, kind: "school") }
  end

  it "deletes the matching holiday rows and reports true" do
    create_holiday_range(season, label: "Toussaint", start: Date.new(2025, 10, 20), finish: Date.new(2025, 10, 24))

    delete "/season/#{season.id}/holidays", params: {
      label: "Toussaint", start: "2025-10-20", end: "2025-10-24"
    }, as: :json

    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body)).to eq(true)
    expect(season.holidays.where(label: "Toussaint")).to be_empty
  end

  it "reports false and deletes nothing when no Holiday rows match" do
    create_holiday_range(season, label: "Toussaint", start: Date.new(2025, 10, 20), finish: Date.new(2025, 10, 24))

    delete "/season/#{season.id}/holidays", params: {
      label: "Pas la bonne etiquette", start: "2025-10-20", end: "2025-10-24"
    }, as: :json

    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body)).to eq(false)
    expect(season.holidays.where(label: "Toussaint").count).to eq(5)
  end

  it "does not delete an identically labeled/dated holiday that belongs to a different season" do
    other_season = build_season(label: "2026-2027")
    create_holiday_range(season, label: "Noel", start: Date.new(2025, 12, 20), finish: Date.new(2025, 12, 31))
    create_holiday_range(other_season, label: "Noel", start: Date.new(2025, 12, 20), finish: Date.new(2025, 12, 31))

    delete "/season/#{season.id}/holidays", params: {
      label: "Noel", start: "2025-12-20", end: "2025-12-31"
    }, as: :json

    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body)).to eq(true)

    expect(season.holidays.where(label: "Noel")).to be_empty
    expect(other_season.holidays.where(label: "Noel").count).to eq(12)
  end
end

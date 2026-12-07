# frozen_string_literal: true

require "rails_helper"

# Regression coverage for docs/KnownIssues.md "Hardcoded French error strings bypass I18n in
# several controllers" (logged in PR #178, fixed here): several controllers appended literal
# French sentences straight to JSON error responses instead of going through I18n.t, so they
# always rendered in French regardless of the signed-in user's locale.
#
# Not exhaustive over every call site fixed by this change -- a representative sample across
# different controllers, proving the views.<controller>.<action>.errors.* mechanism actually
# makes the rendered message change with the locale. See also
# spec/controllers/sessions_controller_i18n_errors_spec.rb and
# spec/models/user_initialize_with_errors_spec.rb for the remaining two sampled call sites
# (controller-spec and model-level, which can't be exercised as plain JSON request specs).
RSpec.describe "Hardcoded error strings now respect the active locale", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:admin) { FactoryBot.create(:user, email: "i18n-errors-admin@example.com", is_admin: true) }

  before { sign_in admin }

  describe "POST /activity_ref_pricings/ (ActivityRefPricingController#create) with missing fields" do
    %w[fr en].each do |lng|
      it "renders the #{lng} message" do
        cookies[:locale] = lng

        post "/activity_ref_pricings/", params: {}, as: :json

        expect(response).to have_http_status(:unprocessable_entity)
        expect(JSON.parse(response.body)["errors"]).to eq(
          [I18n.t("views.activity_ref_pricing.create.errors.missing_fields", locale: lng)]
        )
      end
    end

    it "has genuinely distinct fr/en copy (catches a copy-paste locale bug)" do
      expect(I18n.t("views.activity_ref_pricing.create.errors.missing_fields", locale: "fr"))
        .not_to eq(I18n.t("views.activity_ref_pricing.create.errors.missing_fields", locale: "en"))
    end
  end

  describe "DELETE /seasons/:id (SeasonsController#destroy) on the active season" do
    def build_current_season
      Season.create!(
        label: "2025-2026", start: 2.years.ago, end: 1.year.from_now,
        opening_date_for_applications: 3.years.ago,
        opening_date_for_new_applications: 30.months.ago,
        closing_date_for_applications: 6.months.from_now,
        is_current: true
      )
    end

    %w[fr en].each do |lng|
      it "renders the #{lng} message and does not delete the season" do
        season = build_current_season
        cookies[:locale] = lng

        delete "/seasons/#{season.id}", as: :json

        expect(response).to have_http_status(:unprocessable_entity)
        expect(JSON.parse(response.body)["error"])
          .to eq(I18n.t("views.seasons.destroy.errors.cannot_delete_current", locale: lng))
        expect(Season.exists?(season.id)).to be true
      end
    end
  end
end

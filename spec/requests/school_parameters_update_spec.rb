# frozen_string_literal: true

require "rails_helper"

# POST /parameters/school as sent by SchoolParameters.jsx: for non-FR schools the holidays-zone
# fields are blanked (bankHolidaysZone/academy/zone = "", zone_set_by_user = "false").
RSpec.describe "School parameters update", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:admin) { FactoryBot.create(:user, email: "school-params-update-spec@example.com", is_admin: true) }

  let(:base_params) do
    {
      adhesionFee: "10", recaptcha_score_min: "0.7", schoolName: "Test school", contactPhone: "0102030405",
      email: "school@example.com", street: "1 rue de la Paix", postalCode: "75002", city: "Paris",
      siret_rna: "", rcs: "", entity_subject_to_vat: "false", activities_not_subject_to_vat: "false",
      picture: "undefined"
    }
  end

  let(:non_fr_params) do
    base_params.merge(countryCode: "BE", bankHolidaysZone: "", academy: "", zone: "", zone_set_by_user: "false")
  end

  before do
    sign_in admin
    Parameter.find_or_create_by(label: "BANK_HOLIDAYS_ZONE", value_type: "string").update!(value: "alsace-moselle")
    allow(Holidays::SchoolHolidays).to receive(:fetch_location_for_address).and_return(nil)
  end

  context "with a non-FR school and the holidays section hidden" do
    it "keeps the previous BANK_HOLIDAYS_ZONE" do
      post "/parameters/school", params: non_fr_params

      expect(response).to have_http_status(:ok)
      expect(Parameter.find_by(label: "BANK_HOLIDAYS_ZONE").value).to eq("alsace-moselle")
    end

    it "leaves a zone that BankHolidays accepts" do
      post "/parameters/school", params: non_fr_params

      zone = Holidays::BankHolidays.read_zone_parameter
      expect(zone).to eq("alsace-moselle")
      expect { Holidays::BankHolidays.new(2025, zone) }.not_to raise_error
    end

    it "does not call the French geocoding API" do
      expect(Holidays::SchoolHolidays).not_to receive(:fetch_location_for_address)

      post "/parameters/school", params: non_fr_params
    end

    it "does not touch the school academy/zone" do
      school = School.new(name: "Old", email: "old@example.com", address: Address.new(country: "BE"))
      school.save!
      school.update_columns(academy: "Paris", zone: "C")

      post "/parameters/school", params: non_fr_params

      expect(school.reload).to have_attributes(academy: "Paris", zone: "C")
    end
  end

  context "with a FR school" do
    let(:fr_params) do
      base_params.merge(countryCode: "FR", bankHolidaysZone: "guyane", academy: "", zone: "", zone_set_by_user: "false")
    end

    it "writes a non-blank bankHolidaysZone" do
      post "/parameters/school", params: fr_params

      expect(Parameter.find_by(label: "BANK_HOLIDAYS_ZONE").value).to eq("guyane")
    end

    it "still geocodes when academy/zone are empty and the address is complete" do
      expect(Holidays::SchoolHolidays).to receive(:fetch_location_for_address)
        .with("1 rue de la Paix 75002 Paris").and_return(nil)

      post "/parameters/school", params: fr_params
    end
  end

  context "with a French overseas territory school" do
    let(:mq_params) do
      base_params.merge(countryCode: "MQ", bankHolidaysZone: "martinique", academy: "", zone: "",
                        zone_set_by_user: "false")
    end

    it "writes a non-blank bankHolidaysZone" do
      post "/parameters/school", params: mq_params

      expect(Parameter.find_by(label: "BANK_HOLIDAYS_ZONE").value).to eq("martinique")
    end

    it "still geocodes when academy/zone are empty and the address is complete" do
      expect(Holidays::SchoolHolidays).to receive(:fetch_location_for_address)
        .with("1 rue de la Paix 75002 Paris").and_return(nil)

      post "/parameters/school", params: mq_params
    end
  end
end

# frozen_string_literal: true

require "rails_helper"

RSpec.describe "School get_zone_by_address", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:admin) { FactoryBot.create(:user, email: "school-zone-by-address-spec@example.com", is_admin: true) }
  let(:address_params) { { address: "1 rue de la Paix", postalCode: "97200", city: "Fort-de-France" } }

  before do
    sign_in admin
    allow(Holidays::SchoolHolidays).to receive(:fetch_location_for_address).and_return({ "lat" => 1 })
    allow(Holidays::SchoolHolidays).to receive(:fetch_academie_from_location).and_return("Martinique")
    allow_any_instance_of(Holidays::SchoolHolidays).to receive(:fetch_school_zone).and_return("Martinique")
  end

  it "returns the real zone/academy for a French overseas territory" do
    get "/school/get_zone_by_address", params: address_params.merge(countryCode: "MQ")

    expect(response.parsed_body).to eq("zone" => "Martinique", "academy" => "Martinique")
  end

  it "returns the real zone/academy for FR" do
    get "/school/get_zone_by_address", params: address_params.merge(countryCode: "FR")

    expect(response.parsed_body).to eq("zone" => "Martinique", "academy" => "Martinique")
  end

  it "includes the postal code in the geocoded address" do
    expect(Holidays::SchoolHolidays).to receive(:fetch_location_for_address)
      .with("1 rue de la Paix 97200 Fort-de-France").and_return({ "lat" => 1 })

    get "/school/get_zone_by_address", params: address_params.merge(countryCode: "MQ")
  end

  it "returns nil/nil for a country outside the French zone set, without geocoding" do
    expect(Holidays::SchoolHolidays).not_to receive(:fetch_location_for_address)

    get "/school/get_zone_by_address", params: address_params.merge(countryCode: "BE")

    expect(response.parsed_body).to eq("zone" => nil, "academy" => nil)
  end
end

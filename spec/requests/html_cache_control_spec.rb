# frozen_string_literal: true

require "rails_helper"

# Locale-dependent HTML must not be restored from the browser cache on Back/Forward
# (ApplicationController#no_store_html_pages).
RSpec.describe "HTML Cache-Control", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:admin) { FactoryBot.create(:user, email: "cache-control-admin@example.com", is_admin: true) }
  let(:html_headers) { { "Accept" => "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" } }

  around do |example|
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_apps_season")
  end

  it "sends no-store on a GET HTML page using the application layout" do
    sign_in admin
    get "/users", headers: html_headers
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to eq("no-store")
  end

  it "sends no-store on the Devise sign-in page" do
    get "/u/sign_in", headers: html_headers
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to eq("no-store")
  end

  it "sends no-store on a HEAD HTML request" do
    head "/u/sign_in", headers: html_headers
    expect(response.headers["Cache-Control"]).to eq("no-store")
  end

  it "does not send no-store on a POST that renders HTML" do
    post "/u", params: { user: { email: "invalid", password: "x", password_confirmation: "x" } },
               headers: html_headers
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"].to_s).not_to include("no-store")
  end

  it "does not send no-store on a JSON GET" do
    sign_in admin
    get "/plugins.json"
    expect(response.media_type).to eq("application/json")
    expect(response.headers["Cache-Control"].to_s).not_to include("no-store")
  end
end

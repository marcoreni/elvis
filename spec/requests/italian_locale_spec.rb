# frozen_string_literal: true

require "rails_helper"

# End-to-end smoke for the Italian locale: `it` is selectable (Elvis::SUPPORTED_LOCALES) and real
# pages render Italian copy through every step of the ApplicationController#resolve_locale cascade
# (cookie, PATCH /locale, signed-in user's saved locale). Expected strings are resolved from the
# `it` locale at run time so a wording tweak does not break the spec.
RSpec.describe "Italian locale", type: :request do
  include Devise::Test::IntegrationHelpers

  # Season.current / current_apps_season cache in Rails.cache (a FileStore in test) which
  # DatabaseCleaner does not clear — same guard as navigation_menu_i18n_spec.rb.
  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:admin) { FactoryBot.create(:user, email: "italian-locale-spec-admin@example.com", is_admin: true) }
  let(:body) { CGI.unescapeHTML(response.body) }

  def it_t(key) = I18n.t(key, locale: "it")

  def expect_italian_chrome
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('<html lang="it"')
    expect(body).not_to match(/translation missing/i)
  end

  it "is an enabled supported locale" do
    expect(Elvis::SUPPORTED_LOCALES).to include("it")
    expect(I18n.available_locales).to include(:it)
  end

  it "has copy distinct from fr and en for the sampled keys" do
    %w[menu.users menu.adhesions views.layouts.application.help_center
       views.devise.sessions.new.title].each do |key|
      it_value = it_t(key)
      expect(it_value).not_to include("translation missing")
      expect(it_value).not_to eq(I18n.t(key, locale: "fr"))
      expect(it_value).not_to eq(I18n.t(key, locale: "en"))
    end
  end

  context "with the locale cookie set to it" do
    before { cookies[:locale] = "it" }

    it "renders the devise sign-in page in Italian" do
      get "/u/sign_in"
      expect_italian_chrome
      expect(body).to include(it_t("views.devise.sessions.new.title"))
      expect(body).not_to include(I18n.t("views.devise.sessions.new.title", locale: "fr"))
      expect(body).not_to include(I18n.t("views.devise.sessions.new.title", locale: "en"))
    end

    it "renders the other devise pages without missing translations" do
      ["/u/sign_up", "/u/password/new"].each do |path|
        get path
        expect_italian_chrome
      end
    end

    it "renders the admin menu and chrome in Italian on GET /users" do
      sign_in admin
      get "/users"
      expect_italian_chrome
      %w[menu.users menu.adhesions views.layouts.application.help_center].each do |key|
        expect(body).to include(it_t(key))
      end
    end
  end

  context "via the PATCH /locale flow" do
    it "switches to it, then renders the following page in Italian" do
      patch "/locale", params: { locale: "it", return_to: "/u/sign_in" }
      expect(response).to redirect_to("/u/sign_in")
      expect(response.cookies["locale"]).to eq("it")

      follow_redirect!
      expect_italian_chrome
      expect(body).to include(it_t("views.devise.sessions.new.title"))
    end
  end

  context "with a signed-in user whose saved locale is it" do
    it "renders in Italian without any locale cookie" do
      user = FactoryBot.create(:user, email: "italian-locale-spec-user@example.com", is_admin: true, locale: "it")
      sign_in user
      get "/users"
      expect_italian_chrome
      expect(body).to include(it_t("menu.users"))
    end

    it "persists the locale when switching via PATCH /locale" do
      sign_in admin
      patch "/locale", params: { locale: "it" }
      expect(admin.reload.locale).to eq("it")
      get "/users"
      expect_italian_chrome
    end
  end

  it "still rejects an unsupported locale and falls back to the default" do
    patch "/locale", params: { locale: "xx" }
    expect(response.cookies["locale"]).to eq(I18n.default_locale.to_s)
    get "/u/sign_in"
    expect(response.body).to include(%(<html lang="#{I18n.default_locale}"))
  end

  it "resolves activity type labels in Italian (no missing or French fallback)" do
    I18n.with_locale(:it) do
      labels = ActivityRef.translated_activity_types
      expect(labels.to_s).not_to match(/translation missing/i)
      expect(labels.to_s).to include("Infanzia")
    end
  end

end

# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApplicationController, type: :controller do
  controller do
    skip_before_action :authenticate_user!

    def index
      render plain: I18n.locale.to_s
    end
  end

  before { routes.draw { get "index" => "anonymous#index" } }

  describe "locale resolution cascade (#resolve_locale)" do
    it "prefers the signed-in user's locale over the cookie" do
      user = FactoryBot.create(:user, locale: "en")
      sign_in user
      request.cookies[:locale] = "fr"

      get :index

      expect(response.body).to eq("en")
    end

    it "falls back to the cookie when there is no signed-in user" do
      request.cookies[:locale] = "en"

      get :index

      expect(response.body).to eq("en")
    end

    it "skips an invalid cookie and falls through to the installation default" do
      request.cookies[:locale] = "xx"

      get :index

      expect(response.body).to eq(I18n.default_locale.to_s)
    end

    it "falls back to I18n.default_locale when the localization settings lookup raises" do
      allow(Parameter).to receive(:get_values).and_raise(StandardError, "boom")

      get :index

      expect(response.body).to eq(I18n.default_locale.to_s)
    end

    it "reads both localization Parameters in a single lookup, not one per value" do
      allow(Parameter).to receive(:get_values).and_call_original

      get :index

      expect(Parameter).to have_received(:get_values).once
    end

    it "falls back to an actually-available locale, not the raw I18n.default_locale, " \
       "when the admin disabled it (regression: PR #5 finding #3)" do
      # Admin enabled only "en"; there is no default_language row, so it resolves to the raw
      # I18n.default_locale ("fr") — which is not in the enabled set and must not be picked.
      Parameter.create!(label: "app.localization.available_languages", value_type: "json", value: ["en"].to_json)

      get :index

      expect(I18n.default_locale.to_s).to eq("fr") # sanity: this scenario requires fr to be the raw default
      expect(response.body).to eq("en")
    end

    it "does not blow up when available_languages is stored as a non-list value" do
      # A legacy row / console / plugin write could leave a scalar here. `SUPPORTED_LOCALES &
      # "en"` would raise on every request; instead the misconfigured value is ignored, all
      # supported locales are exposed, and resolution falls to the installation default.
      Parameter.create!(label: "app.localization.available_languages", value_type: "string", value: "en")

      get :index

      expect(response).to have_http_status(:ok)
      expect(response.body).to eq(I18n.default_locale.to_s)
    end

    it "treats an explicitly empty available_languages list as 'disable everything'" do
      Parameter.create!(label: "app.localization.available_languages", value_type: "json", value: [].to_json)

      get :index

      expect(response).to have_http_status(:ok)
      expect(response.body).to eq(I18n.default_locale.to_s)
    end
  end

  describe "callback ordering" do
    it "wraps require_logo inside switch_locale, per the documented guarantee" do
      # CallbackChain#index has a Rails-specific signature (looks up a callback by filter name)
      # incompatible with Enumerable's block-based #index, so materialize a plain array first.
      filters = ApplicationController._process_action_callbacks.to_a.map(&:filter)

      expect(filters.index(:switch_locale)).to be < filters.index(:require_logo)
    end
  end

  describe "rescue_from BaseRendererError" do
    render_views

    # Core app code never raises BaseRendererError (only plugins can); reproduce it directly so
    # the rescue handler's locale handling is actually exercised. ActionController::Rescue wraps
    # the whole callback chain, so by the time this handler runs, switch_locale's
    # I18n.with_locale block (a prepend_around_action) has already unwound -- the handler must
    # re-resolve and re-apply the request's locale itself before rendering, see
    # ApplicationController#rescue_from BaseRendererError.
    #
    # `layout false` sidesteps the application layout's stylesheet_pack_tag/javascript_pack_tag,
    # which need a compiled Shakapacker manifest unavailable in a plain test run -- irrelevant to
    # what's under test here (the rescued template's own locale, not the surrounding chrome).
    controller do
      layout false

      def index
        raise BaseRendererError.new("boom", 500)
      end
    end

    before do
      routes.draw { get "index" => "anonymous#index" }
      sign_in FactoryBot.create(:user)
    end

    it "renders the error page in the request's resolved locale, not I18n.default_locale" do
      request.cookies[:locale] = "en"

      get :index

      expect(I18n.default_locale.to_s).to eq("fr") # sanity: default must differ from "en" below
      expect(response.body).to include(I18n.t("views.errors.base_renderer_error.heading", code: 500, locale: "en"))
      expect(response.body).not_to include(I18n.t("views.errors.base_renderer_error.heading", code: 500, locale: "fr"))
    end

    it "still renders in French when the request resolves to the default locale" do
      request.cookies[:locale] = "fr"

      get :index

      expect(response.body).to include(I18n.t("views.errors.base_renderer_error.heading", code: 500, locale: "fr"))
    end
  end

  describe "rescue_from CanCan::AccessDenied" do
    # Same timing issue as BaseRendererError above, in the sibling handler three lines below it:
    # by the time this handler runs, switch_locale's I18n.with_locale has already unwound, so
    # format.json's t("common.errors.access_denied") call would otherwise always render in
    # I18n.default_locale regardless of the request's resolved locale.
    controller do
      def index
        raise CanCan::AccessDenied
      end
    end

    before do
      routes.draw { get "index" => "anonymous#index" }
      sign_in FactoryBot.create(:user)
    end

    it "renders the JSON error message in the request's resolved locale, not I18n.default_locale" do
      request.cookies[:locale] = "en"

      get :index, format: :json

      expect(I18n.default_locale.to_s).to eq("fr") # sanity: default must differ from "en" below
      json = JSON.parse(response.body)
      expect(json["message"]).to eq(I18n.t("common.errors.access_denied", locale: "en"))
      expect(json["message"]).not_to eq(I18n.t("common.errors.access_denied", locale: "fr"))
    end

    it "still renders the JSON error message in French when the request resolves to the default locale" do
      request.cookies[:locale] = "fr"

      get :index, format: :json

      json = JSON.parse(response.body)
      expect(json["message"]).to eq(I18n.t("common.errors.access_denied", locale: "fr"))
    end
  end
end

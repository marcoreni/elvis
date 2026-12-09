# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Help center", type: :request do
  include Devise::Test::IntegrationHelpers

  def body
    CGI.unescapeHTML(response.body)
  end

  def page
    Nokogiri::HTML(response.body)
  end

  context "when logged out" do
    it "renders the French content in the simple layout" do
      get "/aide"

      expect(response).to have_http_status(:ok)
      expect(body).to include("Centre d'aide")
      expect(body).to include("Créer une famille d'activité")
      expect(body).to include("Cliquez sur le bouton Créer.")
      # simple layout: gray background, no admin sidebar
      expect(response.body).to include('class="gray-bg"')
      expect(response.body).not_to include("navbar-static-side")
      expect(body).not_to include("translation missing")
    end

    it "renders the English content when the locale cookie is en" do
      cookies[:locale] = "en"
      get "/aide"

      expect(response).to have_http_status(:ok)
      expect(body).to include("Help center")
      expect(body).to include("Create an activity family")
      expect(body).not_to include("Centre d'aide")
    end
  end

  it "does not store /aide as the post-sign-in return location" do
    get "/aide"

    expect(session["user_return_to"]).to be_nil
  end

  context "when logged in as an admin" do
    let(:admin) { FactoryBot.create(:user, email: "help-center-spec@example.com", is_admin: true) }

    before { sign_in admin }

    it "renders the page in the application layout, with the nav link pointing at /aide" do
      get "/aide"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("navbar-static-side")
      expect(page.css('a[href="/aide"]')).not_to be_empty
      expect(response.body).not_to include("stonly.com")
    end
  end

  describe "article placeholders" do
    it "shows a coming-soon placeholder for every planning article but not for a filled-in article" do
      get "/aide"

      planning = page.css("section#planning")
      expect(planning.css("article.help-center-article").size).to eq(6)
      expect(planning.css("article p.help-center-coming-soon").size).to eq(6)
      expect(planning.text).to include("Contenu bientôt disponible.")

      full = page.css("article#creer-une-famille-d-activite")
      expect(full).not_to be_empty
      expect(full.css("p.help-center-coming-soon")).to be_empty
    end

    it "renders real content for a filled-in article" do
      get "/aide"

      article = page.css("article#comment-gerer-les-adhesions")
      expect(article).not_to be_empty
      expect(article.css("p.help-center-coming-soon")).to be_empty
      expect(CGI.unescapeHTML(article.text)).to include("La gestion des adhésions")
    end

    it "localizes the placeholder text" do
      cookies[:locale] = "en"
      get "/aide"

      placeholder = page.css("section#planning article p.help-center-coming-soon").first
      expect(placeholder.text).to include("Content coming soon.")
    end
  end
end

# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the sidebar "flash of everything expanded" bug: on page load, every
# submenu rendered with no `collapse` class unless it was the active section, so the page painted
# all submenus open before frontend/inspinia/js/plugins/metisMenu/jquery.metisMenu.js's client-side
# init collapsed the inactive ones. Fixed in app/views/partials/_render_menu_item.erb by always
# rendering `collapse` (plus `in` only for the active section) server-side.
RSpec.describe "Navigation menu submenu collapse classes", type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:admin) do
    FactoryBot.create(:user, email: "nav-collapse-classes-admin@example.com", is_admin: true)
  end

  before { sign_in admin }

  def submenu_ul(body, caption)
    doc = Nokogiri::HTML(body)
    label = doc.at_xpath(
      "//span[@class='nav-label'][normalize-space(text())=#{caption.to_s.inspect}]"
    )
    li = label&.ancestors("li")&.first
    li&.at_xpath("./ul")
  end

  it "renders the active section's submenu expanded and every other section's submenu collapsed" do
    get new_evaluation_level_ref_path
    expect(response).to have_http_status(:ok)

    active_ul = submenu_ul(response.body, I18n.t("menu.evaluations"))
    inactive_ul = submenu_ul(response.body, I18n.t("menu.inscriptions"))

    expect(active_ul[:class]).to include("collapse").and include("in")
    expect(inactive_ul[:class]).to include("collapse")
    expect(inactive_ul[:class]).not_to include("in")
  end
end

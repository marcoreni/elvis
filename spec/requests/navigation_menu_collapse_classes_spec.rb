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

  # #profile-menu (rendered via the same render_menu/render_menu_item partials, from `my_menu`) is
  # a plain Bootstrap dropdown with no metisMenu call -- nothing ever adds `.in` back to a
  # `.collapse` element there. Core my_menu items are flat today, but a plugin can register a
  # nested item under :my_menu (Plugin.register_menus / Plugin.menu with "menu": "my_menu" +
  # "parent", app/models/plugin.rb), reaching render_menu_item's nested-<ul> branch. Simulates
  # that here to prove the `metismenu:` flag threaded through render_menu/render_menu_item keeps
  # #profile-menu's submenu un-collapsed, instead of permanently hidden.
  context "with a nested item registered under :my_menu (simulating a plugin submenu)" do
    let(:admin) do
      FactoryBot.create(
        :user, email: "nav-collapse-classes-admin@example.com", is_admin: true,
               first_connection: false
      )
    end

    around do |example|
      parent_item = Elvis::MenuManager::MenuItem.new(
        :nav_collapse_test_parent, "", "",
        { caption: "Nav Collapse Test Parent", icon: "fa-flask", position: 50 }
      )
      leaf_item = Elvis::MenuManager::MenuItem.new(
        :nav_collapse_test_leaf, "users", "show", { caption: "Nav Collapse Test Leaf" }
      ) { { id: current_user&.id } }
      parent_item.add(leaf_item)
      Elvis::MenuManager.insert_menu_item :my_menu, parent_item

      begin
        example.run
      ensure
        # Elvis::MenuManager.menus is a process-global registry (lib/elvis/menu_manager.rb), not
        # reset between examples -- an `ensure` here (rather than a plain post-`example.run`
        # statement) keeps a crashed/interrupted example from permanently leaking this fake item
        # into :my_menu for every later spec in the same process.
        Elvis::MenuManager.get_menu(:my_menu)&.delete(parent_item)
      end
    end

    it "does not collapse #profile-menu's submenu" do
      get new_evaluation_level_ref_path
      expect(response).to have_http_status(:ok)

      doc = Nokogiri::HTML(response.body)
      profile_menu = doc.at_css("#profile-menu")
      expect(profile_menu).not_to be_nil

      # `.//` (not `//`), or Nokogiri ignores profile_menu as context and searches the whole
      # document from its root -- matching this caption anywhere on the page, not just here.
      label = profile_menu.at_xpath(
        ".//span[@class='nav-label'][normalize-space(text())='Nav Collapse Test Parent']"
      )
      li = label&.ancestors("li")&.first
      submenu_ul = li&.at_xpath("./ul")

      expect(submenu_ul).not_to be_nil
      expect(submenu_ul[:class]).not_to include("collapse")
    end
  end
end

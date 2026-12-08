# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpCenter do
  def outline(content)
    content["categories"].map do |category|
      [category["id"], category["articles"].map { |a| [a["id"], Array(a["steps"]).size] }]
    end
  end

  %w[fr en it].each do |locale|
    it "loads #{locale}" do
      content = described_class.content(locale)

      expect(content).to include("title", "coming_soon", "categories")
      expect(content["categories"]).not_to be_empty
    end
  end

  it "accepts a symbol locale" do
    expect(described_class.content(:en)["title"]).to eq("Help center")
  end

  it "falls back to fr for an unknown locale" do
    expect(described_class.content("de")).to eq(described_class.content("fr"))
  end

  it "falls back to fr for a path-traversal-looking value" do
    expect(described_class.content("../x")).to eq(described_class.content("fr"))
    expect(described_class.content("../../database")).to eq(described_class.content("fr"))
  end

  it "keeps the same category ids, article ids and step counts across locales" do
    expected = outline(described_class.content("fr"))

    locales = Dir.glob(Rails.root.join("config/help_center/*.yml")).map { |f| File.basename(f, ".yml") } - ["fr"]
    expect(locales).not_to be_empty
    locales.each do |locale|
      expect(outline(described_class.content(locale))).to eq(expected), "#{locale} drifted from fr"
    end
  end

  describe "placeholder articles" do
    let(:expected_placeholders) do
      %w[
        gerer-les-paiements-d-un-utilisateur gerer-les-paiements-des-utilisateurs
        exporter-les-reglements-format-csv ajouter-un-payeur ajouter-un-payeur-a-un-eleve
      ]
    end

    %w[fr en it].each do |locale|
      it "leaves exactly the 6 planning articles and 5 payment articles as placeholders in #{locale}" do
        categories = described_class.content(locale)["categories"]
        articles = categories.flat_map { |c| c["articles"] }
        placeholder_ids = articles.select { |a| described_class.coming_soon?(a) }.map { |a| a["id"] }
        planning_ids = categories.find { |c| c["id"] == "planning" }["articles"].map { |a| a["id"] }

        expect(placeholder_ids).to match_array(planning_ids + expected_placeholders)
        expect(planning_ids.size).to eq(6)
      end
    end
  end
end

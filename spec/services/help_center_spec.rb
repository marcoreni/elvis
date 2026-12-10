# frozen_string_literal: true

require "rails_helper"

RSpec.describe HelpCenter do
  def outline(content)
    content["categories"].map do |category|
      [category["id"], category["articles"].map { |a| article_outline(a) }]
    end
  end

  def article_outline(article)
    steps = Array(article["steps"]).map { |s| Array(s["paragraphs"]).size }
    [article["id"], article["intro"].present?, steps]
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

  it "keeps the same top-level keys, category and article ids, intro presence and paragraph counts across locales" do
    fr = described_class.content("fr")
    expected = outline(fr)

    locales = Dir.glob(Rails.root.join("config/help_center/*.yml")).map { |f| File.basename(f, ".yml") } - ["fr"]
    expect(locales).not_to be_empty
    locales.each do |locale|
      content = described_class.content(locale)
      expect(content.keys.sort).to eq(fr.keys.sort), "#{locale} top-level keys drifted from fr"
      expect(outline(content)).to eq(expected), "#{locale} drifted from fr"
    end
  end

  describe "placeholder articles" do
    let(:expected_placeholders) { %w[guide-premiers-pas ajouter-un-payeur ajouter-un-payeur-a-un-eleve] }

    %w[fr en it].each do |locale|
      it "leaves exactly the 3 unwritten articles as placeholders in #{locale}" do
        articles = described_class.content(locale)["categories"].flat_map { |c| c["articles"] }
        placeholder_ids = articles.select { |a| described_class.coming_soon?(a) }.map { |a| a["id"] }

        expect(placeholder_ids).to match_array(expected_placeholders)
      end
    end
  end

  describe "freshly written planning and payment articles" do
    let(:written_ids) do
      %w[
        gerer-les-saisons consulter-le-planning-d-un-professeur creer-un-cours
        comment-consulter-le-planning-des-salles-de-cours voir-la-liste-des-cours
        comment-consulter-la-feuille-d-heures-d-un-professeur gerer-les-paiements-d-un-utilisateur
        gerer-les-paiements-des-utilisateurs comment-ajouter-des-types-de-tarifs exporter-les-reglements-format-csv
      ]
    end

    %w[fr en it].each do |locale|
      it "has an intro or steps, never a placeholder, for each of them in #{locale}" do
        articles = described_class.content(locale)["categories"].flat_map { |c| c["articles"] }.index_by { |a| a["id"] }

        written_ids.each do |id|
          article = articles.fetch(id)
          expect(described_class.coming_soon?(article)).to be(false), "#{locale}/#{id} is still a placeholder"
          expect(article["steps"]).to be_present, "#{locale}/#{id} has no steps"
        end
      end
    end

    it "keeps all six planning articles in the planning category, filled in" do
      planning = described_class.content("fr")["categories"].find { |c| c["id"] == "planning" }

      expect(planning["articles"].size).to eq(6)
      expect(planning["articles"].none? { |a| described_class.coming_soon?(a) }).to be(true)
    end
  end
end

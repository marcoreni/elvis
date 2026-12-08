# frozen_string_literal: true

require "rails_helper"

# Regression coverage for two hardcoded French strings found during manual QA: the membership
# line label in the payment summary data (PaymentsController + PaymentHelper) and the default
# availability message on the registration wizard (activities_applications#new /
# #new_for_existing_user). Both always rendered in French regardless of the active locale.
RSpec.describe "Hardcoded French strings from manual QA now respect the active locale", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:season) do
    Season.create!(
      label: "Saison QA i18n",
      start: 3.days.from_now.beginning_of_day,
      end: 10.days.from_now.end_of_day,
      opening_date_for_applications: 30.days.ago,
      opening_date_for_new_applications: 25.days.ago,
      closing_date_for_applications: 1.day.ago,
      is_current: true
    )
  end
  let(:user) do
    FactoryBot.create(:user, email: "qa-i18n-user@example.com", first_name: "Ada", last_name: "Lovelace")
  end

  describe "membership label (models.adhesion.label)" do
    let(:adhesion_price) { AdhesionPrice.create!(label: "Plein tarif", price: 20.0, season: season) }
    let(:adhesion) do
      Adhesion.create!(user: user, season: season, adhesion_price: adhesion_price, is_active: true)
    end

    before { allow(Adhesion).to receive(:enabled).and_return(true) }

    it "has genuinely distinct fr/en copy" do
      expect(I18n.t("models.adhesion.label", name: "X", locale: :fr))
        .not_to eq(I18n.t("models.adhesion.label", name: "X", locale: :en))
    end

    # Private controller method (called from #show's PDF branch and #send_upcoming_payment_mail),
    # so it is driven directly with the instance state it reads.
    describe "PaymentsController#generate_data_for_payment_summary_table" do
      def summary_data
        controller = PaymentsController.new
        controller.instance_variable_set(:@desired_activities, { season.id.to_s => [] })
        controller.instance_variable_set(:@activities_json, [])
        controller.instance_variable_set(:@options, [])
        controller.instance_variable_set(
          :@adhesions,
          [{ "season_id" => season.id, "user_id" => user.id, "adhesion_price_id" => adhesion_price.id,
             "id" => adhesion.id }]
        )
        controller.send(:generate_data_for_payment_summary_table, season.id)
      end

      it "labels the membership in English" do
        I18n.with_locale(:en) do
          labels = summary_data.pluck(:activity)
          expect(labels).to include("Ada Lovelace's membership")
          expect(labels.join).not_to include("Adhésion de")
        end
      end

      it "labels the membership in French" do
        I18n.with_locale(:fr) do
          expect(summary_data.pluck(:activity)).to include("Adhésion de Ada Lovelace")
        end
      end
    end

    describe "PaymentHelper.generate_payer_payment_summary_data" do
      let(:location) { Location.create!(label: "Batiment QA i18n") }
      let(:room) { Room.create!(label: "Salle QA i18n", location: location) }
      let(:activity_ref) do
        FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind), label: "Piano")
      end
      let(:activity) do
        start_time = (season.start + 1.day).change(hour: 10, min: 0)
        ti = TimeInterval.create!(start: start_time, end: start_time + 1.hour, kind: "c", is_validated: true)
        Activity.create!(time_interval: ti, activity_ref: activity_ref, room: room, location: location)
      end

      before do
        Student.create!(user: user, activity: activity)
        adhesion
      end

      it "labels the membership in English" do
        I18n.with_locale(:en) do
          data = PaymentHelper.generate_payer_payment_summary_data(user, season)
          labels = data.select { |d| d[:type] == :adh }.pluck(:activity)
          expect(labels).to eq(["Ada Lovelace's membership"])
        end
      end

      it "labels the membership in French" do
        I18n.with_locale(:fr) do
          data = PaymentHelper.generate_payer_payment_summary_data(user, season)
          expect(data.select { |d| d[:type] == :adh }.pluck(:activity)).to eq(["Adhésion de Ada Lovelace"])
        end
      end
    end
  end

  describe "pack label (models.pack.label)" do
    let(:activity_ref) do
      FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind), label: "Piano")
    end
    let(:pricing_category) { PricingCategory.create!(name: "Pack piano QA", is_a_pack: true) }
    let(:activity_ref_pricing) do
      ActivityRefPricing.create!(
        activity_ref: activity_ref, price: 250.0, pricing_category: pricing_category, from_season: season
      )
    end
    let!(:pack) do
      Pack.create!(user: user, activity_ref_pricing: activity_ref_pricing, season: season, lessons_remaining: 10)
    end
    let(:en_label) { "Ada Lovelace's pack for Piano (#{activity_ref.kind})" }
    let(:fr_label) { "Pack de Ada Lovelace pour Piano (#{activity_ref.kind})" }

    it "has genuinely distinct fr/en copy" do
      args = { name: "X", activity: "Y", kind: "Z" }
      expect(I18n.t("models.pack.label", **args, locale: :fr))
        .not_to eq(I18n.t("models.pack.label", **args, locale: :en))
    end

    describe "PaymentsController#generate_data_for_payment_summary_table" do
      def pack_labels
        controller = PaymentsController.new
        controller.instance_variable_set(:@desired_activities, { season.id.to_s => [] })
        controller.instance_variable_set(:@activities_json, [{ "user" => { "id" => user.id } }])
        controller.instance_variable_set(:@options, [])
        controller.instance_variable_set(:@adhesions, [])
        controller.send(:generate_data_for_payment_summary_table, season.id)
                  .select { |d| d[:packId] == pack.id }.pluck(:activity)
      end

      it "labels the pack in English" do
        I18n.with_locale(:en) { expect(pack_labels).to eq([en_label]) }
      end

      it "labels the pack in French" do
        I18n.with_locale(:fr) { expect(pack_labels).to eq([fr_label]) }
      end
    end

    describe "PaymentHelper.generate_payer_payment_summary_data" do
      before do
        location = Location.create!(label: "Batiment QA i18n pack")
        room = Room.create!(label: "Salle QA i18n pack", location: location)
        start_time = (season.start + 1.day).change(hour: 10, min: 0)
        ti = TimeInterval.create!(start: start_time, end: start_time + 1.hour, kind: "c", is_validated: true)
        activity = Activity.create!(time_interval: ti, activity_ref: activity_ref, room: room, location: location)
        Student.create!(user: user, activity: activity)
      end

      def pack_labels
        PaymentHelper.generate_payer_payment_summary_data(user, season)
                     .select { |d| d[:packId] == pack.id }.pluck(:activity)
      end

      it "labels the pack in English" do
        I18n.with_locale(:en) { expect(pack_labels).to eq([en_label]) }
      end

      it "labels the pack in French" do
        I18n.with_locale(:fr) { expect(pack_labels).to eq([fr_label]) }
      end
    end
  end

  describe "formula labels (models.formule.label / models.formule.included_in)" do
    let(:activity_ref) do
      FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind), label: "Violon")
    end
    let(:formule) do
      f = Formule.new(name: "Duo Instrumental", number_of_items: 1)
      f.save!(validate: false)
      f
    end
    let(:activity_hash) do
      { "id" => 555, "activity_ref" => { "id" => activity_ref.id, "label" => activity_ref.label,
                                         "kind" => activity_ref.kind },
        "intended_nb_lessons" => 1 }
    end
    let(:act_hash) do
      { "activity_id" => 42, "user_id" => user.id, "id" => 7, "activity" => activity_hash,
        "user" => { "id" => user.id, "first_name" => user.first_name, "last_name" => user.last_name },
        "payment_location" => nil }
    end
    let(:des_hash) do
      { "activity_id" => 42, "id" => 999, "formula_id" => formule.id, "prorata" => nil,
        "pricing_category_id" => nil,
        "activity_application" => { "user_id" => user.id, "stopped_at" => nil } }
    end

    # The formula branch of generate_data_for_payment_summary_table is dead code today: desired
    # activities never actually carry a "formula_id" key (the real field is "formule_id"), and even
    # if they did, `Formula.find` would raise (the model is `Formule`) -- see docs/KnownIssues.md.
    # This test drives the branch directly with crafted data and stubs around those unrelated bugs
    # so it can exercise just the label-building logic this fix touches.
    def formula_labels
      controller = PaymentsController.new
      controller.instance_variable_set(:@desired_activities, { season.id.to_s => [des_hash] })
      controller.instance_variable_set(:@activities_json, [act_hash])
      controller.instance_variable_set(:@options, [])
      controller.instance_variable_set(:@adhesions, [])
      allow(controller).to receive(:calculate_formula_price).and_return(123.45)
      stub_const("Formula", Formule)
      controller.send(:generate_data_for_payment_summary_table, season.id).pluck(:activity)
    end

    it "has genuinely distinct fr/en copy" do
      expect(I18n.t("models.formule.label", formula: "X", name: "Y", locale: :fr))
        .not_to eq(I18n.t("models.formule.label", formula: "X", name: "Y", locale: :en))
      expect(I18n.t("models.formule.included_in", activity: "A", kind: "K", formula: "X", locale: :fr))
        .not_to eq(I18n.t("models.formule.included_in", activity: "A", kind: "K", formula: "X", locale: :en))
    end

    it "labels the formula and its included activity in English" do
      I18n.with_locale(:en) do
        labels = formula_labels
        expect(labels).to include("Ada Lovelace's Duo Instrumental formula")
        expect(labels).to include("Violon (#{activity_ref.kind}) - Included in the Duo Instrumental formula")
        expect(labels.join).not_to include("Formule")
        expect(labels.join).not_to include("Inclus dans")
      end
    end

    it "labels the formula and its included activity in French" do
      I18n.with_locale(:fr) do
        labels = formula_labels
        expect(labels).to include("Formule Duo Instrumental de Ada Lovelace")
        expect(labels).to include("Violon (#{activity_ref.kind}) - Inclus dans formule Duo Instrumental")
      end
    end
  end

  # payments/bill.html.erb is a French-only document, so PaymentsController#show's PDF branch
  # pins the label builder to :fr whatever the admin's locale. The PDF itself is not rendered
  # (render is stubbed); only the @data that would feed the template is inspected.
  describe "bill PDF data stays French under an English request locale" do
    let(:admin) { FactoryBot.create(:user, email: "qa-i18n-bill-admin@example.com", is_admin: true) }
    let(:activity_ref) do
      FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind), label: "Piano")
    end

    before do
      pricing_category = PricingCategory.create!(name: "Pack piano QA bill", is_a_pack: true)
      pricing = ActivityRefPricing.create!(
        activity_ref: activity_ref, price: 250.0, pricing_category: pricing_category, from_season: season
      )
      Pack.create!(user: user, activity_ref_pricing: pricing, season: season, lessons_remaining: 10)
      location = Location.create!(label: "Batiment QA i18n bill")
      room = Room.create!(label: "Salle QA i18n bill", location: location)
      start_time = (season.start + 1.day).change(hour: 10, min: 0)
      ti = TimeInterval.create!(start: start_time, end: start_time + 1.hour, kind: "c", is_validated: true)
      activity = Activity.create!(time_interval: ti, activity_ref: activity_ref, room: room, location: location)
      Student.create!(user: user, activity: activity)
      sign_in admin
    end

    it "builds French pack labels for the PDF even when the request locale is en" do
      captured = nil
      allow_any_instance_of(PaymentsController).to receive(:render) do |controller, *|
        captured = controller.instance_variable_get(:@data)
        controller.head :ok
      end

      cookies[:locale] = "en"
      get "/payments/summary/#{user.id}.pdf", params: { season_id: season.id }

      expect(response).to have_http_status(:ok)
      labels = captured.pluck(:activity)
      expect(labels).to include("Pack de Ada Lovelace pour Piano (#{activity_ref.kind})")
      expect(labels.join).not_to include("'s pack for")
    end
  end

  describe "default availability message (controllers.activities_applications.default_availability_message)" do
    let(:fr_message) do
      I18n.t("controllers.activities_applications.default_availability_message", locale: :fr)
    end
    let(:en_message) do
      I18n.t("controllers.activities_applications.default_availability_message", locale: :en)
    end

    def rendered_body
      CGI.unescapeHTML(response.body)
    end

    before do
      season
      Parameter.where(label: "availability_message").destroy_all
    end

    it "has genuinely distinct fr/en copy" do
      expect(fr_message).not_to eq(en_message)
    end

    context "GET /inscriptions/new" do
      before { sign_in user }

      it "renders the English default in an en session" do
        cookies[:locale] = "en"
        get "/inscriptions/new"

        expect(response).to have_http_status(:ok)
        expect(rendered_body).to include(en_message)
        expect(rendered_body).not_to include("Sélectionner plusieurs créneaux")
      end

      it "renders the French default in a fr session" do
        cookies[:locale] = "fr"
        get "/inscriptions/new"

        expect(response).to have_http_status(:ok)
        expect(rendered_body).to include(fr_message)
      end

      it "falls back to the default when the availability_message Parameter is blank" do
        Parameter.create!(label: "availability_message", value_type: "string", value: "")
        cookies[:locale] = "en"
        get "/inscriptions/new"

        expect(rendered_body).to include(en_message)
      end

      it "still prefers the availability_message Parameter over the default" do
        Parameter.create!(label: "availability_message", value_type: "string", value: "Message admin")
        cookies[:locale] = "en"
        get "/inscriptions/new"

        expect(rendered_body).to include("Message admin")
        expect(rendered_body).not_to include(en_message)
      end
    end

    context "GET /inscriptions/new/:user_id/:pre_application_activity_id/:activity_ref_id (new_for_existing_user)" do
      let(:admin) { FactoryBot.create(:user, email: "qa-i18n-admin@example.com", is_admin: true) }

      before do
        next_season = Season.create!(
          label: "Saison QA i18n suivante",
          start: 1.year.from_now.beginning_of_day,
          end: 13.months.from_now.end_of_day,
          opening_date_for_applications: 30.days.ago,
          opening_date_for_new_applications: 25.days.ago,
          closing_date_for_applications: 6.months.from_now
        )
        season.update!(next_season_id: next_season.id)
        sign_in admin
      end

      it "renders the English default in an en session" do
        cookies[:locale] = "en"
        get "/inscriptions/new/#{user.id}/0/0"

        expect(response).to have_http_status(:ok)
        expect(rendered_body).to include(en_message)
        expect(rendered_body).not_to include("Sélectionner plusieurs créneaux")
      end

      it "still prefers the availability_message Parameter over the default" do
        Parameter.create!(label: "availability_message", value_type: "string", value: "Message admin")
        cookies[:locale] = "en"
        get "/inscriptions/new/#{user.id}/0/0"

        expect(rendered_body).to include("Message admin")
        expect(rendered_body).not_to include(en_message)
      end
    end
  end
end

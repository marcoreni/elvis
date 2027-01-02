# frozen_string_literal: true

require "rails_helper"

# Settings, adhesion, discount and payment schedule management is admin-only.
RSpec.describe "Admin-only management actions", type: :request do
  include AuthorizationHelpers

  let(:protected_tables) do
    %w[payment_schedules due_payments payments adhesions discounts failed_payment_imports
       failed_payment_import_reasons payment_schedule_options desired_activities]
  end

  let!(:school) { School.first || School.create!(name: "École") }
  let!(:season) do
    Season.create!(label: "Saison management", start: 1.month.ago, end: 6.months.from_now,
                   opening_date_for_applications: 2.months.ago, opening_date_for_new_applications: 2.months.ago,
                   closing_date_for_applications: 2.months.from_now, is_current: true)
  end

  let!(:admin) { user("admin", is_admin: true) }
  let!(:outsider) { user("outsider") }
  let!(:payer) { user("payer") }
  let!(:teacher) { user("teacher", is_teacher: true) }

  let!(:schedule_status) { PaymentScheduleStatus.create!(label: "En attente de règlement") }
  let!(:schedule) do
    PaymentSchedule.create!(payable_id: payer.id, payable_type: "User", season: season,
                            payment_schedule_status: schedule_status)
  end
  let!(:adhesion) { Adhesion.create!(user: payer, season: season) }
  let!(:coupon) { Coupon.create!(label: "Promo", percent_off: 10) }
  let!(:category) { PricingCategory.create!(name: "Annuel", number_lessons: 30, is_a_pack: false) }
  let!(:reason) { FailedPaymentImportReason.create!(code: "payer_not_found", label: "Payeur introuvable") }
  let!(:failed_import) do
    FailedPaymentImport.create!(first_name: "No", last_name: "Body", amount: 10,
                                failed_payment_import_reason: reason)
  end
  let!(:desired_activity) do
    status = ActivityApplicationStatus.first || ActivityApplicationStatus.create!(label: "En attente")
    application = ActivityApplication.create!(user: payer, season: season, activity_application_status: status)
    DesiredActivity.create!(
      activity_application: application,
      activity_ref: FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind))
    )
  end

  def parameter(label)
    Parameter.find_by(label: label)&.value
  end

  describe "application settings" do
    describe "GET /parameters" do
      def perform = get("/parameters")

      admin_only("index", status: :found) { perform_ok }
    end

    describe "GET /parameters/school" do
      def perform = get("/parameters/school")

      admin_only("school_parameters_edit", status: :found) do
        allow(Holidays::SchoolHolidays).to receive(:fetch_all_zones).and_return([])
        perform_ok
      end
    end

    %w[mails rules_of_procedure csv_export formules teachers].each do |page|
      describe "GET /parameters/#{page}" do
        define_method(:perform) { get("/parameters/#{page}") }

        admin_only("edit page", status: :found) { perform_ok }
      end
    end

    describe "POST /parameters/school" do
      def perform
        post "/parameters/school", params: { schoolName: "Nouvelle", countryCode: "IT", picture: "undefined",
                                             street: "", postalCode: "", city: "", adhesionFee: "5" },
                                   headers: json_headers
      end

      admin_only("school_parameters_update") do
        expect { perform_ok }.to change { school.reload.name }.to("Nouvelle")
      end
    end

    describe "POST /parameters/mails" do
      def perform
        post "/parameters/mails", params: { mail_settings: { address: "smtp.example.com", port: 25 } }, as: :json
      end

      admin_only("mails_parameters_update") do
        expect { perform_ok }.to change { parameter("app.email.address") }.to("smtp.example.com")
      end
    end

    describe "POST /parameters/rules_of_procedure" do
      def perform
        post "/parameters/rules_of_procedure", params: { selected: "URL", rules_url: "https://example.com" },
                                               as: :json
      end

      admin_only("rules_parameters_update") do
        expect { perform_ok }.to change { parameter("school.rules_of_procedure.url") }.to("https://example.com")
      end
    end

    describe "POST /parameters/csv_export" do
      def perform
        post "/parameters/csv_export", params: { csv_settings: { col_sep: ",", encoding: "US-ASCII" } }, as: :json
      end

      admin_only("csv_parameters_update") do
        expect { perform_ok }.to change { parameter("app.csv_export.col_sep") }.to(",")
      end
    end

    describe "POST /parameters/teachers" do
      def perform = post("/parameters/teachers", params: { authorize_teachers: true }, as: :json)

      admin_only("teachers_parameters_update") do
        expect { perform_ok }.to change { parameter("activity_applications.authorize_teachers") }.to("true")
      end
    end

    describe "POST /parameters/formules" do
      def perform = post("/parameters/formules", params: { show_formules: true }, as: :json)

      admin_only("formules_parameters_update") do
        expect { perform_ok }.to change { parameter("activity.show_formules") }.to("true")
      end
    end
  end

  describe "payment settings" do
    describe "GET /parameters/payment_parameters" do
      def perform = get("/parameters/payment_parameters")

      admin_only("index", status: :found) { perform_ok }
    end

    %w[list_status list_methods].each do |action|
      describe "POST /parameters/payment_parameters/#{action}" do
        define_method(:perform) do
          post("/parameters/payment_parameters/#{action}", params: list_params, as: :json)
        end

        admin_only(action) { perform_ok }
      end
    end

    describe "POST /parameters/payment_parameters/show_adhesion" do
      def perform = post("/parameters/payment_parameters/show_adhesion", as: :json)

      admin_only("show_adhesion") { perform_ok }
    end

    describe "POST /parameters/payment_parameters/update_adhesion" do
      def perform
        post "/parameters/payment_parameters/update_adhesion", params: { adhesion: { adhesion_enabled: true } },
                                                               as: :json
      end

      admin_only("update_adhesion") do
        expect { perform_ok }.to change { parameter("adhesion.enabled") }.to("true")
      end
    end
  end

  describe "adhesions" do
    describe "GET /adhesions" do
      def perform = get("/adhesions")

      admin_only("index", status: :found) { perform_ok }
    end

    describe "POST /adhesions/list" do
      def perform = post("/adhesions/list", params: list_params, as: :json)

      admin_only("list") { perform_ok }
    end

    describe "GET /adhesion/new" do
      def perform = get("/adhesion/new")

      admin_only("new", status: :found) { perform_ok }
    end

    describe "GET /adhesions/update_date_unsafe" do
      def perform = get("/adhesions/update_date_unsafe", headers: json_headers)

      admin_only("set_validity_dates") do
        expect { perform_ok }.to change { adhesion.reload.validity_start_date }.from(nil)
      end
    end

    describe "POST /adhesions/:id/update_adhesion_pricing" do
      let!(:price) { AdhesionPrice.create!(label: "Tarif", price: 10, season: season) }

      def perform
        post "/adhesions/#{adhesion.id}/update_adhesion_pricing", params: { adhesion_price_id: price.id }, as: :json
      end

      admin_only("update_adhesion_pricing") do
        expect { perform_ok }.to change { adhesion.reload.adhesion_price_id }.to(price.id)
      end
    end

    describe "POST /adhesions" do
      def perform = post("/adhesions", params: { user_id: outsider.id, validity_start_date: Date.today.to_s })

      admin_only("create", status: :found) do
        expect { perform }.to change(Adhesion, :count).by(1)
      end
    end

    describe "POST /adhesions/:id/reminder" do
      def perform = post("/adhesions/#{adhesion.id}/reminder", as: :json)

      admin_only("reminder") { expect { perform_ok }.to change { adhesion.reload.last_reminder }.from(nil) }
    end

    describe "DELETE /adhesions/:id" do
      def perform = delete("/adhesions/#{adhesion.id}", as: :json)

      admin_only("destroy") { expect { perform_ok }.to change(Adhesion, :count).by(-1) }
    end
  end

  describe "discounts" do
    def discount_params
      { discount: { coupon_id: coupon.id, discountable_type: "DesiredActivity",
                    discountable_id: desired_activity.id } }
    end

    describe "POST /discounts/upsert" do
      def perform = post("/discounts/upsert", params: discount_params, as: :json)

      admin_only("upsert") { expect { perform_ok }.to change(Discount, :count).by(1) }
    end

    describe "DELETE /discounts" do
      let!(:discount) { Discount.create!(coupon: coupon, discountable: desired_activity) }

      def perform = delete("/discounts", params: discount_params, as: :json)

      admin_only("destroy") { expect { perform_ok }.to change(Discount, :count).by(-1) }
    end
  end

  describe "PATCH desired activity pricing" do
    def perform
      post "/desired_activities/#{desired_activity.id}/pricing", params: { pricing_category_id: category.id },
                                                                 as: :json
    end

    admin_only("set_pricing") do
      expect { perform_ok }.to change { desired_activity.reload.pricing_category_id }.to(category.id)
    end
  end

  describe "failed payment imports" do
    describe "GET /payments/failed_imports" do
      def perform = get("/payments/failed_imports")

      admin_only("index", status: :found) { perform_ok }
    end

    describe "GET /payments/failed_imports/create_reasons" do
      def perform = get("/payments/failed_imports/create_reasons", headers: json_headers)

      admin_only("create_reasons") { expect { perform_ok }.to change(FailedPaymentImportReason, :count).by(3) }
    end

    describe "DELETE /payments/failed_imports/delete" do
      def perform = delete("/payments/failed_imports/delete?id=#{failed_import.id}", as: :json)

      admin_only("delete") { expect { perform_ok }.to change(FailedPaymentImport, :count).by(-1) }
    end

    describe "DELETE /payments/failed_imports/many" do
      def perform = delete("/payments/failed_imports/many", params: { targets: [failed_import.id] }, as: :json)

      admin_only("bulkdelete") { expect { perform_ok }.to change(FailedPaymentImport, :count).by(-1) }
    end

    describe "DELETE /payments/failed_imports/reason/:reasonId" do
      def perform = delete("/payments/failed_imports/reason/#{reason.id}", as: :json)

      admin_only("bulkdelete_by_reason") { expect { perform_ok }.to change(FailedPaymentImport, :count).by(-1) }
    end

    describe "POST /payments/failed_imports/import_single" do
      def perform
        post "/payments/failed_imports/import_single",
             params: { id: failed_import.id, due_date: "01/09/2026", cashing_date: "01/09/2026", amount: 10,
                       first_name: "Still", last_name: "Nobody" },
             as: :json
      end

      admin_only("import_single") { perform_ok }
    end
  end

  describe "payment schedules" do
    describe "GET /payment_schedule/:id" do
      let!(:child) { user("child") }
      let!(:child_schedule) do
        PaymentSchedule.create!(payable_id: child.id, payable_type: "User", season: season,
                                payment_schedule_status: schedule_status)
      end
      let!(:family_link) do
        FamilyMemberUser.create!(user_id: payer.id, member_id: child.id, season: season, link: "père")
      end

      def show(target)
        get "/payment_schedule/#{target.id}"
      end

      it "refuses unrelated users and teachers before loading the schedule's content" do
        [outsider, teacher].each do |who|
          sign_in who
          statements = sql_during { show(schedule) }

          expect(response).to redirect_to(root_url)
          expect(statements.grep(/FROM "due_payments"/)).to be_empty
        end
      end

      it "allows the payer, a family member and an admin" do
        [[payer, schedule], [payer, child_schedule], [admin, schedule]].each do |who, target|
          sign_in who
          show(target)

          expect(response).to have_http_status(:ok)
        end
      end
    end

    describe "POST /payments/schedule" do
      def perform
        post "/payments/schedule",
             params: { schedule: { payer: { id: payer.id, class_name: "User" }, season_id: season.id,
                                   duePayments: [] } },
             as: :json
      end

      admin_only("create") { expect { perform_ok }.to change(PaymentSchedule, :count).by(1) }
    end

    describe "POST /payment_schedules/:id/change_owner/:user_id" do
      def perform = post("/payment_schedules/#{schedule.id}/change_owner/#{outsider.id}", as: :json)

      admin_only("change_owner") do
        expect { perform_ok }.to change { PaymentSchedule.where(payable_id: outsider.id).count }.by(1)
      end
    end

    describe "PATCH /payment_schedules/location" do
      let!(:location) { Location.create!(label: "Site") }

      def perform
        patch "/payment_schedules/location", params: { locationId: location.id, schedulesIds: [schedule.id] },
                                             as: :json
      end

      admin_only("change_location") do
        expect { perform_ok }.to change { schedule.reload.location_id }.to(location.id)
      end
    end

    describe "PATCH /payment_schedule/:id" do
      let!(:other_status) { PaymentScheduleStatus.create!(label: "Réglé") }

      def perform
        patch "/payment_schedule/#{schedule.id}", params: { schedule_status_id: other_status.id }, as: :json
      end

      admin_only("update") do
        expect { perform_ok }.to change { schedule.reload.payment_schedule_status_id }.to(other_status.id)
      end
    end

    describe "DELETE /payment_schedule/:id" do
      def perform = delete("/payment_schedule/#{schedule.id}", as: :json)

      admin_only("destroy") { expect { perform_ok }.to change(PaymentSchedule, :count).by(-1) }
    end
  end

  describe "payment schedule options" do
    def option(index, label)
      PaymentScheduleOptions.create!(label: label, index: index, payments_number: 1, payments_months: [1],
                                     available_payments_days: [5], pricing_category_id: category.id)
    end

    let!(:first_option) { option(1, "Premier") }
    let!(:second_option) { option(2, "Second") }

    def option_params(label)
      { payment_schedule_option: { label: label, payments_number: 1, payments_months: [1],
                                   available_payments_days: [5], pricing_category_id: category.id } }
    end

    describe "GET /payment_schedule_options" do
      it "stays open to users choosing their payment terms" do
        sign_in payer
        get "/payment_schedule_options", headers: json_headers

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)["data"].size).to eq(2)
      end
    end

    describe "GET /payment_schedule_options/new" do
      def perform = get("/payment_schedule_options/new")

      admin_only("new", status: :found) { perform_ok }
    end

    describe "GET /payment_schedule_options/:id/edit" do
      def perform = get("/payment_schedule_options/#{first_option.id}/edit")

      admin_only("edit", status: :found) { perform_ok }
    end

    describe "POST /payment_schedule_options" do
      def perform = post("/payment_schedule_options", params: option_params("Nouveau"), as: :json)

      admin_only("create") { expect { perform_ok }.to change(PaymentScheduleOptions, :count).by(1) }
    end

    describe "PATCH /payment_schedule_options/:id" do
      def perform = patch("/payment_schedule_options/#{first_option.id}", params: option_params("Modifié"), as: :json)

      admin_only("update") { expect { perform_ok }.to change { first_option.reload.label }.to("Modifié") }
    end

    describe "DELETE /payment_schedule_options/:id" do
      def perform = delete("/payment_schedule_options/#{first_option.id}", as: :json)

      admin_only("destroy") { expect { perform_ok }.to change(PaymentScheduleOptions, :count).by(-1) }
    end

    describe "POST /payment_schedule_options/activated" do
      def perform = post("/payment_schedule_options/activated", params: { activated: true }, as: :json)

      admin_only("change_activated_param") do
        expect { perform_ok }.to change { parameter("payment_terms.activated") }.to("true")
      end
    end

    describe "POST /payment_schedule_options/display_text" do
      def perform = post("/payment_schedule_options/display_text", params: { display_text: "Texte" }, as: :json)

      admin_only("change_term_display_text_param") do
        expect { perform_ok }.to change { parameter("payment_step.display_text") }.to("Texte")
      end
    end

    describe "POST /payment_schedule_options/move_up" do
      def perform = post("/payment_schedule_options/move_up", params: { id: second_option.id }, as: :json)

      admin_only("move_up") { expect { perform_ok }.to change { second_option.reload.index }.to(1) }
    end

    describe "POST /payment_schedule_options/move_down" do
      def perform = post("/payment_schedule_options/move_down", params: { id: first_option.id }, as: :json)

      admin_only("move_down") { expect { perform_ok }.to change { first_option.reload.index }.to(2) }
    end
  end
end

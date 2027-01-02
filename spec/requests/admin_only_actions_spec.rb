# frozen_string_literal: true

require "rails_helper"
# Registers `render csv:`, which the app only requires from ActivityRefController.
require "elvis/csv_responder"

# Billing, pricing and user-export actions are admin-only. A refused request must not have read or
# written anything it targets.
RSpec.describe "Admin-only actions", type: :request do
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  let(:protected_tables) do
    %w[payments due_payments payment_schedules students adhesions desired_activities coupons
       pricing_categories activity_ref_pricings failed_payment_imports failed_payment_import_reasons
       time_intervals plannings telephones addresses organizations]
  end

  let!(:statuses) do
    [PaymentStatus, DuePaymentStatus].each do |model|
      model::BUILTIN_IDS.each do |id|
        model.find_or_create_by!(id: id) { |status| status.assign_attributes(label: "S#{id}", color: "#000") }
      end
    end
  end
  let!(:payment_method) do
    PaymentMethod.find_or_create_by!(id: PaymentMethod::CHECK_ID) { |method| method.label = "Chèque" }
  end
  let!(:school) { School.first || School.create!(name: "École") }

  let!(:season) do
    Season.create!(label: "Saison admin only", start: 1.month.ago, end: 6.months.from_now,
                   opening_date_for_applications: 2.months.ago, opening_date_for_new_applications: 2.months.ago,
                   closing_date_for_applications: 2.months.from_now, is_current: true)
  end

  def user(name, **attributes)
    FactoryBot.create(:user, email: "admin-only-#{name}@example.com", first_name: name.capitalize,
                             last_name: "AdminOnly", **attributes)
  end

  let!(:admin) { user("admin", is_admin: true) }
  let!(:outsider) { user("outsider") }
  let!(:payer) { user("payer") }
  let!(:teacher) { user("teacher", is_teacher: true) }

  let!(:schedule) do
    PaymentSchedule.create!(payable_id: payer.id, payable_type: "User", season: season,
                            payment_schedule_status: PaymentScheduleStatus.create!(label: "En attente de règlement"))
  end

  def due_payment(**attributes)
    DuePayment.create!(payment_schedule: schedule, amount: 100, operation: "+", number: 1,
                       previsional_date: Date.yesterday, payment_method_id: payment_method.id,
                       due_payment_status_id: DuePaymentStatus::UNPAID_ID, **attributes)
  end

  let!(:due) { due_payment }
  let!(:payment) do
    Payment.create!(due_payment: due, payable_id: payer.id, amount: 100, operation: "+",
                    cashing_date: Date.yesterday, payment_method_id: payment_method.id,
                    payment_status_id: PaymentStatus::UNPAID_ID)
  end

  let!(:coupon) { Coupon.create!(label: "Promo", percent_off: 10) }
  let!(:category) { PricingCategory.create!(name: "Annuel", number_lessons: 30, is_a_pack: false) }
  let!(:activity_ref) do
    FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind))
  end
  let!(:ref_pricing) do
    ActivityRefPricing.create!(activity_ref: activity_ref, pricing_category: category, price: 200,
                               from_season_id: season.id, to_season_id: season.id)
  end

  def json_headers
    { "Accept" => "application/json" }
  end

  def list_params
    { filtered: [], sorted: { id: "id", desc: false }, page: 0, pageSize: 10 }
  end

  def sql_during(&block)
    statements = []
    subscriber = ->(*, payload) { statements << payload[:sql] unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record", &block)
    statements
  end

  def expect_refused(who, status: :forbidden)
    sign_in who
    statements = sql_during { perform }

    expect(response).to have_http_status(status)
    expect(statements.grep(/\b(FROM|JOIN|INTO|UPDATE) "?(#{protected_tables.join('|')})\b/)).to be_empty
    expect(enqueued_jobs.map { |job| job[:job] }).not_to include(ActionMailer::DeliveryJob)
  end

  # `perform` is the request under test. Refusals cover an unrelated user and the owner of the
  # targeted records: owning them grants no billing action.
  def self.admin_only(description, status: :forbidden, &example)
    describe description do
      it "refuses an unrelated user" do
        expect_refused(outsider, status: status)
      end

      it "refuses the payer of the records" do
        expect_refused(payer, status: status)
      end

      it "refuses a teacher" do
        expect_refused(teacher, status: status)
      end

      it "allows an admin" do
        sign_in admin
        instance_exec(&example)
      end
    end
  end

  def perform_ok
    perform
    expect(response).to be_successful, -> { "#{response.status} #{response.body.first(300)}" }
  end

  describe "payments" do
    describe "GET /payments" do
      def perform = get("/payments")

      admin_only("page", status: :found) { perform_ok }
    end

    describe "POST /payments" do
      def perform
        post "/payments", params: { payment: { amount: 5, operation: "+", due_payment_id: due.id,
                                               payment_method_id: payment_method.id,
                                               payer: { id: payer.id, class_name: "User" } } }, as: :json
      end

      admin_only("create") { expect { perform_ok }.to change(Payment, :count).by(1) }
    end

    describe "PATCH /payments/:id" do
      def perform
        patch "/payments/#{payment.id}", params: { payment: { id: payment.id, due_payment_id: 0,
                                                              payment_method_id: 0, amount: 7 } }, as: :json
      end

      admin_only("update") { expect { perform_ok }.to change { payment.reload.amount }.to(7) }
    end

    describe "DELETE /payments/:id" do
      def perform = delete("/payments/#{payment.id}", as: :json)

      admin_only("destroy") { expect { perform_ok }.to change(Payment, :count).by(-1) }
    end

    describe "student and desired activity settings" do
      let!(:activity) do
        location = Location.create!(label: "Site")
        Activity.create!(activity_ref: activity_ref, location: location,
                         room: Room.create!(label: "Salle", location: location),
                         time_interval: TimeInterval.create!(start: 1.day.from_now,
                                                             end: 1.day.from_now + 1.hour, kind: "c"))
      end
      let!(:student) { Student.create!(user: payer, activity: activity, payment_location: "lh") }
      let!(:desired_activity) do
        application = ActivityApplication.create!(user: payer, season: season,
                                                  activity_application_status: ActivityApplicationStatus.first ||
                                                    ActivityApplicationStatus.create!(label: "En attente"))
        DesiredActivity.create!(activity_application: application, activity_ref: activity_ref)
      end

      describe "POST /payments/frequency" do
        def perform
          post "/payments/frequency", params: { activity: desired_activity.id, frequency: 3 }, as: :json
        end

        admin_only("update_frequency") do
          expect { perform_ok }.to change { desired_activity.reload.payment_frequency }.to(3)
        end
      end

      describe "PATCH /payments/location/:id/:location" do
        def perform = patch("/payments/location/#{student.id}/xy", as: :json)

        admin_only("update_location") do
          expect { perform_ok }.to change { student.reload.payment_location }.to("xy")
        end
      end

      describe "POST /payments/method" do
        def perform
          post "/payments/method", params: { activity: student.id, payment_method_id: payment_method.id },
                                   as: :json
        end

        admin_only("update_method") do
          expect { perform_ok }.to change { student.reload.payment_method_id }.to(payment_method.id)
        end
      end
    end

    describe "GET /update_payment_unsafe" do
      def perform = get("/update_payment_unsafe", headers: json_headers)

      # Both model methods are stubbed: the action itself is broken (no Payment#payable).
      admin_only("update_payers") do
        expect(Payment).to receive(:update_payer)
        without_partial_double_verification { expect(PaymentSchedule).to receive(:update_payer) }
        perform_ok
      end
    end

    describe "POST /payments/list" do
      def perform = post("/payments/list", params: list_params, as: :json)

      admin_only("list") { perform_ok }
    end

    describe "GET /payments/export" do
      def perform = get("/payments/export.csv", params: { list: [payment.id].to_json })

      admin_only("export_selected") { perform_ok }
    end

    describe "POST /payments/checklist" do
      def perform = post("/payments/checklist", params: list_params, as: :json)

      admin_only("checklist") { perform_ok }
    end

    describe "POST /payments/check_status" do
      def perform = post("/payments/check_status", params: { id: payment.id, check_status: true }, as: :json)

      admin_only("check_status") { expect { perform_ok }.to change { payment.reload.check_status }.to(true) }
    end

    describe "POST /payments/bulkedit" do
      def perform = post("/payments/bulkedit", params: { targets: [payment.id], amount: 12 }, as: :json)

      admin_only("bulkedit") { expect { perform_ok }.to change { payment.reload.amount }.to(12) }
    end

    describe "DELETE /payments/bulkdelete" do
      def perform = delete("/payments/bulkdelete", params: { targets: [payment.id] }, as: :json)

      admin_only("bulkdelete") { expect { perform_ok }.to change(Payment, :count).by(-1) }
    end

    describe "POST /payments/import_file" do
      def perform
        csv = Tempfile.new(["bank", ".csv"])
        csv.write("Date d’échéance;Statut échéance;Date d’opération;Montant en €;Prénom OU SIREN;" \
                  "Nom OU Raisons Sociale\n01/09/26;Exécutée;01/09/26;10,00;Nobody;Unknown\n")
        csv.close
        post "/payments/import_file", params: { file: Rack::Test::UploadedFile.new(csv.path, "text/csv") },
                                      headers: json_headers
      end

      admin_only("import_file") { expect { perform_ok }.to change(FailedPaymentImport, :count).by(1) }
    end

    describe "POST /payments/edit_status" do
      def perform
        post "/payments/edit_status", params: { id: payment.id, status: PaymentStatus::PAID_ID }, as: :json
      end

      admin_only("edit_status") do
        expect { perform_ok }.to change { payment.reload.payment_status_id }.to(PaymentStatus::PAID_ID)
      end
    end

    describe "POST /payments/send_reglement_mail" do
      def perform = post("/payments/send_reglement_mail", params: { targets: [payment.id] }, as: :json)

      admin_only("send_reglement_mail") do
        expect { perform_ok }.to have_enqueued_job(ActionMailer::DeliveryJob)
      end
    end

    describe "POST /payments/send_upcoming_payment_mail" do
      def perform
        post "/payments/send_upcoming_payment_mail", params: { user_id: payer.id, season_id: season.id },
                                                     as: :json
      end

      admin_only("send_upcoming_payment_mail") do
        expect(EventHandler.notification.upcoming_payment).to receive(:trigger)
        perform_ok
      end
    end
  end

  describe "due payments" do
    describe "POST /due_payments" do
      def perform
        post "/due_payments", params: { season_id: season.id,
                                        due_payment: { payment_schedule_id: schedule.id, amount: 20,
                                                       previsional_date: Date.tomorrow,
                                                       payment_method_id: payment_method.id } }, as: :json
      end

      admin_only("create") { expect { perform_ok }.to change(DuePayment, :count).by(1) }
    end

    describe "PATCH /due_payments/:id" do
      def perform = patch("/due_payments/#{due.id}", params: { due_payment: { amount: 30 } }, as: :json)

      admin_only("update") { expect { perform_ok }.to change { due.reload.amount }.to(30) }
    end

    describe "DELETE /due_payment/:id" do
      def perform = delete("/due_payment/#{due.id}", as: :json)

      admin_only("destroy") { expect { perform_ok }.to change(DuePayment, :count).by(-1) }
    end

    describe "POST /schedule/:id/generate_payments" do
      let!(:unpaid_due) { due_payment(number: 2) }

      def perform = post("/schedule/#{schedule.id}/generate_payments", params: { targets: [unpaid_due.id] }, as: :json)

      admin_only("generate_payments") { expect { perform_ok }.to change(Payment, :count).by(1) }
    end

    describe "POST /due_payments/list" do
      def perform = post("/due_payments/list", params: list_params, as: :json)

      admin_only("list") { perform_ok }
    end

    describe "POST /due_payments/send_payment_mail" do
      def perform = post("/due_payments/send_payment_mail", params: { targets: [due.id] }, as: :json)

      admin_only("send_payment_mail") do
        expect { perform_ok }.to have_enqueued_job(ActionMailer::DeliveryJob)
      end
    end

    describe "POST /due_payments/bulkedit/user" do
      def perform
        post "/due_payments/bulkedit/user", params: { targets: [due.id], due_payment: { amount: 55 } }, as: :json
      end

      admin_only("bulkedit (user)") { expect { perform_ok }.to change { due.reload.amount }.to(55) }
    end

    describe "POST /due_payments/bulkedit/general" do
      def perform
        post "/due_payments/bulkedit/general",
             params: { targets: "all", filter: { filtered: [] }, due_payment: { amount: 56 } }, as: :json
      end

      admin_only("bulkedit (filtered list)") { expect { perform_ok }.to change { due.reload.amount }.to(56) }
    end

    describe "DELETE /due_payments/bulkdelete" do
      def perform = delete("/due_payments/bulkdelete", params: { targets: [due.id] }, as: :json)

      admin_only("bulkdelete") { expect { perform_ok }.to change(DuePayment, :count).by(-1) }
    end

    describe "POST /due_payments/edit_status" do
      def perform
        post "/due_payments/edit_status", params: { id: due.id, status: DuePaymentStatus::PAID_ID }, as: :json
      end

      admin_only("edit_status") do
        expect { perform_ok }.to change { due.reload.due_payment_status_id }.to(DuePaymentStatus::PAID_ID)
      end
    end

    describe "GET /due_payments/renumber" do
      let!(:unnumbered) { due_payment(number: nil) }

      def perform = get("/due_payments/renumber", headers: json_headers)

      admin_only("renumber") { expect { perform_ok }.to change { unnumbered.reload.number }.from(nil) }
    end

    describe "GET /due_payments/export" do
      def perform = get("/due_payments/export.csv", params: { list: [due.id].to_json })

      admin_only("export_selected") { perform_ok }
    end
  end

  describe "coupons" do
    describe "GET /coupons" do
      def perform = get("/coupons.json")

      admin_only("index") { perform_ok }
    end

    describe "POST /coupons/list" do
      def perform = post("/coupons/list", params: list_params, as: :json)

      admin_only("list") { perform_ok }
    end

    describe "POST /coupons" do
      def perform = post("/coupons", params: { label: "Free", percent_off: 100 }, as: :json)

      admin_only("create") { expect { perform_ok }.to change(Coupon, :count).by(1) }
    end

    describe "PATCH /coupons/:id" do
      def perform = patch("/coupons/#{coupon.id}", params: { label: "Renamed" }, as: :json)

      admin_only("update") { expect { perform_ok }.to change { coupon.reload.label }.to("Renamed") }
    end

    describe "DELETE /coupons/:id" do
      def perform = delete("/coupons/#{coupon.id}", as: :json)

      admin_only("destroy") { expect { perform_ok }.to change(Coupon, :count).by(-1) }
    end
  end

  describe "pricing categories" do
    let!(:unused_category) { PricingCategory.create!(name: "Libre", number_lessons: 1, is_a_pack: false) }

    describe "GET /pricing_categories" do
      def perform = get("/pricing_categories.json")

      admin_only("index") { perform_ok }
    end

    describe "POST /pricing_categories/list" do
      def perform = post("/pricing_categories/list", params: list_params, as: :json)

      admin_only("list") { perform_ok }
    end

    describe "POST /pricing_categories" do
      def perform = post("/pricing_categories", params: { name: "New", number_lessons: 5 }, as: :json)

      admin_only("create") { expect { perform_ok }.to change(PricingCategory, :count).by(1) }
    end

    describe "PATCH /pricing_categories/:id" do
      def perform
        patch "/pricing_categories/#{category.id}",
              params: { name: "Renamed", number_lessons: 30, is_a_pack: false }, as: :json
      end

      admin_only("update") { expect { perform_ok }.to change { category.reload.name }.to("Renamed") }
    end

    describe "DELETE /pricing_categories/:id" do
      def perform = delete("/pricing_categories/#{unused_category.id}", as: :json)

      admin_only("destroy") { expect { perform_ok }.to change(PricingCategory, :count).by(-1) }
    end
  end

  describe "activity ref pricings" do
    def pricing_params(**extra)
      { activity_ref_id: activity_ref.id, name: { value: category.id }, fromSeason: { value: season.id },
        toSeason: { value: season.id }, price: "250", **extra }
    end

    describe "GET /activity_ref_pricing" do
      def perform = get("/activity_ref_pricing")

      # The action has no template, so reaching that error shows the admin got through.
      admin_only("index", status: :found) do
        expect { perform }.to raise_error(ActionController::MissingExactTemplate)
      end
    end

    describe "POST /activity_ref_pricings/list" do
      def perform
        post "/activity_ref_pricings/list", params: list_params.merge(activity_ref_id: activity_ref.id), as: :json
      end

      admin_only("list") { perform_ok }
    end

    describe "GET /activity_ref_pricings/get_seasons_and_pricing_categories" do
      def perform = get("/activity_ref_pricings/get_seasons_and_pricing_categories.json")

      admin_only("seasons_and_pricing_categories") { perform_ok }
    end

    describe "POST /activity_ref_pricings" do
      let!(:other_category) { PricingCategory.create!(name: "Autre", number_lessons: 2, is_a_pack: false) }

      def perform
        post "/activity_ref_pricings", params: pricing_params(name: { value: other_category.id }), as: :json
      end

      admin_only("create") { expect { perform_ok }.to change(ActivityRefPricing, :count).by(1) }
    end

    describe "PUT /activity_ref_pricings/:id" do
      def perform = put("/activity_ref_pricings/#{ref_pricing.id}", params: pricing_params, as: :json)

      admin_only("update") { expect { perform_ok }.to change { ref_pricing.reload.price }.to(250) }
    end

    describe "DELETE /activity_ref_pricings/:id" do
      def perform = delete("/activity_ref_pricings/#{ref_pricing.id}", as: :json)

      admin_only("destroy") { expect { perform_ok }.to change(ActivityRefPricing, :count).by(-1) }
    end
  end

  describe "user exports and hours sheets" do
    let!(:planning) { teacher.planning || Planning.create!(user: teacher) }

    describe "POST /users/simple_list" do
      def perform = post("/users/simple_list", as: :json)

      admin_only("simple_list") do
        perform_ok
        expect(JSON.parse(response.body)["users"].map { |u| u["id"] }).to include(payer.id)
      end
    end

    describe "GET /users/:id/hours_sheet" do
      def perform = get("/users/#{teacher.id}/hours_sheet")

      admin_only("hours_sheet", status: :found) { perform_ok }
    end

    describe "GET /users/:id/hours_sheet/:year-:month" do
      def perform = get("/users/#{teacher.id}/hours_sheet/2026-9", headers: json_headers)

      admin_only("hours_sheet_data") { perform_ok }
    end
  end
end

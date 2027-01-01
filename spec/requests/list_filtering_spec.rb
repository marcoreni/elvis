# frozen_string_literal: true

require "rails_helper"
# Registers `render csv:`, which the app only requires from ActivityRefController.
require "elvis/csv_responder"

# List/filter endpoints take filter names, values and sort keys from the client: names come from an
# allow-list, values are bound, and authorization runs before the list is queried.
RSpec.describe "List endpoint filtering and sorting", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:hostile) { "x' OR '1'='1" }
  let(:hostile_name) { "1=1) OR (1=1" }

  let!(:season) do
    Season.create!(label: "Saison list filtering", start: 1.month.ago, end: 6.months.from_now,
                   opening_date_for_applications: 2.months.ago, opening_date_for_new_applications: 2.months.ago,
                   closing_date_for_applications: 2.months.from_now, is_current: true)
  end
  let(:admin) do
    FactoryBot.create(:user, email: "list-filtering-admin@example.com", is_admin: true,
                             first_name: "Root", last_name: "Admin", adherent_number: 1)
  end
  let(:outsider) do
    FactoryBot.create(:user, email: "list-filtering-outsider@example.com",
                             first_name: "Out", last_name: "Sider", adherent_number: 2)
  end

  def activity_ref(**attributes)
    FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind), **attributes)
  end

  def json
    JSON.parse(response.body)
  end

  def list(path, filtered: [], sorted: { id: "id", desc: false }, **extra)
    post path, params: { filtered: filtered, sorted: sorted, page: 0, pageSize: 50, **extra }, as: :json
  end

  def sql_during(&block)
    statements = []
    subscriber = ->(*, payload) { statements << payload[:sql] }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record", &block)
    statements
  end

  # A refused request must not have run anything against the listed table.
  def expect_refused_before_querying(table, &block)
    statements = sql_during(&block)

    expect(response).to have_http_status(:forbidden)
    expect(statements.grep(/FROM "?#{table}"?/)).to be_empty unless table == "users"
    expect(statements.grep(/ILIKE|LIKE '/i)).to be_empty
  end

  describe "users" do
    let!(:alice) do
      FactoryBot.create(:user, email: "alice@example.com", first_name: "Alice", last_name: "Martin",
                               adherent_number: 10)
    end
    let!(:bob) do
      FactoryBot.create(:user, email: "bob@example.com", first_name: "Bob", last_name: "Durand",
                               is_teacher: true, adherent_number: 11)
    end

    before { sign_in admin }

    def ids
      json["users"].map { |u| u["id"] }
    end

    it "keeps the filters and sorts used by the UI" do
      list "/users/list", filtered: [{ id: "last_name", value: "mar" }], sorted: { id: "adherent_number", desc: true }
      expect(ids).to eq([alice.id])

      list "/users/list", filtered: [{ id: "first_name", value: "bo" }], sorted: { id: "birthday", desc: false }
      expect(ids).to eq([bob.id])

      list "/users/list", filtered: [{ id: "role", value: "teacher" }]
      expect(ids).to eq([bob.id])

      list "/users/list", filtered: [{ id: "role", value: "admin" }]
      expect(ids).to eq([admin.id])

      list "/users/list", filtered: [{ id: "id", value: alice.id.to_s }, { id: "attached", value: "true" }]
      expect(ids).to eq([alice.id])

      list "/users/list", sorted: { id: "last_name", desc: false }
      expect(ids.first).to eq(admin.id)
    end

    it "ignores unknown filter names and sort keys" do
      list "/users/list", filtered: [{ id: hostile_name, value: "a" }, { id: "encrypted_password", value: "$2a" }],
                          sorted: { id: "authentication_token", desc: false }

      expect(response).to have_http_status(:ok)
      expect(ids).to include(alice.id, bob.id, admin.id)
    end

    it "treats values and LIKE wildcards literally" do
      [hostile, "%", "_"].each do |value|
        list "/users/list", filtered: [{ id: "last_name", value: value }]
        expect(ids).to be_empty
      end
    end

    it "refuses a non-admin before querying, as JSON and CSV" do
      sign_in outsider

      expect_refused_before_querying("users") do
        list "/users/list", filtered: [{ id: "last_name", value: "a" }]
      end

      post "/users/list.csv", params: { filtered: [] }, as: :json
      expect(response).not_to have_http_status(:ok)
      expect(response.body).not_to include(alice.last_name)
    end
  end

  describe "payment schedules (users)" do
    let!(:student) do
      FactoryBot.create(:user, email: "student@example.com", first_name: "Zoe", last_name: "Petit",
                               birthday: 30.years.ago)
    end

    before do
      application = ActivityApplication.create!(
        user: student, season: season,
        activity_application_status: ActivityApplicationStatus.create!(label: "Reçue")
      )
      DesiredActivity.create!(activity_application: application, activity_ref: activity_ref,
                              is_validated: true)
      sign_in admin
    end

    def schedules(name: nil, sorted: { id: "name", desc: false })
      filtered = [{ id: "season", value: season.id }]
      filtered << { id: "name", value: name } if name
      list "/users/payment_schedules", filtered: filtered, sorted: sorted
    end

    it "filters by name and sorts by name" do
      schedules name: "zo"
      expect(json["users"].map { |u| u["id"] }).to eq([student.id])
    end

    it "neutralises a hostile value and sort key" do
      schedules name: hostile
      expect(json["users"]).to be_empty

      schedules sorted: { id: "name || (SELECT pg_sleep(5))", desc: false }
      expect(response).to have_http_status(:ok)
    end

    it "refuses a non-admin before querying" do
      sign_in outsider

      expect_refused_before_querying("users") { schedules name: "zo" }
    end
  end

  describe "absences of a user" do
    let(:pupil) { FactoryBot.create(:user, email: "pupil@example.com", first_name: "Pu", last_name: "Pil") }
    let(:teacher) do
      FactoryBot.create(:user, email: "prof@example.com", first_name: "Marie", last_name: "Curie", is_teacher: true)
    end

    before do
      interval = TimeInterval.create!(start: 2.days.ago, end: 2.days.ago + 1.hour, kind: "c")
      location = Location.create!(label: "Centre")
      room = Room.create!(label: "Salle 1", location: location, floor: 0)
      activity = Activity.create!(activity_ref: activity_ref(label: "Piano"), time_interval: interval,
                                  room: room, location: location)
      TeachersActivity.create!(activity: activity, teacher: teacher, is_main: true)
      instance = ActivityInstance.create!(activity: activity, time_interval: interval, room: room,
                                          location: location)
      TeachersActivityInstance.create!(activity_instance: instance, teacher: teacher, is_main: true)
      StudentAttendance.create!(user: pupil, activity_instance: instance, attended: 0)
    end

    def absences(filtered, user: pupil)
      list "/users/#{user.id}/absences_list", filtered: filtered, sorted: { id: "date", desc: true },
                                              sid: season.id
    end

    it "filters by teacher and activity" do
      sign_in admin

      absences [{ id: "teacher", value: "cur" }, { id: "activity", value: "pia" }]

      expect(json["data"].size).to eq(1)
    end

    it "neutralises hostile values" do
      sign_in admin

      %w[teacher activity].each do |name|
        absences [{ id: name, value: hostile }]
        expect(json["data"]).to be_empty
      end
    end

    it "refuses a user who can't read the account" do
      sign_in outsider

      expect_refused_before_querying("student_attendances") { absences [] }
    end

    it "lets a user read their own absences" do
      sign_in pupil

      absences []

      expect(response).to have_http_status(:ok)
    end
  end

  describe "hours sheet" do
    let(:teacher) do
      FactoryBot.create(:user, email: "hours@example.com", is_teacher: true).tap do |user|
        Planning.find_or_create_by!(user: user)
      end
    end

    before { sign_in admin }

    it "accepts a year and month" do
      get "/users/#{teacher.id}/hours_sheet/2026-10"

      expect(response).to have_http_status(:ok)
    end

    it "never puts the raw parameters in SQL" do
      hostile = "10' OR '1'='1"

      statements = sql_during { get "/users/#{teacher.id}/hours_sheet/2026-#{ERB::Util.url_encode(hostile)}" }

      expect(statements.grep(/'1'='1/)).to be_empty
    end

    it "rejects an impossible month" do
      get "/users/#{teacher.id}/hours_sheet/2026-abc"

      expect(response).to have_http_status(:bad_request)
    end
  end

  describe "payments" do
    let(:payer) do
      FactoryBot.create(:user, email: "payer@example.com", first_name: "Paul", last_name: "Payeur",
                               adherent_number: 77)
    end
    let(:schedule) do
      PaymentSchedule.create!(user: payer, payable_type: "User", season: season,
                              payment_schedule_status: PaymentScheduleStatus.create!(label: "En attente"))
    end
    let(:location) { Location.create!(label: "Centre") }
    let!(:due_payment) do
      DuePayment.create!(payment_schedule: schedule, amount: 42.5, operation: "+", previsional_date: Date.today,
                         number: 1, location: location, due_payment_status_id: DuePaymentStatus::UNPAID_ID)
    end
    let!(:check_method) { PaymentMethod.find_by(id: 2) || PaymentMethod.create!(id: 2, label: "Chèque") }
    let!(:payment) do
      Payment.create!(due_payment: due_payment, amount: 42.5, operation: "+", payable_id: payer.id,
                      payable_type: "User", payment_method: check_method, location: location,
                      check_number: "123456", cashing_date: Date.today)
    end

    before { sign_in admin }

    # A second payer whose last name is `last_name`, with one due payment and one payment.
    def decoy_payment(last_name)
      decoy = FactoryBot.create(:user, email: "decoy@example.com", first_name: "Decoy", last_name: last_name)
      decoy_schedule = PaymentSchedule.create!(user: decoy, payable_type: "User", season: season,
                                               payment_schedule_status: schedule.payment_schedule_status)
      due = DuePayment.create!(payment_schedule: decoy_schedule, amount: 1, operation: "+",
                               previsional_date: Date.today, number: 1,
                               due_payment_status_id: DuePaymentStatus::UNPAID_ID)
      Payment.create!(due_payment: due, amount: 1, operation: "+", payable_id: decoy.id, payable_type: "User",
                      payment_method: check_method, cashing_date: Date.today)
    end

    describe "POST /payments/list" do
      def payments(filtered = [], sorted: { id: "cashing_date" })
        list "/payments/list.json", filtered: filtered, sorted: sorted
        json["payments"].map { |p| p["id"] }
      end

      it "keeps the filters used by the UI" do
        [
          { id: "users.last_name", value: "pay" },
          { id: "location_id", value: location.id.to_s },
          { id: "amount", value: "42" },
          { id: "payment_method_id", value: "2" },
          { id: "number", value: "f" },
          { id: "season_id", value: season.id },
          { id: "cashing_date", value: { start: 1.day.ago.to_date, end: Date.tomorrow } }
        ].each do |filter|
          expect(payments([filter])).to eq([payment.id]), filter.inspect
        end
      end

      it "keeps the sort keys used by the UI" do
        %w[number payment_status_id cashing_date users.last_name location_id].each do |key|
          expect(payments(sorted: { id: key, desc: true })).to eq([payment.id]), key
        end
      end

      it "neutralises hostile values, names and sort keys" do
        expect(payments([{ id: "users.last_name", value: hostile }])).to be_empty
        expect(payments([{ id: "amount", value: hostile }])).to be_empty
        expect(payments([{ id: "location_id", value: "0 OR 1=1" }])).to eq([payment.id])
        expect(payments([{ id: hostile_name, value: "1" }])).to eq([payment.id])
        expect(payments(sorted: { id: "(SELECT pg_sleep(5))" })).to eq([payment.id])
      end

      it "refuses a non-admin before querying" do
        sign_in outsider

        expect_refused_before_querying("payments") do
          list "/payments/list.json", filtered: [{ id: "amount", value: "4" }]
        end
      end
    end

    describe "POST /payments/checklist" do
      def checks(filtered = [], sorted: { id: "cashing_date", desc: true })
        list "/payments/checklist", filtered: filtered, sorted: sorted
        json["payments"].map { |p| p["id"] }
      end

      it "keeps the filters and sort keys used by the UI" do
        [
          { id: "users.last_name", value: "pay" },
          { id: "check_number", value: "234" },
          { id: "payments.amount", value: "42" },
          { id: "check_status", value: "all" },
          { id: "reference_date", value: Date.today.to_s }
        ].each do |filter|
          expect(checks([filter])).to eq([payment.id]), filter.inspect
        end

        %w[users.last_name payments.amount check_number check_status].each do |key|
          expect(checks(sorted: { id: key, desc: false })).to eq([payment.id]), key
        end

        checks([{ id: "users.adherent_number", value: "77" }])
        expect(response).to have_http_status(:ok)
      end

      it "neutralises hostile values and sort keys" do
        expect(checks([{ id: "users.last_name", value: hostile }])).to be_empty
        expect(checks([{ id: "check_number", value: hostile }])).to be_empty
        expect(checks([{ id: "users.adherent_number", value: hostile }])).to be_empty
        expect(checks(sorted: { id: "(SELECT pg_sleep(5))" })).to eq([payment.id])
      end

      it "refuses a non-admin before querying" do
        sign_in outsider

        expect_refused_before_querying("payments") { list "/payments/checklist", sorted: { id: "cashing_date" } }
      end
    end

    describe "GET /payments/export" do
      def export(filtered)
        get "/payments/export", params: { filtered: filtered.to_json }
      end

      it "keeps the filters used by the UI" do
        export [{ id: "users.last_name", value: "pay" }, { id: "location_id", value: location.id.to_s },
                { id: "amount", value: "42" }]

        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Payeur")
      end

      it "treats a hostile payer name literally" do
        # An export with no row at all raises in CsvExporter, hence a row that matches literally.
        decoy_payment(hostile)

        export [{ id: "users.last_name", value: hostile }]

        expect(response.body).to include("Decoy")
        expect(response.body).not_to include("Payeur")
      end

      it "refuses a non-admin" do
        sign_in outsider

        statements = sql_during { export [] }

        expect(response).to be_redirect
        expect(statements.grep(/FROM "payments"/)).to be_empty
      end
    end

    describe "POST /payments/bulkedit dates" do
      it "sets a legitimate date" do
        post "/payments/bulkedit", params: { targets: [payment.id], cashing_date: "2026-03-04" }, as: :json

        expect(payment.reload.cashing_date).to eq(Date.new(2026, 3, 4))
      end

      it "does not let the value escape into SQL" do
        hostile = "2026-03-04', amount = '0"

        expect do
          ActiveRecord::Base.transaction(requires_new: true) do
            post "/payments/bulkedit", params: { targets: [payment.id], reception_date: hostile }, as: :json
          end
        end.to raise_error(ActiveRecord::StatementInvalid, /invalid input syntax/)
        expect(payment.reload.amount).to eq(42.5)
      end
    end

    describe "POST /due_payments/list" do
      def dues(filtered = [], sorted: { id: "previsional_date" })
        list "/due_payments/list.json", filtered: filtered, sorted: sorted
        json["payments"].map { |p| p["id"] }
      end

      it "keeps the filters and sort keys used by the UI" do
        [
          { id: "payer_name", value: "pay" },
          { id: "location_id", value: location.id.to_s },
          { id: "due_payment_status_id", value: DuePaymentStatus::UNPAID_ID.to_s },
          { id: "payment_method_id", value: "null" },
          { id: "number", value: "f" },
          { id: "season_id", value: season.id }
        ].each do |filter|
          expect(dues([filter])).to eq([due_payment.id]), filter.inspect
        end

        %w[number due_payment_status_id previsional_date payer_name location_id].each do |key|
          expect(dues(sorted: { id: key, desc: true })).to eq([due_payment.id]), key
        end
      end

      it "neutralises hostile values and sort keys" do
        expect(dues([{ id: "payer_name", value: hostile }])).to be_empty
        expect(dues([{ id: "due_payment_status_id", value: "0 OR 1=1" }])).to be_empty
        expect(dues([{ id: "location_id", value: "0 OR 1=1" }])).to eq([due_payment.id])
        expect(dues(sorted: { id: "(SELECT pg_sleep(5))" })).to eq([due_payment.id])
      end

      it "refuses a non-admin before querying" do
        sign_in outsider

        expect_refused_before_querying("due_payments") do
          list "/due_payments/list.json", filtered: [{ id: "payer_name", value: "a" }]
        end
      end
    end

    describe "GET /due_payments/export" do
      def export(filtered)
        get "/due_payments/export", params: { filtered: filtered.to_json }
      end

      it "keeps the payer filter used by the UI" do
        export [{ id: "payer_name", value: "pay" }]

        expect(response.body).to include("Payeur")
      end

      it "treats a hostile payer name literally" do
        decoy_payment(hostile)

        export [{ id: "payer_name", value: hostile }]

        expect(response.body).to include("Decoy")
        expect(response.body).not_to include("Payeur")
      end

      it "refuses a non-admin" do
        sign_in outsider

        statements = sql_during { export [] }

        expect(response).to be_redirect
        expect(statements.grep(/FROM "due_payments"/)).to be_empty
      end
    end

    describe "POST /due_payments/bulkedit over the filtered list" do
      it "does not widen on a hostile filter value" do
        post "/due_payments/bulkedit/general",
             params: { targets: "all", due_payment: { amount: 1 },
                       filter: { filtered: [{ id: "due_payment_status_id", value: "0 OR 1=1" }] } },
             as: :json

        expect(due_payment.reload.amount).to eq(42.5)
      end
    end
  end

  describe "adhesions" do
    let!(:member) do
      FactoryBot.create(:user, email: "member@example.com", first_name: "Mia", last_name: "Member",
                               adherent_number: 55)
    end
    let!(:adhesion) do
      Adhesion.create!(user: member, validity_start_date: Date.today, validity_end_date: Date.today + 10)
    end

    before { sign_in admin }

    def adhesions(filtered = [], sorted: { id: "validity_end_date", desc: true })
      list "/adhesions/list", filtered: filtered, sorted: sorted
      json["adhesions"].map { |a| a["id"] }
    end

    it "keeps the filters and sort keys used by the UI" do
      [
        { id: "users.adherent_number", value: "55" },
        { id: "users.last_name", value: "MEM" },
        { id: "users.first_name", value: "mi" },
        { id: "validity_end_date", value: "soon" }
      ].each do |filter|
        expect(adhesions([filter])).to eq([adhesion.id]), filter.inspect
      end

      %w[users.adherent_number users.last_name users.first_name validity_start_date
         adhesion_prices.price last_reminder].each do |key|
        expect(adhesions(sorted: { id: key, desc: false })).to eq([adhesion.id]), key
      end
    end

    it "neutralises hostile values and sort keys, per filter" do
      expect(adhesions([{ id: "users.last_name", value: hostile }])).to be_empty
      # A second filter used to borrow the first one's column and value.
      expect(adhesions([{ id: hostile_name, value: "a" }, { id: "users.last_name", value: "mem" }]))
        .to eq([adhesion.id])
      expect(adhesions(sorted: { id: "(SELECT pg_sleep(5))" })).to eq([adhesion.id])
    end

    it "refuses a non-admin before querying" do
      sign_in outsider

      expect_refused_before_querying("adhesions") { list "/adhesions/list", sorted: { id: "validity_end_date" } }
    end
  end

  describe "formules" do
    let!(:formule) do
      Formule.new(name: "Duo", description: "deux", number_of_items: 1).tap { |f| f.save!(validate: false) }
    end

    before { sign_in admin }

    def formules(filtered: [], sorted: nil)
      get "/formules.json", params: { page: 1, pageSize: 10, filtered: filtered.to_json, sorted: sorted.to_json }
      json["data"].map { |f| f["id"] }
    end

    it "filters by name and sorts by name" do
      expect(formules(filtered: [{ id: "name", value: "du" }], sorted: { id: "name", desc: true })).to eq([formule.id])
      expect(formules).to eq([formule.id])
    end

    it "neutralises hostile names, values and sort keys" do
      expect(formules(filtered: [{ id: "name", value: hostile }])).to be_empty
      expect(formules(filtered: [{ id: hostile_name, value: "a" }])).to eq([formule.id])
      expect(formules(sorted: { id: "activites" })).to eq([formule.id])
    end

    it "refuses a non-admin before querying" do
      sign_in outsider

      expect_refused_before_querying("formules") { get "/formules.json" }
    end
  end

  # These three controllers have no authorization at all; only the parameters are covered here.
  describe "coupons" do
    let!(:coupon) { Coupon.create!(label: "Rentrée", percent_off: 10, enabled: true) }

    before { sign_in admin }

    def coupons(filtered = [], sorted: { id: "label" })
      list "/coupons/list", filtered: filtered, sorted: sorted
      json["data"].map { |c| c["id"] }
    end

    it "keeps the filters used by the UI and neutralises hostile input" do
      [{ id: "label", value: "ren" }, { id: "percent_off", value: "10" }, { id: "enabled", value: "true" },
       { id: "label", value: "all" }, { id: hostile_name, value: "a" }].each do |filter|
        expect(coupons([filter])).to eq([coupon.id]), filter.inspect
      end

      expect(coupons([{ id: "label", value: hostile }])).to be_empty
      expect(coupons(sorted: { id: "(SELECT pg_sleep(5))" })).to eq([coupon.id])
    end
  end

  describe "pricing categories and activity ref pricings" do
    before { sign_in admin }

    it "ignores unknown sort keys and binds the name filter" do
      PricingCategory.create!(name: "Annuelle", number_lessons: 20, is_a_pack: false)

      list "/pricing_categories/list", filtered: [{ id: "name", value: hostile }], sorted: { id: "nope" }
      expect(json["data"]).to be_empty

      list "/activity_ref_pricings/list", sorted: { id: "pricing_name" }, activity_ref_id: 0
      expect(response).to have_http_status(:ok)
    end
  end

  describe "parameter tables" do
    endpoints = {
      "/parameters/payment_parameters/list_status" => ["payment_statuses", -> { PaymentStatus.create!(label: "Zed") },
                                                       %w[label], %w[id label color]],
      "/parameters/payment_parameters/list_methods" => ["payment_methods", -> { PaymentMethod.create!(label: "Zed") },
                                                        %w[label],
                                                        %w[id label show_payment_method_to_user is_special
                                                           is_credit_note]],
      "/parameters/rooms_parameters/list" => ["locations", -> { Location.create!(label: "Zed") },
                                              %w[label], %w[id label]],
      "/parameters/activity_application_parameters/list_status" => [
        "activity_application_statuses", -> { ActivityApplicationStatus.create!(label: "Zed") },
        %w[label], %w[id label is_stopping is_active]
      ],
      "/parameters/evaluations_parameters/list_levels" => [
        "evaluation_level_refs", -> { EvaluationLevelRef.create!(label: "Zed", value: 1) },
        %w[label], %w[id label value can_continue]
      ],
      "/parameters/practice_parameters/list_bands" => [
        "bands", lambda {
          Band.create!(name: "Zed", band_type: BandType.create!(name: "Rock"),
                       music_genre: MusicGenre.create!(name: "Jazz"))
        }, %w[name], %w[id name]
      ],
      "/parameters/practice_parameters/list_band_types" => ["band_types", -> { BandType.create!(name: "Zed") },
                                                            %w[name], %w[id name]],
      "/parameters/practice_parameters/list_music_genres" => ["music_genres", -> { MusicGenre.create!(name: "Zed") },
                                                              %w[name], %w[id name]],
      "/parameters/practice_parameters/list_instruments" => ["instruments", -> { Instrument.create!(label: "Zed") },
                                                             %w[name], %w[id name]],
      "/parameters/practice_parameters/list_materials" => ["materials", -> { Material.create!(name: "Zed") },
                                                           %w[name], %w[id name prix active]],
      "/parameters/practice_parameters/list_features" => ["room_features", -> { RoomFeatures.create!(name: "Zed") },
                                                          %w[name], %w[id name active]],
      "/parameters/practice_parameters/list_flat_rates" => [
        "flat_rates", -> { FlatRate.create!(name: "Zed") },
        %w[name], %w[id name enable nb_hour solo_duo_rate group_rate]
      ]
    }

    endpoints.each do |path, (table, factory, filters, sorts)|
      describe "POST #{path}" do
        let!(:record) { instance_exec(&factory) }

        def ids(path, filtered: [], sorted: { id: "id", desc: true })
          list path, filtered: filtered, sorted: sorted
          json["status"].map { |r| r["id"] }
        end

        it "keeps the filters and sort keys used by the UI" do
          sign_in admin

          filters.each { |name| expect(ids(path, filtered: [{ id: name, value: "ze" }])).to eq([record.id]) }
          sorts.each { |key| expect(ids(path, sorted: { id: key, desc: false })).to include(record.id), key }
        end

        it "neutralises hostile names, values and sort keys" do
          sign_in admin

          filters.each { |name| expect(ids(path, filtered: [{ id: name, value: hostile }])).to be_empty }
          expect(ids(path, filtered: [{ id: hostile_name, value: "a" }])).to include(record.id)
          expect(ids(path, sorted: { id: "(SELECT pg_sleep(5))" })).to include(record.id)
        end

        it "refuses a non-admin before querying" do
          sign_in outsider

          expect_refused_before_querying(table) do
            list path, filtered: [{ id: filters.first, value: "ze" }]
          end
        end
      end
    end
  end
end

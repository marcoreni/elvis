# frozen_string_literal: true

require "rails_helper"

# Regression coverage for docs/KnownIssues.md "PaymentHelper's payment-summary path has no
# formula handling at all": PaymentHelper.generate_payer_payment_summary_data never grouped
# formula-enrolled activities by Formule/formule_id -- every activity, formula-enrolled or not,
# was priced individually via ActivityRefPricing. Two real callers were affected:
# UserPaymentsController#data_for_season (a formula user's own payment-summary page) and
# SyncDuePaymentWithPayerTermsJob (which uses the same data to actually bill a formula user via
# real DuePayment records). Ported from the sibling fix in
# PaymentsController#generate_data_for_payment_summary_table / #calculate_formula_price -- see
# spec/requests/payments_controller_formula_activities_spec.rb for the admin-table equivalent.
RSpec.describe PaymentHelper do
  let(:location) { Location.create!(label: "Batiment payment helper formula spec") }
  let(:room) { Room.create!(label: "Salle payment helper formula spec", location: location) }
  let(:activity_ref_kind) { FactoryBot.create(:activity_ref_kind) }
  let(:activity_ref) { FactoryBot.create(:activity_ref, activity_ref_kind: activity_ref_kind, label: "Violon") }

  let(:season) do
    Season.create!(
      label: "Saison payment helper formula spec",
      start: 3.days.from_now.beginning_of_day,
      end: 10.days.from_now.end_of_day,
      opening_date_for_applications: 30.days.ago,
      opening_date_for_new_applications: 25.days.ago,
      closing_date_for_applications: 1.day.ago
    )
  end

  let(:time_interval) do
    start_time = (season.start + 1.day).change(hour: 10, min: 0)
    TimeInterval.create!(start: start_time, end: start_time + 1.hour, kind: "c", is_validated: true)
  end

  let(:activity) do
    Activity.create!(time_interval: time_interval, activity_ref: activity_ref, room: room, location: location)
  end

  let(:pricing_category) { PricingCategory.create!(name: "Tarif payment helper formula spec", is_a_pack: false) }

  let!(:formule) do
    f = Formule.new(name: "Duo Instrumental", number_of_items: 1)
    f.formule_items.build(item: activity_ref)
    f.save!
    f
  end

  let!(:formule_pricing) do
    FormulePricing.create!(formule: formule, pricing_category: pricing_category, from_season: season, price: 300.0)
  end

  # A wrong implementation that ignores formule_id would price this activity individually via
  # this row instead of the formula's row -- at a DIFFERENT price than the formula's 300.0, so a
  # regression is caught by a wrong amount, not a coincidental match.
  let!(:activity_ref_pricing) do
    ActivityRefPricing.create!(
      activity_ref: activity_ref, price: 120.0, pricing_category: pricing_category, from_season: season
    )
  end

  let(:payer) do
    FactoryBot.create(:user, email: "payment-helper-formula-payer@example.com",
                             first_name: "Payer", last_name: "PaymentHelperFormulaSpec")
  end

  let!(:activity_application_status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end

  let!(:activity_application) do
    ActivityApplication.create!(
      user: payer, season: season, activity_application_status: activity_application_status, formule_id: formule.id
    )
  end

  let!(:desired_activity) do
    DesiredActivity.create!(
      activity_ref: activity_ref,
      activity_application: activity_application,
      pricing_category: pricing_category,
      activity: activity,
      is_validated: true
    )
  end

  let!(:student) { Student.create!(user: payer, activity: activity) }

  describe ".generate_payer_payment_summary_data" do
    it "groups the formula-enrolled activity into one row priced at the real FormulePricing price" do
      data = nil

      I18n.with_locale(:fr) do
        data = described_class.generate_payer_payment_summary_data(payer, season)
      end

      des_rows = data.select { |d| d[:type] == :des }
      expect(des_rows.size).to eq(1)

      formula_row = des_rows.first
      expect(formula_row[:isFormula]).to eq(true)
      expect(formula_row[:formulaId]).to eq(formule.id)
      expect(formula_row[:amount]).to eq(300.0)
      expect(formula_row[:amount]).not_to eq(activity_ref_pricing.price)
      expect(formula_row[:formula_activities]).to eq([desired_activity.id])
      expect(formula_row[:user_full_name]).to eq(payer.full_name)
      expect(formula_row[:activity]).to eq(
        I18n.t("models.formule.label", formula: formule.name, name: payer.full_name)
      )
    end

    context "with a second family member enrolled in the same formula" do
      let(:sibling) do
        FactoryBot.create(:user, email: "payment-helper-formula-sibling@example.com",
                                 first_name: "Sibling", last_name: "PaymentHelperFormulaSpec")
      end

      let!(:family_link) do
        FamilyMemberUser.create!(user: payer, member: sibling, season: season, link: "frère", is_paying_for: false)
      end

      let!(:sibling_activity_application) do
        ActivityApplication.create!(
          user: sibling, season: season, activity_application_status: activity_application_status,
          formule_id: formule.id
        )
      end

      let!(:sibling_desired_activity) do
        DesiredActivity.create!(
          activity_ref: activity_ref,
          activity_application: sibling_activity_application,
          pricing_category: pricing_category,
          activity: activity,
          is_validated: true
        )
      end

      let!(:sibling_student) { Student.create!(user: sibling, activity: activity) }

      it "gives each family member their own correctly-priced row instead of merging them" do
        data = nil

        I18n.with_locale(:fr) do
          data = described_class.generate_payer_payment_summary_data(payer, season)
        end

        formula_rows = data.select { |d| d[:type] == :des && d[:isFormula] }
        expect(formula_rows.size).to eq(2)

        by_user = formula_rows.index_by { |d| d[:user_full_name] }
        expect(by_user.keys).to contain_exactly(payer.full_name, sibling.full_name)
        expect(by_user[payer.full_name][:amount]).to eq(300.0)
        expect(by_user[sibling.full_name][:amount]).to eq(300.0)
        expect(by_user[payer.full_name][:formula_activities]).to eq([desired_activity.id])
        expect(by_user[sibling.full_name][:formula_activities]).to eq([sibling_desired_activity.id])
      end
    end
  end

  describe "SyncDuePaymentWithPayerTermsJob" do
    let(:payment_schedule_status) { PaymentScheduleStatus.create!(label: "En attente de règlement") }

    let!(:payment_schedule) do
      PaymentSchedule.create!(
        user: payer, payable_type: "User", season: season, payment_schedule_status: payment_schedule_status
      )
    end

    let(:payment_schedule_options) do
      PaymentScheduleOptions.create!(
        label: "Mensuel", payments_months: [0, 1, 2], available_payments_days: [5, 10, 15],
        pricing_category: pricing_category
      )
    end

    let!(:payer_payment_terms) do
      PayerPaymentTerms.create!(
        payer: payer, season: season, payment_schedule_options: payment_schedule_options, day_for_collection: 0
      )
    end

    it "bills the real FormulePricing total across the schedule's months, not the summed per-activity total" do
      expect do
        SyncDuePaymentWithPayerTermsJob.perform_now(creation: true, id: payer_payment_terms.id)
      end.to change { payment_schedule.due_payments.count }.from(0).to(3)

      total_billed = payment_schedule.due_payments.sum(:amount)
      expect(total_billed).to eq(300.0)
      expect(total_billed).not_to eq(activity_ref_pricing.price)
    end
  end

  # Regression coverage for two robustness gaps found in a code-review pass on PR #223:
  #
  # Bug 1: Formule has acts_as_paranoid. An ActivityApplication can still point at a formule_id
  # whose Formule has since been soft-deleted (e.g. via DestroyJob), so `formulas_by_id[formule_id]`
  # is nil and `formula.formule_pricings` used to raise NoMethodError, crashing the whole family's
  # payment-summary/DuePayment run over one bad record.
  #
  # Bug 2: pricing_category_id is nullable on desired_activities. If none of a formula group's
  # desired activities has one set, `pricing_category_ids` is `[]`, `.for_pricing_category_id([])`
  # matches nothing, `formule_pricing` is nil, and the old code silently billed that formula row at
  # 0 -- under-billing the family with no warning.
  #
  # Both are now handled the same way: fall back to pricing each of the group's desired activities
  # individually via ActivityRefPricing (the same path non-formula activities already use), and log
  # a warning so the underlying data problem (a stale/unpriceable formule_id) is discoverable.
  describe "falling back to individual pricing when a formula group can't be priced as a formula" do
    context "when the Formule referenced by the ActivityApplication has been soft-deleted" do
      before { formule.destroy }

      it "confirms acts_as_paranoid soft-deletes (row still present, excluded from the default scope)" do
        expect(formule.reload.deleted_at).to be_present
        expect(Formule.unscoped.find_by(id: formule.id)).to be_present
        expect(Formule.find_by(id: formule.id)).to be_nil
      end

      it "does not raise, logs a warning, and bills the activity via its own ActivityRefPricing" do
        allow(Rails.logger).to receive(:warn).and_call_original

        data = nil
        expect do
          I18n.with_locale(:fr) { data = described_class.generate_payer_payment_summary_data(payer, season) }
        end.not_to raise_error

        expect(Rails.logger).to have_received(:warn).with(/Formule##{formule.id}/).at_least(:once)

        des_rows = data.select { |d| d[:type] == :des }
        expect(des_rows.size).to eq(1)

        row = des_rows.first
        expect(row[:isFormula]).to be_falsey
        expect(row[:id]).to eq(desired_activity.id)
        expect(row[:amount]).to eq(activity_ref_pricing.price)
      end

      describe "SyncDuePaymentWithPayerTermsJob" do
        let(:payment_schedule_status) { PaymentScheduleStatus.create!(label: "En attente de règlement") }

        let!(:payment_schedule) do
          PaymentSchedule.create!(
            user: payer, payable_type: "User", season: season, payment_schedule_status: payment_schedule_status
          )
        end

        let(:payment_schedule_options) do
          PaymentScheduleOptions.create!(
            label: "Mensuel", payments_months: [0, 1, 2], available_payments_days: [5, 10, 15],
            pricing_category: pricing_category
          )
        end

        let!(:payer_payment_terms) do
          PayerPaymentTerms.create!(
            payer: payer, season: season, payment_schedule_options: payment_schedule_options, day_for_collection: 0
          )
        end

        it "bills the family via individual ActivityRefPricing instead of crashing" do
          expect do
            SyncDuePaymentWithPayerTermsJob.perform_now(creation: true, id: payer_payment_terms.id)
          end.to change { payment_schedule.due_payments.count }.from(0).to(3)

          total_billed = payment_schedule.due_payments.sum(:amount)
          expect(total_billed).to eq(activity_ref_pricing.price)
          expect(total_billed).not_to eq(0)
        end
      end
    end

    context "when none of a formula group's desired activities has a pricing_category set" do
      let!(:desired_activity) do
        DesiredActivity.create!(
          activity_ref: activity_ref,
          activity_application: activity_application,
          pricing_category: nil,
          activity: activity,
          is_validated: true
        )
      end

      it "does not fabricate a confident-looking $0 formula row, and logs a warning" do
        allow(Rails.logger).to receive(:warn).and_call_original

        data = nil
        expect do
          I18n.with_locale(:fr) { data = described_class.generate_payer_payment_summary_data(payer, season) }
        end.not_to raise_error

        expect(Rails.logger).to have_received(:warn).with(/no FormulePricing found/).at_least(:once)

        des_rows = data.select { |d| d[:type] == :des }
        expect(des_rows.size).to eq(1)

        row = des_rows.first
        expect(row[:isFormula]).to be_falsey
        expect(row[:id]).to eq(desired_activity.id)
        # No pricing_category on the desired activity itself means no ActivityRefPricing can match
        # it either (pricing_category_id is NOT NULL on activity_ref_pricings) -- 0 here reflects a
        # genuine absence of priceable data, not a fabricated formula price. The scenario below
        # proves the fallback bills a real, non-zero amount when one is actually determinable.
        expect(row[:amount]).to eq(0)
      end
    end

    context "when the formula has no FormulePricing at all for the season" do
      before { formule_pricing.destroy }

      it "bills the activity's own ActivityRefPricing instead of silently billing 0" do
        data = nil
        expect do
          I18n.with_locale(:fr) { data = described_class.generate_payer_payment_summary_data(payer, season) }
        end.not_to raise_error

        des_rows = data.select { |d| d[:type] == :des }
        expect(des_rows.size).to eq(1)

        row = des_rows.first
        expect(row[:isFormula]).to be_falsey
        expect(row[:amount]).to eq(activity_ref_pricing.price)
        expect(row[:amount]).not_to eq(0)
      end
    end
  end
end

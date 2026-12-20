# frozen_string_literal: true

module PaymentHelper
  # Prices a single desired activity individually via ActivityRefPricing. Used both for
  # non-formula activities and as the fallback for a formula group that can't be priced as a
  # formula (missing/soft-deleted Formule, or no matching FormulePricing). `activity` can be
  # passed in when the caller already has it loaded (avoids a redundant desired.activity query).
  def self.individually_priced_row(desired, user_full_name, season, activity: desired.activity)
    activity_nb_lesson = activity.intended_nb_lessons
    activity_ref_pricing = ActivityRefPricing
                           .for_season(season)
                           .for_activity_ref(activity.activity_ref)
                           .for_pricing_category(desired.pricing_category)
                           .first

    amount = 0

    if activity_ref_pricing&.price
      amount = ((activity_ref_pricing.price / activity_nb_lesson) * (desired.prorata || activity_nb_lesson)).round(2)
    end

    {
      id: desired.id,
      activity: "#{activity.activity_ref.label} (#{activity.activity_ref.kind})",
      prorata: desired.prorata,
      user_full_name: user_full_name,
      amount: amount || 0,
      intended_nb_lessons: activity_nb_lesson,
      type: :des
    }
  end

  # Logs why a formula group couldn't be priced as a formula, then prices each of its desired
  # activities individually instead -- shared by the missing-Formule and missing-FormulePricing
  # fallback paths in generate_payer_payment_summary_data.
  def self.fall_back_to_individual_pricing(desireds, formula_user, season, reason)
    Rails.logger.warn("PaymentHelper.generate_payer_payment_summary_data: #{reason}")
    desireds.map { |desired| individually_priced_row(desired, formula_user.full_name, season) }
  end

  def self.generate_payer_payment_summary_data(user, season)
    family = (user.whole_family(season.id) << user).uniq

    desired_activities = family.first&.get_desired_activities_for_family(season)
    students = family.map { |u| u.get_list_of_activities(season) }.flatten.uniq

    data = []

    students.each do |student|
      activity = student.activity
      desired  = desired_activities.find do |da|
        da.activity_id == activity.id && da.activity_application.user_id == student.user_id
      end

      next unless desired
      # Formula-enrolled activities are priced once per (formula, user) below, not individually.
      next if desired.activity_application.formule_id.present?

      data << individually_priced_row(desired, desired.activity_application.user.full_name, season,
                                      activity: activity)
    end

    # Formula-enrolled activities must be priced once per (formula, user), using the formula's
    # real price, instead of summing ActivityRefPricing for each activity individually. Grouped
    # by [formule_id, user_id] -- not formule_id alone -- because desired_activities is built
    # family-wide, so two different family members sharing the same formula must not collapse
    # into one row attributed to only one of them. Ported from
    # PaymentsController#generate_data_for_payment_summary_table / #calculate_formula_price.
    enrolled_activity_user_pairs = students.map { |student| [student.activity_id, student.user_id] }

    formula_desired_activities = desired_activities.select do |da|
      da.activity_application.formule_id.present? &&
        enrolled_activity_user_pairs.include?([da.activity_id, da.activity_application.user_id])
    end

    formula_groups = formula_desired_activities.group_by do |da|
      [da.activity_application.formule_id, da.activity_application.user_id]
    end

    if formula_groups.any?
      formulas_by_id = Formule.includes(:formule_pricings)
                              .where(id: formula_groups.keys.map(&:first).uniq)
                              .index_by(&:id)

      formula_groups.each do |(formule_id, _formule_user_id), desireds|
        formula = formulas_by_id[formule_id]
        formula_user = desireds.first.user

        # The Formule an ActivityApplication points at can be missing (soft-deleted via
        # acts_as_paranoid after the application was created). Billing the family for $0 would
        # silently under-bill them, and letting `formula.formule_pricings` raise would crash the
        # whole family's summary/DuePayment run over one bad record -- fall back to pricing each
        # of this group's activities individually instead.
        if formula.nil?
          data.concat(fall_back_to_individual_pricing(
                        desireds, formula_user, season,
                        "Formule##{formule_id} referenced by desired_activity ids #{desireds.map(&:id)} is " \
                        "missing (likely soft-deleted) -- falling back to individual ActivityRefPricing for " \
                        "each activity."
                      ))
          next
        end

        pricing_category_ids = desireds.map(&:pricing_category_id).compact.uniq

        # A formula's desired activities can legitimately span more than one pricing_category_id
        # (each activity's pricing category is chosen independently -- see
        # DesiredActivityController). When more than one of those categories has its own priced
        # FormulePricing row for this formula/season, pick the highest price, matching the
        # precedent set by FormulesMaxPriceCalculator/Formule#display_price, which already
        # resolve a formula's multi-category price to the max across its pricing categories for
        # a season.
        formule_pricing = formula.formule_pricings
                                 .for_season_id(season.id)
                                 .for_pricing_category_id(pricing_category_ids)
                                 .order(price: :desc)
                                 .first

        # No priceable FormulePricing (e.g. none of the group's desired activities has a
        # pricing_category_id set, so pricing_category_ids is empty and matches nothing). Same
        # reasoning as above: fall back to individual pricing rather than silently billing $0.
        if formule_pricing.nil?
          data.concat(fall_back_to_individual_pricing(
                        desireds, formula_user, season,
                        "no FormulePricing found for Formule##{formula.id} season##{season.id} " \
                        "pricing_category_ids=#{pricing_category_ids.inspect} (desired_activity ids " \
                        "#{desireds.map(&:id)}) -- falling back to individual ActivityRefPricing for each activity."
                      ))
          next
        end

        data << {
          id: "formula-#{formula.id}-#{formula_user.id}",
          activity: I18n.t("models.formule.label", formula: formula.name, name: formula_user.full_name),
          user_full_name: formula_user.full_name,
          amount: formule_pricing.price,
          isFormula: true,
          formulaId: formula.id,
          formula_activities: desireds.map(&:id),
          type: :des
        }
      end
    end

    if Adhesion.enabled
      users = students.map(&:user)
      adhesion_objects = users.map(&:adhesions).flatten.filter { |ad| ad.season_id == season.id }.uniq(&:id)

      adhesion_objects.each do |adhesion|
        user = users.find { |u| u.id == adhesion.user_id }

        next if user.nil?

        adhesion_price = adhesion.adhesion_price

        next unless adhesion_price

        data << {
          id: adhesion.id,
          activity: I18n.t("models.adhesion.label", name: user.full_name),
          amount: adhesion_price.price || 0,
          user_full_name: user.full_name,
          type: :adh
        }
      end
    end

    season_packs = Pack.where(season_id: season.id, user_id: students.map(&:user_id).uniq).map do |pack|
      pack.as_json(include: {
                     activity_ref: {},
                     activity_ref_pricing: {
                       include: {
                         pricing_category: {}
                       }
                     },
                     user: {}
                   })
    end

    if season_packs.any?
      season_packs.each do |pack|
        data.push({
                    id: 0,
                    activity: I18n.t("models.pack.label",
                                     name: "#{pack['user']['first_name']} #{pack['user']['last_name']}",
                                     activity: pack["activity_ref"]["label"],
                                     kind: pack["activity_ref"]["kind"]),
                    frequency: 1,
                    initial_total: 1,
                    due_total: pack["activity_ref_pricing"]["price"] || 0,
                    coupon: 0,
                    discountedTotal: pack["activity_ref_pricing"]["price"] || 0,
                    unitPrice: pack["activity_ref_pricing"]["price"] || 0,
                    user: pack["user"],
                    studentId: pack["user"]["id"],
                    packPrice: pack["activity_ref_pricing"],
                    packId: pack["id"]
                  })
      end
    end

    data
  end
end

# frozen_string_literal: true

module FamilyMemberUsers
  def self.inverse_link(link, sex)
    case link
    when "père", "mère"
      "enfant"
    when "grand-mère", "grand-père"
      "petit-enfant"
    when "petit-enfant"
      if sex == "M"
        "grand-père"
      else
        "grand-mère"
      end
    when "enfant"
      if sex == "M"
        "père"
      else
        "mère"
      end
    when "frère", "soeur"
      if sex == "M"
        "frère"
      else
        "soeur"
      end
    when "époux"
      "époux"
    else
      "autre"
    end
  end

  # A submitted member[:id] is only legitimate when it already links to `user` (editing an
  # existing family member), it is a dependent account attached to `user` (attached_to_id ==
  # user.id -- e.g. a brand-new family member just created in the same request by
  # ActivitiesApplicationsController#create, whose id is backfilled into member[:id] before this
  # is called: it's a dependent of `user`, not an independent pre-existing account), or
  # `current_user` is an admin (the "search and attach an existing, unrelated User" flow -- see
  # frontend/components/userForm/ContactForm.jsx's `current_user.is_admin`-gated /users/search
  # lookup, exercised by spec/requests/users_family_link_spec.rb's "linking a pre-existing user"
  # example). Anyone else submitting an id with no existing link to `user` and no attachment to
  # `user` is attempting to overwrite an arbitrary other account (see docs/KnownIssues.md).
  # Validated up front, for the whole array, so a rejection never leaves earlier members in the
  # same request partially saved.
  def self.validate_member_ids!(family, user, current_user)
    return if family.blank?

    is_admin = current_user&.admin?
    linked_ids = nil # computed lazily below, at most once, only if actually needed

    family.each do |member|
      next if member[:id].blank?

      member_id = normalize_member_id(member[:id])

      if member_id.nil?
        raise CanCan::AccessDenied.new(
          "Cannot link user to ##{user.id}'s family: invalid id",
          :update,
          User
        )
      end

      # Format is checked unconditionally above; only the ownership check below is admin-skippable.
      next if is_admin
      next if member_id == user.id

      linked_ids ||= (user.members.pluck(:id) + user.inverse_members.pluck(:id)).uniq
      next if linked_ids.include?(member_id)
      next if User.where(id: member_id, attached_to_id: user.id).exists?

      raise CanCan::AccessDenied.new(
        "Cannot link user ##{member_id} to ##{user.id}'s family: no existing link and no admin override",
        :update,
        User
      )
    end
  end

  # Only Integer/Float/String are safe to coerce with #to_i (a Hash/Array would raise
  # NoMethodError, or silently misbehave); anything else is rejected as malformed.
  def self.normalize_member_id(id)
    case id
    when Integer, Float, String
      id.to_i
    end
  end
  private_class_method :normalize_member_id

  def self.add_family_member_with_confirmation(family, user, season, send_confirmation: true, current_user: nil)
    validate_member_ids!(family, user, current_user)

    # is_created = false
    family&.each do |member|
      fmu = if member[:id].present?
              User.find(member[:id])
            else
              # on ne change pas le lien d'attachement ici...
              User.new(
                attached_to_id: member[:attach_to_user] ? user.id : nil
              )
            end

      # is_created ||= member[:id].nil?

      fmu.email = if fmu.attached? && fmu.email == user.email
                    nil
                  else
                    member[:email]
                  end
      fmu.first_name = member[:first_name]
      fmu.last_name = member[:last_name]
      fmu.birthday = member[:birthday]
      fmu.identification_number = member[:identification_number]

      link = member[:link]

      # Pas la meilleur façon de faire. Mais la plus rapide (à coder)
      fmu.sex = if %w[père grand-père frère].include? link
                  "M"
                else
                  %w[mère grand-mère soeur].include? link ? "F" : ""
                end

      if fmu.save! && send_confirmation && member[:id].nil? && fmu.email != user.email
        begin
          Devise::Mailer.confirmation_instructions(fmu, fmu.confirmation_token).deliver_now
        rescue StandardError => e
          Rails.logger.error "Error while sending confirmation email to #{fmu.email} : #{e.message}"
        end
      end

      phones = []
      member[:telephones]&.each do |p|
        phones << Telephone.new({ number: p[:number], label: p[:label] })
      end
      fmu.telephones = phones

      fmu.update_addresses member[:addresses] unless member[:addresses].nil?
      user_id = user.id
      member_id = fmu.id
      initial_is_inverse = member[:initial_is_inverse].nil? ? member[:is_inverse] : member[:initial_is_inverse]

      user_id, member_id = member_id, user_id if initial_is_inverse

      family_member = FamilyMemberUser
                      .order(:season_id)
                      .where(user_id: user_id, member_id: member_id, season_id: season.id)
                      .first_or_create!(user_id: user_id, member_id: member_id, season_id: season.id)

      if initial_is_inverse != member[:is_inverse]
        family_member.user_id = member_id
        family_member.member_id = user_id
      end

      family_member.is_accompanying = member[:is_accompanying]
      family_member.is_paying_for = member[:is_paying_for]
      family_member.is_legal_referent = member[:is_legal_referent]
      family_member.is_to_call = member[:is_to_call]
      family_member.link = if member[:is_inverse]
                             FamilyMemberUsers.inverse_link(member[:link],
                                                            member[:sex])
                           else
                             member[:link]
                           end
      family_member.save!
    end
  end
end

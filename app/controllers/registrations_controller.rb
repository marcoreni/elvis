# frozen_string_literal: true

class UserCreationValidator < ActiveModel::Validator
end

class RegistrationsController < Devise::RegistrationsController
  layout "application", only: %i[edit update]

  def create
    verify_recaptcha(action: "sign_up")
    score = if recaptcha_reply.present? # nil == recaptcha not configured
              recaptcha_reply["score"] || 0
            else
              1
            end

    # Exact equality, not a truthiness/coercion check: this is a public, unauthenticated
    # endpoint, and every real caller sends a genuine JSON boolean `true` (never a string,
    # number, or nested hash). Only the literal `true` object satisfies `== true`, so this
    # is immune to the whole "false"/"False"/{}/etc. truthy-string-or-object class of bypass.
    has_mdp = (params&.[](:has_mdp) == true)

    # Every legitimate caller of has_mdp: true (the admin/parent-created-user flow,
    # activityApplications/Wizard.jsx's handleUserFormSubmit) happens to already be authenticated
    # today -- though ActivitiesApplicationsController itself exempts :new from
    # authenticate_user!, so that isn't guaranteed at the framework level. This check is the real
    # enforcement, not a redundant belt-and-suspenders on an already-guaranteed login wall.
    # authenticate_user! is also a no-op on Devise controllers unless forced (see
    # Devise::Controllers::Helpers#define_helpers), so this controller never enforces it on its
    # own either way. current_user does still resolve the real session (it isn't gated by
    # devise_controller?), so it's a reliable check here.
    if has_mdp && current_user.nil?
      render status: 401, json: { errors: { base: [t("common.errors.access_denied")] } }
      return
    end

    self.resource = User.new(sign_up_params)

    min_score = Parameter.get_value("recaptcha.score_min") || 0.7

    if score < min_score
      resource.errors[:uniqueness] <<
        "Quelque chose dans le comportement de votre navigateur nous a intrigué. Pourriez-vous réessayer ?"

      begin
        if !Rails.env.development? && Sentry.initialized?
          Sentry.capture_message("Recaptcha score too low for user #{resource.email} (#{score}/#{min_score})")
        end
        Rails.logger.error("Recaptcha score too low for user #{resource.email} (#{score}/#{min_score})")
      rescue StandardError => e
        Rails.logger.error "Error while sending Sentry message: #{e.message}"
      end

      respond_with resource and return
    end

    resource.first_connection = has_mdp
    resource.has_verified_infos = !has_mdp
    if !validate_user_fields(resource, has_mdp)
      if has_mdp
        render status: 406, json: { errors: resource.errors }
      else
        # redirect_to new_registration_path(resource) and return
        # build_resource(sign_up_params)
        respond_with resource and return
      end
    elsif !has_mdp
      super
    else
      # build_ressource
      phones = []
      params[:user][:telephones]&.each do |p|
        phone = Telephone.new({ number: p[:number], label: p[:label] })
        phones << phone
      end
      resource.telephones = phones

      resource.update_addresses params[:user][:addresses] unless params[:user][:addresses].nil?

      resource.is_paying = params[:user][:is_paying]
      resource.checked_gdpr = params[:user][:checked_gdpr]
      resource.checked_image_right = params[:user][:checked_image_right]
      resource.checked_newsletter = params[:user][:checked_newsletter]
      resource.handicap = params[:user][:handicap]
      resource.handicap_description = params[:user][:handicap_description]

      resource.save

      # send Mail for password confirmation, and authentifies
      Devise::Mailer.confirmation_instructions(resource, resource.confirmation_token).deliver_now
      # bypass_sign_in, like UsersController#save_new_account's equivalent sign-in -- a plain
      # sign_in triggers Devise's trackable hook, which saves the resource again (an update,
      # so User#flip_flags's `unless: :new_record?` guard no longer exempts it) and would
      # immediately overwrite the first_connection/has_verified_infos pair just set above.
      bypass_sign_in(resource)

      user = User.includes(
        :planning,
        :telephones,
        addresses: {}
      )
      user = user.find(resource[:id])
      user = user.as_json(
        include: %i[planning
                    telephones
                    addresses]
      )
      render status: :created, json: { user: user }
    end
    # TODO: send mail to user giving him credentials (adherent number)
  end

  def update_resource(resource, params)
    resource.update_without_password(params) if params[:password].blank?

    if resource.valid_password?(self.params[:user][:current_password])
      resource.attempt_set_password(params)
      resource.update_without_password(params)
    else
      resource.errors.add(:current_password, :invalid)
    end
  end

  private

  # `has_mdp` ("has mot de passe") marks the admin/parent-initiated signup flow
  # (activityApplications/Wizard.jsx's handleUserFormSubmit, POSTing to "/u" with
  # has_mdp: true and no password field) as exempt from the password-length check below.
  # Every signup POSTs to the same route (devise_for :users, path: "u" mounts
  # registrations#create at "/u" only), so has_mdp -- not the request path -- is the only
  # per-flow signal available here.
  def validate_user_fields(record, has_mdp)
    validated = true

    if record.last_name.blank? || record.first_name.blank? ||
       record.email.blank? || ((record.password.blank? || record.password.length < 8) && !has_mdp)
      record.errors.add(:base, I18n.t("views.registrations.create.errors.missing_fields"))
      validated = false
    end
    # validation over uniqueness of the record (first_name - last_name - birtday)
    record.unique_entry
    validated && record.errors.details.empty?
  end

  def sign_up_params
    params.require(:user).permit(:first_name, :last_name, :email, :password, :password_confirmation, :birthday, :sex)
  end

  def account_update_params
    params.require(:user).permit(:first_name, :last_name, :email, :password, :password_confirmation)
  end
end

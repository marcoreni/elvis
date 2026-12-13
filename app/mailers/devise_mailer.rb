# frozen_string_literal: true

class DeviseMailer < Devise::Mailer
  layout "mailer"

  def reset_password_instructions(record, token, opts = {})
    mail = super

    mail.from ||= Parameter.get_value("app.application_mailer.default_from")
    name = School.first.name
    subject = if name.nil?
                "Réinitialisation de votre mot de passe"
              else
                "#{name} - Réinitialisation de votre mot de passe"
              end
    # logic
    mail.subject = subject
    mail
  end

  def confirmation_instructions(record, token, opts = {})
    mail = super

    mail.from ||= Parameter.get_value("app.application_mailer.default_from")
    name = School.first.name
    subject = if name.nil?
                "Confirmation de la création de votre compte"
              else
                "#{name} - Confirmation de la création de votre compte"
              end
    # logic
    mail.subject = subject
    mail
  end
end

# frozen_string_literal: true

class AdhesionController < ApplicationController
  include ListFiltering

  before_action :authorize_admin!

  LIST_SORTS = {
    "users.adherent_number" => "users.adherent_number",
    "users.last_name" => "users.last_name",
    "users.first_name" => "users.first_name",
    "validity_start_date" => "adhesions.validity_start_date",
    "validity_end_date" => "adhesions.validity_end_date",
    "adhesion_prices.price" => "adhesion_prices.price",
    "last_reminder" => "adhesions.last_reminder"
  }.freeze

  def index
    @current_user = current_user

    authorize! :manage, @current_user.is_admin
  end

  def set_validity_dates
    date = Date.new(2018, 7, 5)
    Adhesion.all.each do |a|
      aa_date = a.user.activity_application.created_at
      if aa_date <= date
        a.validity_start_date = date
        a.validity_end_date = date.next_year
      else
        a.validity_start_date = aa_date
        a.validity_end_date = aa_date.next_year
      end
      a.save
    end
  end

  def update_adhesion_pricing
    adhesion = Adhesion.find(params[:id])

    authorize! :manage, adhesion

    if !adhesion || !params[:adhesion_price_id]
      render json: { error: I18n.t("views.adhesion.update_adhesion_pricing.errors.not_found") },
             status: :not_found and return
    end

    if adhesion.update(adhesion_price_id: params[:adhesion_price_id])
      render json: { adhesion: adhesion.as_json(include: { user: {}, adhesion_price: {} }) }
    else
      render json: { error: adhesion.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def new
    @current_user = current_user
    @season = Season.current_apps_season
  end

  def create
    begin
      Adhesions::CreateAdhesion.new(params[:user_id], params[:validity_start_date]).execute
    rescue ArgumentError => e
      Rails.logger.error e
      flash[:error] = t("controllers.adhesion.create.failure")
    end

    redirect_to controller: :adhesion, action: :index
  end

  def reminder
    adhesion = Adhesion.find(params[:id])
    user = User.find(adhesion.user.id)
    adhesion.last_reminder = DateTime.now
    return unless adhesion.save

    AdhesionMailer.with(user: user).reminder_email.deliver_later
  end

  def destroy
    to_destroy = Adhesion.find(params[:id])
    to_destroy.destroy
  end

  def list
    authorize! :read, :all

    adhesions = Adhesion.joins("INNER JOIN users ON users.id = adhesions.user_id").includes(:adhesion_price)

    adhesions = apply_qualified_sort(adhesions, params[:sorted], LIST_SORTS)

    params[:filtered].each do |filter|
      case filter[:id]
      when "users.adherent_number"
        number = filter[:value].to_s.strip
        next unless integer_string?(number)

        adhesions = adhesions.where("users.adherent_number = ?", number.to_i)
      when "validity_end_date"
        next unless filter[:value]

        adhesions = adhesions.where(
          "extract(days from adhesions.validity_end_date - now()) > 0 AND " \
          "extract(days from adhesions.validity_end_date - now()) < 30"
        )
      when "users.first_name", "users.last_name"
        column = User.arel_table[filter[:id].delete_prefix("users.")]
        adhesions = adhesions.where(column.lower.matches(prefix_pattern(filter[:value].to_s.downcase)))
      end
    end

    total = adhesions.count

    adhesions = adhesions
                .page(params[:page] + 1)
                .per(params[:pageSize])

    pages = adhesions.total_pages

    @adhesions = adhesions.as_json({ include: { user: {}, adhesion_price: {} } })

    render json: { adhesions: @adhesions, pages: pages, total: total }
  end
end

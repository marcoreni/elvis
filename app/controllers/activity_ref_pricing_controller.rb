# frozen_string_literal: true

class ActivityRefPricingController < ApplicationController
  include ListFiltering

  before_action :authorize_admin!

  LIST_SORTS = %w[id price pricing_category_id from_season_id to_season_id].index_with(&:to_sym).freeze

  def index; end

  def create
    if verify_inputs?
      render json: { errors: [I18n.t("views.activity_ref_pricing.create.errors.missing_fields")] },
             status: :unprocessable_entity
      return
    end

    to_season_value = params.dig(:toSeason, :value).presence || nil
    @activity_ref_pricings = ActivityRefPricing.new(
      activity_ref_id: params[:activity_ref_id],
      from_season_id: params[:fromSeason][:value],
      to_season_id: to_season_value,
      price: params[:price].to_s.gsub(",", ".").to_f,
      pricing_category_id: params[:name][:value]
    )
    from_season = Season.find(@activity_ref_pricings.from_season_id)
    to_season = Season.find(@activity_ref_pricings.to_season_id) unless @activity_ref_pricings.to_season_id.nil?
    activity_ref = ActivityRef.find(params[:activity_ref_id])

    if !to_season.nil? && !from_season.starts_before?(to_season)
      render json: { errors: [I18n.t("views.activity_ref_pricing.create.errors.invalid_period")] },
             status: :unprocessable_entity
      return
    end

    overlapping_message = I18n.t("views.activity_ref_pricing.create.errors.overlapping_periods")
    activity_ref.activity_ref_pricing.where(pricing_category_id: params[:name][:value]).each do |activity_ref_pricing|
      if activity_ref_pricing.overlaps?(@activity_ref_pricings)
        render json: { errors: [overlapping_message] }, status: :unprocessable_entity
        return
      end
    end

    @activity_ref_pricings.save!

    respond_to do |format|
      format.json do
        render json: @activity_ref_pricings.as_json
      end
    end
  end

  def update
    if verify_inputs?
      render json: { errors: [I18n.t("views.activity_ref_pricing.update.errors.missing_fields")] },
             status: :unprocessable_entity
      return
    end

    @activity_ref_pricing = ActivityRefPricing.find(params[:id])
    to_season_value = params.dig(:toSeason, :value).presence || nil
    activity_ref = @activity_ref_pricing.activity_ref
    from_season = Season.find(params[:fromSeason][:value])
    to_season = Season.find(to_season_value) unless to_season_value.nil?

    if !to_season_value.nil? && !from_season.starts_before?(to_season)
      render json: { errors: [I18n.t("views.activity_ref_pricing.update.errors.invalid_period")] },
             status: :unprocessable_entity
      return
    end

    @activity_ref_pricing.to_season = to_season

    if @activity_ref_pricing.from_season_id != from_season.id || @activity_ref_pricing.to_season_id != to_season_value
      overlapping_message = I18n.t("views.activity_ref_pricing.update.errors.overlapping_periods")
      activity_ref.activity_ref_pricing.where(pricing_category_id: params[:name][:value]).each do |activity_ref_pricing|
        if activity_ref_pricing.overlaps?(@activity_ref_pricing)
          render json: { errors: [overlapping_message] }, status: :unprocessable_entity
          return
        end
      end
    end

    @activity_ref_pricing.price = params[:price].to_s.gsub(",", ".").to_f

    @activity_ref_pricing.save!

    respond_to do |format|
      format.json do
        render json: @activity_ref_pricing.as_json
      end
    end
  end

  def destroy
    @activity_ref_pricings = ActivityRefPricing.find(params[:id])
    @activity_ref_pricings.destroy!

    respond_to do |format|
      format.json do
        render status: :ok, json: {}
      end
    end
  end

  def list
    query = get_query_from_params

    query = apply_sort(query, params[:sorted], LIST_SORTS)
            .page(params[:page] + 1)
            .per(params[:pageSize])

    respond_to do |format|
      format.json do
        render json: {
          data: query.as_json(include:
                                { pricing_category: {} }),
          pages: query.total_pages,
          total: query.count
        }
      end
    end
  end

  def seasons_and_pricing_categories
    respond_to do |format|
      format.json do
        render json: {
          seasons: Season.all_seasons_cached.as_json(only: %i[id label]),
          pricing_categories: PricingCategory.all.as_json,
          activity_ref_pricings: ActivityRefPricing.all.as_json(include: { pricing_category: {} }),
          packs: Pack.all.as_json(only: %i[id user_id activity_ref_pricing_id])
        }
      end
    end
  end

  private

  def get_query_from_params(json_query = params)
    query = ActivityRefPricing.where(activity_ref_id: json_query[:activity_ref_id])

    json_query[:filtered].each do |filter|
      query = case filter[:id]
              when "id"
                query.where(id: filter[:value])
              else
                query
              end
    end

    query
  end

  def pricing_category_already_used?(pricing_category, activity_ref_id)
    ActivityRefPricing.where(activity_ref_id: activity_ref_id, pricing_category_id: pricing_category.id).any?
  end

  def verify_inputs?
    params[:name].nil? || params[:fromSeason].nil?
  end
end

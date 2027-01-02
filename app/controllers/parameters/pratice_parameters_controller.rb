# frozen_string_literal: true

module Parameters
  class PraticeParametersController < ApplicationController
    include ListFiltering

    def index; end

    BAND_JSON = { include: { music_genre: {}, band_type: {} } }.freeze
    NAME_SORTS = %w[id name].index_with(&:to_sym).freeze
    # The instruments table column id is "name" but shows instruments.label.
    INSTRUMENT_SORTS = { "id" => :id, "name" => :label, "label" => :label }.freeze
    MATERIAL_SORTS = %w[id name prix active].index_with(&:to_sym).freeze
    FEATURE_SORTS = %w[id name active].index_with(&:to_sym).freeze
    FLAT_RATE_SORTS = %w[id name enable nb_hour solo_duo_rate group_rate].index_with(&:to_sym).freeze

    def list_bands
      authorize! :read, :all

      query = Band.includes(:band_type).includes(:music_genre).all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "genre"
                  query.joins(:music_genre).where("music_genres.name ILIKE ?", prefix_pattern(filter[:value]))
                when "type"
                  query.joins(:band_type).where("band_types.name ILIKE ?", prefix_pattern(filter[:value]))
                when "name"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params, NAME_SORTS, BAND_JSON) }
      end
    end

    def list_band_type
      authorize! :read, :all

      query = BandType.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "name"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params, NAME_SORTS) }
      end
    end

    def list_music_genre
      authorize! :read, :all

      query = MusicGenre.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "name"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params, NAME_SORTS) }
      end
    end

    def list_instruments
      authorize! :read, :all

      query = Instrument.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "name", "label"
                  where_prefix(query, :label, filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params, INSTRUMENT_SORTS) }
      end
    end

    def list_materials
      authorize! :read, :all

      query = Material.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "active"
                  query.where(active: truthy_filter_value?(filter[:value]))
                when "prix"
                  query.where(prix: filter[:value])
                when "name"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params, MATERIAL_SORTS) }
      end
    end

    def list_features
      authorize! :read, :all

      query = RoomFeatures.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "active"
                  query.where(active: truthy_filter_value?(filter[:value]))
                when "name"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params, FEATURE_SORTS) }
      end
    end

    def list_flat_rates
      authorize! :read, :all

      query = FlatRate.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "enable"
                  query.where(enable: truthy_filter_value?(filter[:value]))
                when "nb_hour"
                  query.where(nb_hour: filter[:value])
                when "solo_duo_rate"
                  query.where(solo_duo_rate: filter[:value])
                when "group_rate"
                  query.where(group_rate: filter[:value])
                when "name"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params, FLAT_RATE_SORTS) }
      end
    end

    private

    def list_json(query, params, sorts, json_include = {})
      total = query.count

      query = apply_sort(query, params[:sorted], sorts).page(params[:page] + 1).per(params[:pageSize])

      pages = query.total_pages

      status = query.as_json(json_include)

      {
        status: status,
        pages: pages,
        total: total
      }
    end
  end
end

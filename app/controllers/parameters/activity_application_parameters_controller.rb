# frozen_string_literal: true

module Parameters
  class ActivityApplicationParametersController < ApplicationController
    include ListFiltering

    def index; end

    STATUS_SORTS = %w[id label is_stopping is_active].index_with(&:to_sym).freeze

    def list_status
      authorize! :read, :all

      query = ActivityApplicationStatus.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "is_stopping"
                  query.where(is_stopping: truthy_filter_value?(filter[:value]))
                when "is_active"
                  query.where(is_active: truthy_filter_value?(filter[:value]))
                when "label"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: status_list_json(query, params) }
      end
    end

    def application_step_parameters
      parameter_label = params[:parameter_label]

      @activated = Parameter.get_value("#{parameter_label}.activated")
      @display_text = Parameter.get_value("#{parameter_label}.display_text")

      respond_to do |format|
        format.json do
          render json: {
            activated: @activated.present?,
            display_text: @display_text
          }, status: :ok
        end
      end
    rescue StandardError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    def change_activated_param
      @activated = Parameter.find_or_create_by(label: "#{params[:parameter_label]}.activated", value_type: "boolean")
      @activated.update!(value: params[:activated].to_s)

      respond_to do |format|
        format.json { render json: { activated: params[:activated] }, status: :ok }
      end
    rescue StandardError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    def change_display_text_param
      @display_text = Parameter.find_or_create_by(label: "#{params[:parameter_label]}.display_text")
      @display_text.update!(value: params[:display_text])
    rescue StandardError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    private

    def status_list_json(query, params)
      total = query.count

      query = apply_sort(query, params[:sorted], STATUS_SORTS).page(params[:page] + 1).per(params[:pageSize])

      pages = query.total_pages

      status = query.as_json(methods: [:built_in])

      {
        status: status,
        pages: pages,
        total: total
      }
    end
  end
end

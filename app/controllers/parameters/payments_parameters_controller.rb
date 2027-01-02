# frozen_string_literal: true

module Parameters
  class PaymentsParametersController < ApplicationController
    include ListFiltering

    before_action :authorize_admin!

    def index; end

    PAYMENT_STATUS_SORTS = { "id" => :id, "label" => :label, "color" => :color }.freeze
    PAYMENT_METHOD_SORTS = %w[id label show_payment_method_to_user is_special is_credit_note]
                           .index_with(&:to_sym).freeze

    def list_payments_status
      authorize! :read, :all

      query = PaymentStatus.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "label", "color"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params, PAYMENT_STATUS_SORTS) }
      end
    end

    def list_payments_methods
      authorize! :read, :all

      query = PaymentMethod.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "is_special"
                  query.where(is_special: truthy_filter_value?(filter[:value]))
                when "is_credit_note"
                  query.where(is_credit_note: truthy_filter_value?(filter[:value]))
                when "show_payment_method_to_user"
                  query.where(show_payment_method_to_user: truthy_filter_value?(filter[:value]))
                when "label"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params, PAYMENT_METHOD_SORTS) }
      end
    end

    def show_adhesion
      adhesion_enabled = Adhesion.enabled

      respond_to do |format|
        format.json { render json: { adhesion_enabled: adhesion_enabled, seasons: Season.all.as_json } }
      end
    end

    def update_adhesion
      value = params[:adhesion][:adhesion_enabled]
      adhesion_enabled = Parameter.find_or_create_by(label: "adhesion.enabled", value_type: "boolean")
      adhesion_enabled.value = value.to_s
      res = adhesion_enabled.save

      respond_to do |format|
        format.json do
          if res
            render status: :ok, json: {}
          else
            render status: :unprocessable_entity, json: { errors: { adhesionFee: "doit être un nombre positif" } }
          end
        end
      end
    end

    private

    def to_positive_float(value)
      begin
        res = Float(value)
      rescue ArgumentError
        return false
      end
      res >= 0 ? res : false
    end

    def list_json(query, params, sorts)
      total = query.count

      query = apply_sort(query, params[:sorted], sorts).page(params[:page] + 1).per(params[:pageSize])

      pages = query.total_pages

      status = query.as_json

      {
        status: status,
        pages: pages,
        total: total
      }
    end
  end
end

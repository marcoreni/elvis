# frozen_string_literal: true

module ApplicationHelper
  include Elvis::Hook::Helper

  def component(component_name, locals = {}, &)
    name = component_name.split("_").first
    render("components/#{name}/#{component_name}", locals, &)
  end

  # Méthode permettant de corrigé une erreure lors de l'ajout de romm_feature.
  # Le formulaire cherche automatiquement une methode de ce nom au lieu de "practice_room_features_path"
  def practice_room_features_index_path(query_params)
    practice_room_features_path query_params
  end

  def payment_methods_path(payment_method = {})
    return payment_method_index_path(payment_method) if payment_method[:id].nil?

    payment_method_path(payment_method)
  end

  # @param [ActiveRecord::Querying] query
  # @param [Array<Hash>] column
  def self.generate_csv(query, columns = nil)
    return "" unless query.any?

    if columns.nil?
      columns = query.first.attributes.keys.map do |key|
        { col_key: key, display_name: key.humanize }.as_json
      end
    end

    CSV.generate nil, col_sep: ";" do |csv|
      csv << columns.map { |col_hash| col_hash["display_name"] }

      query.each do |row|
        csv_row = columns.map do |col_hash|
          if col_hash["col_key"].include?("password")
            "********"
          elsif !col_hash["col_key"].include?("id") && ApplicationHelper.authorized_type?(row[col_hash["col_key"]])
            row[col_hash["col_key"]]
          end
        end

        csv << csv_row
      end
    end
  end

  alias c component

  def self.authorized_type?(value)
    value.is_a?(String) ||
      value.is_a?(Integer) ||
      value.is_a?(Float) ||
      value.is_a?(BigDecimal) ||
      value.is_a?(Date) ||
      value.is_a?(Time) ||
      value.is_a?(TrueClass) ||
      value.is_a?(FalseClass) ||
      value.is_a?(NilClass)
  end
end

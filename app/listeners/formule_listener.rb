# frozen_string_literal: true

class FormuleListener < BaseListener
  def self.subscribe
    event_ids ||= []

    event_ids << EventHandler.activity_ref_pricing.create.subscribe(async: true) do |sender:, args:|
      ActivityRefMaxPricesCalculatorJob.perform_later(nil)
    end

    event_ids << EventHandler.activity_ref_pricing.destroy.subscribe(async: true) do |sender:, args:|
      ActivityRefMaxPricesCalculatorJob.perform_later(nil)
    end

    event_ids << EventHandler.activity_ref_pricing.update.subscribe(async: true) do |sender:, args:|
      ActivityRefMaxPricesCalculatorJob.perform_later(nil)
    end
  end
end

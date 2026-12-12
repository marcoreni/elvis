# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the `break` -> `next` fix in UserListener's async `user.create`
# subscriber (see docs/KnownIssues.md history): an async RailsEventStore subscriber's block is
# invoked via plain Proc#call from inside BaseEventJob#perform, long after `subscribe` returned,
# so a non-local `break` raised LocalJumpError instead of short-circuiting. These specs drive the
# real pipeline (EventHandler.user.create.trigger -> RailsEventStore -> the dynamically generated
# BaseEventJob subclass -> #perform -> the stored block), not the block in isolation, by swapping
# BaseEventJob's queue adapter for a synchronous ActiveJob test adapter for the duration of each
# example.
RSpec.describe UserListener do
  around do |example|
    original_adapter = BaseEventJob.queue_adapter

    synchronous_adapter = ActiveJob::QueueAdapters::TestAdapter.new
    synchronous_adapter.perform_enqueued_jobs = true

    BaseEventJob.queue_adapter = synchronous_adapter

    example.run

    BaseEventJob.queue_adapter = original_adapter
  end

  it "does not raise LocalJumpError when controller_params is nil (e.g. a console/rake-created user)" do
    expect do
      EventHandler.user.create.trigger(sender: nil, args: { model: nil, controller_params: nil, changes: nil })
    end.not_to raise_error
  end

  it "still runs the rest of the block when controller_params is present" do
    user = FactoryBot.create(:user, email: "user-listener-spec@example.com")

    expect(Adhesions::CreateAdhesion).to receive(:new).with(user.id).and_call_original

    EventHandler.user.create.trigger(
      sender: nil,
      args: { model: user, controller_params: { user: { adherent: true } }, changes: nil }
    )

    expect(user.reload.adhesions).not_to be_empty
  end
end

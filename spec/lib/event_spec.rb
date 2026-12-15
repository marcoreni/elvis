# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the Security/Eval cleanup in Event#initialize and Event#subscribe:
# both spots built a constant name string, `Object.const_set` it on the previous line, then
# resolved it back with `eval(name)` instead of `Object.const_get(name)`. Since the string is
# always a bare constant name just created via const_set (never an arbitrary expression), the
# substitution is behavior-identical. These specs drive the real pipeline end to end (Event ->
# RailsEventStore -> subscriber block) so a regression that broke constant resolution would
# show up as the handler never running, not just as a raised exception.
RSpec.describe Event do
  subject(:event) { Event.new("rspec_event_spec_#{SecureRandom.hex(4)}") }

  it "resolves @event_class to a real, usable RailsEventStore::Event subclass" do
    expect(event.instance_variable_get(:@event_class)).to be < RailsEventStore::Event
  end

  it "calls a synchronous subscriber when the event is triggered" do
    received = nil

    event.subscribe do |sender:, args:|
      received = { sender: sender, args: args }
    end

    event.trigger(sender: "a-sender", args: { foo: "bar" })

    expect(received).to eq(sender: "a-sender", args: { foo: "bar" })
  end

  it "calls an asynchronous subscriber when the event is triggered" do
    original_adapter = BaseEventJob.queue_adapter

    synchronous_adapter = ActiveJob::QueueAdapters::TestAdapter.new
    synchronous_adapter.perform_enqueued_jobs = true
    BaseEventJob.queue_adapter = synchronous_adapter

    received = nil

    event.subscribe(async: true) do |sender:, args:|
      received = { sender: sender, args: args }
    end

    event.trigger(sender: "async-sender", args: { baz: "qux" })

    expect(received).to eq(sender: "async-sender", args: { baz: "qux" })
  ensure
    BaseEventJob.queue_adapter = original_adapter
  end

  it "returns a subscription id that unsubscribe can use to stop the handler" do
    calls = 0

    id = event.subscribe do |sender:, args:|
      calls += 1
      [sender, args]
    end

    event.trigger(sender: nil, args: {})
    expect(event.unsubscribe(id)).to be(true)
    event.trigger(sender: nil, args: {})

    expect(calls).to eq(1)
  end

  # Regression coverage for the chore/rubocop-unused-block-argument-batch investigation:
  # app/listeners/*.rb subscriber blocks often don't use `sender`/`args`, which
  # Lint/UnusedBlockArgument flags. Its suggested fixes - dropping the parameters entirely, or
  # renaming unused ones to `_sender`/`_args` - both break this method, because `subscribe`
  # requires exactly these two required keyword parameters (checked below) and, being keyword
  # (not positional), they're also bound by name at the `block.call(sender:, args:)` call site.
  # This is why the fix for that cop was a `.rubocop.yml` Exclude, not a code change.
  it "raises when subscribing a block that omits the required sender:/args: parameters" do
    expect do
      event.subscribe { "ok" }
    end.to raise_error(RuntimeError, /block must have 2 parameters/)
  end

  it "still invokes a subscriber that declares but never references sender:/args:" do
    calls = 0

    # rubocop:disable Lint/UnusedBlockArgument -- the point of this example is that subscribe
    # requires exactly these two named keyword parameters even when unused; see .rubocop.yml.
    event.subscribe { |sender:, args:| calls += 1 }
    # rubocop:enable Lint/UnusedBlockArgument

    event.trigger(sender: "a-sender", args: { foo: "bar" })

    expect(calls).to eq(1)
  end
end

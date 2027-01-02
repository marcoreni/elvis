# frozen_string_literal: true

# For request specs of authorization rules. The including spec defines `perform`, the request under
# test, and may define `protected_tables`, which a refused request must not even read.
module AuthorizationHelpers
  def self.included(base)
    base.extend(ClassMethods)
    base.include(Devise::Test::IntegrationHelpers)
    base.include(ActiveJob::TestHelper)
  end

  module ClassMethods
    # Refusals cover an unrelated user, the owner of the targeted records (`payer`, owning grants
    # nothing here) and a teacher.
    def admin_only(description, status: :forbidden, &example)
      describe description do
        %i[outsider payer teacher].each do |who|
          it "refuses the #{who}" do
            expect_refused(send(who), status: status)
          end
        end

        it "allows an admin" do
          sign_in admin
          instance_exec(&example)
        end
      end
    end
  end

  def protected_tables
    []
  end

  def user(name, **attributes)
    FactoryBot.create(:user, email: "authz-#{name}@example.com", first_name: name.capitalize,
                             last_name: "Authz", **attributes)
  end

  def json_headers
    { "Accept" => "application/json" }
  end

  def list_params
    { filtered: [], sorted: { id: "id", desc: false }, page: 0, pageSize: 10 }
  end

  def sql_during(&)
    statements = []
    subscriber = ->(*, payload) { statements << payload[:sql] unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record", &)
    statements
  end

  def expect_refused(who, status: :forbidden)
    sign_in who
    statements = sql_during { perform }

    expect(response).to have_http_status(status)
    # Devise's sign-in tracking is the only write a refused request may make.
    writes = statements.grep(/\A\s*(INSERT|UPDATE|DELETE)\b/).grep_v(/"sign_in_count"/)
    expect(writes).to be_empty
    expect(statements.grep(/\b(FROM|JOIN) "?(#{protected_tables.join('|')})\b/)).to be_empty if protected_tables.any?
    expect(enqueued_jobs.map { |job| job[:job] }).not_to include(ActionMailer::DeliveryJob)
  end

  def perform_ok
    perform
    expect(response).to be_successful, -> { "#{response.status} #{response.body.first(300)}" }
  end
end

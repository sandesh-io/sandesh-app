require "rails_helper"
require "yaml"

# Roadmap 9c. Losing or changing the AR_ENCRYPTION_* keys makes every stored
# WhatsApp token permanently undecryptable, and the only recovery is every
# customer re-running Embedded Signup. The wiring that prevents it is spread
# across four files that nothing else connects, so the connections are checked
# here: drop one variable from the deploy and nothing fails until the tokens are
# already unreadable.
RSpec.describe "Encryption key custody" do
  # The three the initializer requires together, plus the one that signs auth
  # tokens (rotating it logs every user out — recoverable, but not quietly).
  CUSTODIED_SECRETS = %w[
    SECRET_KEY_BASE
    AR_ENCRYPTION_PRIMARY_KEY
    AR_ENCRYPTION_DETERMINISTIC_KEY
    AR_ENCRYPTION_KEY_DERIVATION_SALT
  ].freeze

  let(:deploy) { YAML.load_file(Rails.root.join("config/deploy.yml"), aliases: true) }
  let(:kamal_secrets) { Rails.root.join(".kamal/secrets").read }
  let(:entrypoint) { Rails.root.join("bin/docker-entrypoint").read }

  it "ships every custodied secret to the containers" do
    declared = deploy.dig("env", "secret")

    CUSTODIED_SECRETS.each do |name|
      expect(declared).to include(name), "#{name} is missing from deploy.yml env.secret"
      # .kamal/secrets is committed and holds indirections only — a name absent
      # here reaches the container empty however well it is set in the shell.
      expect(kamal_secrets).to match(/^#{name}=\$#{name}$/), "#{name} is missing from .kamal/secrets"
    end
  end

  # A missing key already fails in config/initializers/active_record_encryption.rb.
  # A DIFFERENT key is the silent one, so the check that reads the data has to run
  # before the container serves anything.
  # The third home. A name missing here deploys a container with that key unset,
  # which the boot check below now catches — but catching it in CI is cheaper
  # than catching it as a failed deploy.
  it "passes every custodied secret through the CI deploy too" do
    workflow = Rails.root.join("../../.github/workflows/deploy.yml")
    skip "repo root not present in this checkout" unless workflow.exist?

    body = workflow.read
    CUSTODIED_SECRETS.each do |name|
      expect(body).to include("#{name}: ${{ secrets.#{name} }}"),
                      "#{name} is missing from the deploy workflow's env"
    end
  end

  it "verifies the keys against the stored data on web boot" do
    expect(entrypoint).to include("sandesh:encryption:verify")
    # Same guard as db:prepare, i.e. the web role only: the worker shares the
    # environment, and failing the same check twice per deploy buys nothing.
    expect(entrypoint).to match(/db:prepare.*sandesh:encryption:verify/m)
    # `set -e` (or a -e shebang) is what turns the abort into a dead container
    # instead of a logged warning nobody reads.
    expect(entrypoint).to match(/\A#!.*bash -e|set -e/)
  end

  it "keeps a task that compares two homes without exposing either" do
    # The restore drill in docs/OPERATIONS.md is unusable without it: values
    # cannot be read back out of GitHub Actions secrets to compare by eye, so
    # the comparison has to be by digest.
    tasks = Rails.root.join("lib/tasks/encryption.rake").read

    expect(tasks).to include("task verify:", "task fingerprint:")
    CUSTODIED_SECRETS.each { |name| expect(tasks).to include(name) }
  end
end

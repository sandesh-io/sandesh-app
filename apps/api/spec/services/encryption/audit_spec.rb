require "rails_helper"

# The initializer already refuses to boot on a MISSING key. This is the other
# half: a key that is present but not the one the data was written with. That
# failure is silent — the app boots, the UI looks right — and it is the only
# unrecoverable one in the app, since every affected customer has to re-run
# Embedded Signup. Roadmap 9c.
RSpec.describe Encryption::Audit do
  # Same salt, different secret: genuinely undecryptable ciphertext, which is
  # exactly what a rotated AR_ENCRYPTION_PRIMARY_KEY leaves behind.
  # Written with raw SQL because every Active Record write path re-encrypts with
  # the app's own keys — and `update!` reads the old value first, so it fails
  # inside a foreign key context before it can store anything.
  def store_foreign_ciphertext(record, attribute, value)
    other = ActiveRecord::Encryption::DerivedSecretKeyProvider.new([ "a-key-that-is-not-this-app's" ])
    ciphertext = ActiveRecord::Encryption.encryptor.encrypt(value, key_provider: other)
    connection = record.class.connection
    connection.execute(<<~SQL.squish)
      UPDATE #{record.class.quoted_table_name}
      SET #{connection.quote_column_name(attribute)} = #{connection.quote(ciphertext)}
      WHERE id = #{connection.quote(record.id)}
    SQL
    record.reload
  end

  it "passes on a database with nothing encrypted in it yet" do
    report = described_class.call

    expect(report.ok?).to be(true)
    # A brand-new box has to be able to boot before its first customer connects.
    expect(report.nothing_to_check?).to be(true)
    expect(report.summary).to match(/nothing to verify/i)
  end

  it "reads every stored token when the keys are the ones that wrote them" do
    create(:workspace, :live)
    create(:waba, access_token: "EAAG-waba-token")

    report = described_class.call

    expect(report.ok?).to be(true)
    expect(report.checked).to be >= 2
    expect(report.unreadable).to eq(0)
  end

  it "names the rows it cannot decrypt, and does not print their values" do
    waba = create(:waba)
    store_foreign_ciphertext(waba, :access_token, "EAAG-written-under-another-key")

    report = described_class.call

    expect(report.ok?).to be(false)
    expect(report.unreadable).to eq(1)
    expect(report.summary).to match(/CANNOT be decrypted/)
    expect(report.detail.join).to include("Waba#access_token", waba.id.to_s)
    expect(report.detail.join).not_to include("EAAG")
  end

  # The half-broken case is the likely one in practice: keys rotated after some
  # tenants had connected. A single readable row must not clear the check.
  it "fails when only some values are unreadable" do
    create(:waba, access_token: "EAAG-readable")
    broken = create(:waba, waba_id: "20000000002", primary: false)
    store_foreign_ciphertext(broken, :access_token, "EAAG-unreadable")

    report = described_class.call

    expect(report.ok?).to be(false)
    expect(report.checked).to eq(2)
    expect(report.unreadable).to eq(1)
  end

  it "checks a second attribute on the same model independently" do
    workspace = create(:workspace, :live)
    store_foreign_ciphertext(workspace, :two_step_pin, "123456")

    report = described_class.call

    expect(report.failures.map(&:attribute)).to contain_exactly(:two_step_pin)
    # The token on the same row still decrypts, so the row is not written off.
    expect(report.checked).to eq(2)
  end

  # A migration that had to touch an encrypted column carries its own frozen copy
  # of the model, pointed at the same table with the same `encrypts`. Loaded (as
  # spec/db loads this one), it made the audit report every row twice — and a
  # doubled count reads as corruption in the one message an operator gets at 3am.
  it "counts a stored column once however many models claim it" do
    require Rails.root.join("db/migrate/20260806120000_create_asset_graph.rb")
    create(:waba, access_token: "EAAG-exactly-one-row")

    expect(CreateAssetGraph::MigrationWaba.encrypted_attributes).to include(:access_token)
    expect(described_class.encrypted_models).to include(Waba, CreateAssetGraph::MigrationWaba)
    expect(described_class.call.checked).to eq(1)
  end

  # A new model that stores a token is the case a hand-maintained list misses,
  # and docs/OPERATIONS.md calls that out for encryption at rest generally.
  it "finds the models by asking them, not from a list" do
    expect(described_class.encrypted_models).to include(Workspace, Waba)
    expect(Waba.encrypted_attributes).to include(:access_token)
  end
end

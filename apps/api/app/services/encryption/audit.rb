module Encryption
  # Proof that the keys this process holds are the keys the stored data was
  # written with.
  #
  # `AR_ENCRYPTION_*` rotation is the one failure in this app with no recovery
  # path: every `wabas.access_token` becomes permanently undecryptable and each
  # customer has to re-run Embedded Signup, the single flow we cannot ask them
  # to repeat. A missing key announces itself at boot (see
  # `config/initializers/active_record_encryption.rb`); a *different* key does
  # not — the app starts, the UI looks right, and the damage only surfaces the
  # next time someone tries to send. This reads the data and asks.
  #
  # Runs before the web container serves anything (`bin/docker-entrypoint`) so a
  # deploy carrying the wrong keys fails the healthcheck and Kamal keeps the old
  # container, rather than booting into partial failure. Also the verification
  # step of the restore drill in docs/OPERATIONS.md.
  class Audit
    # Enough ids to find the rows by hand, not enough to bury the message.
    IDS_SHOWN = 5
    BATCH = 500

    Failure = Struct.new(:model, :attribute, :ids, :total, keyword_init: true)

    Report = Struct.new(:checked, :failures, :scanned_attributes, keyword_init: true) do
      def ok? = failures.empty?

      # Nothing stored yet is a pass, not a skip: there is no data to lose, and a
      # brand-new box must be able to boot before its first customer connects.
      def nothing_to_check? = checked.zero?

      def unreadable = failures.sum(&:total)

      def summary
        return "No encrypted values stored yet — nothing to verify." if nothing_to_check?
        return "#{checked} encrypted value(s) across #{scanned_attributes} attribute(s) decrypt with the current keys." if ok?

        "#{unreadable} of #{checked} encrypted value(s) CANNOT be decrypted with the current keys."
      end

      def detail
        failures.map do |f|
          shown = f.ids.join(", ")
          more = f.total > f.ids.length ? " (+#{f.total - f.ids.length} more)" : ""
          "  #{f.model}##{f.attribute}: #{f.total} unreadable — ids #{shown}#{more}"
        end
      end
    end

    def self.call = new.call

    # Every model that declares `encrypts`, found at runtime rather than listed
    # here: a new model with a token on it is exactly the case a hand-maintained
    # list misses, and docs/OPERATIONS.md already calls that out for encryption
    # at rest generally.
    #
    # Real models first, then nested ones. A migration that had to touch an
    # encrypted column carries its own frozen copy of the model
    # (CreateAssetGraph::MigrationWaba), pointed at the same table with the same
    # `encrypts` — the same column reached two ways, which `call` then counts
    # once.
    def self.encrypted_models
      Rails.application.eager_load!

      ActiveRecord::Base.descendants.select do |model|
        model.name.present? && !model.abstract_class? &&
          model.respond_to?(:encrypted_attributes) && model.encrypted_attributes.present? &&
          model.table_exists?
      end.sort_by { |model| [ model.name.include?("::") ? 1 : 0, model.name ] }
    end

    def call
      checked = 0
      failures = []
      attributes = 0
      seen = Set.new

      self.class.encrypted_models.each do |model|
        model.encrypted_attributes.each do |attribute|
          next unless model.column_names.include?(attribute.to_s)
          # Once per stored column, however many classes claim it. Otherwise a
          # loaded migration's copy of the model reports every row twice.
          next unless seen.add?([ model.table_name, attribute.to_s ])

          attributes += 1
          result = scan(model, attribute)
          checked += result[:checked]
          failures << result[:failure] if result[:failure]
        end
      end

      Report.new(checked:, failures:, scanned_attributes: attributes)
    end

    private

    def scan(model, attribute)
      ids = []
      total = 0
      checked = 0

      # IS NOT NULL, so no value is handed to the query layer to encrypt — this
      # stays correct whether or not the attribute is deterministic.
      model.where.not(attribute => nil).select(:id, attribute).in_batches(of: BATCH) do |batch|
        batch.each do |record|
          checked += 1
          begin
            record.public_send(attribute)
          rescue ActiveRecord::Encryption::Errors::Base
            total += 1
            ids << record.id if ids.length < IDS_SHOWN
          end
        end
      end

      { checked:, failure: total.positive? ? Failure.new(model: model.name, attribute:, ids:, total:) : nil }
    end
  end
end

require "rails_helper"

# Template-level webhooks: what Meta says about a template AFTER it approved it.
# Routed by message_template_id (globally unique at Meta), never by the WABA, so
# these specs deliberately use a WABA id no workspace here owns.
#
# Payload shapes copied from Meta's live webhook reference, verified 2026-08-07.
RSpec.describe WebhookProcessJob, "template-level events" do
  let(:workspace) { create(:workspace, :live, waba_id: "WABA-1") }
  let!(:owner) { create(:user, workspace:, role: "owner") }
  let!(:template) do
    create(:message_template, workspace:, name: "welcome_template", meta_template_id: "806312974732579",
                              category: "UTILITY", body: "Your order {{1}} is confirmed.")
  end

  def template_payload(field:, value:, time: nil)
    entry = { "id" => "WABA-SOMEONE-ELSE", "changes" => [ { "field" => field, "value" => value } ] }
    entry["time"] = time.to_i if time
    { "entry" => [ entry ] }
  end

  def run(payload)
    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:)
    described_class.perform_now(event.id)
  end

  # Meta sends message_template_id as an Integer; our column is a string.
  def quality_value(score, previous: "GREEN", id: 806312974732579)
    {
      "previous_quality_score" => previous,
      "new_quality_score" => score,
      "message_template_id" => id,
      "message_template_name" => "welcome_template",
      "message_template_language" => "en-US"
    }
  end

  describe "message_template_quality_update" do
    it "records Meta's new quality score and warns when the template is about to be paused" do
      run(template_payload(field: "message_template_quality_update", value: quality_value("RED"), time: 1.hour.ago))

      expect(template.reload.quality_rating).to eq("RED")
      expect(template.quality_updated_at).to be_present

      note = owner.notifications.last
      expect(note.title).to eq("Template quality dropped")
      expect(note.body).to include("welcome_template").and include("paused by Meta")
      expect(note.link).to eq("/templates")
    end

    it "warns on YELLOW too — it is the last signal before Meta pauses the template" do
      run(template_payload(field: "message_template_quality_update", value: quality_value("YELLOW")))

      expect(template.reload.quality_rating).to eq("YELLOW")
      expect(owner.notifications.last.body).to include("medium quality")
    end

    it "records a recovery to GREEN without interrupting anyone" do
      template.update_columns(quality_rating: "RED")

      run(template_payload(field: "message_template_quality_update", value: quality_value("GREEN", previous: "RED")))

      expect(template.reload.quality_rating).to eq("GREEN")
      expect(owner.notifications).to be_empty
    end

    it "ignores a score outside Meta's vocabulary rather than showing the customer a string it can't read" do
      run(template_payload(field: "message_template_quality_update", value: quality_value("EXCELLENT")))

      expect(template.reload.quality_rating).to eq("UNKNOWN")
      expect(owner.notifications).to be_empty
    end

    # Receipts arrive out of order. A redelivered GREEN must not erase the RED
    # that Meta sent after it, or the customer stops seeing the warning.
    it "refuses a quality event older than the one already recorded" do
      run(template_payload(field: "message_template_quality_update", value: quality_value("RED"), time: 2.hours.ago))
      run(template_payload(field: "message_template_quality_update",
                           value: quality_value("GREEN", previous: "RED"), time: 3.hours.ago))

      expect(template.reload.quality_rating).to eq("RED")
    end

    it "applies a genuine recovery that arrives in order" do
      run(template_payload(field: "message_template_quality_update", value: quality_value("RED"), time: 3.hours.ago))
      run(template_payload(field: "message_template_quality_update",
                           value: quality_value("GREEN", previous: "RED"), time: 2.hours.ago))

      expect(template.reload.quality_rating).to eq("GREEN")
    end

    it "does not re-notify on an identical redelivery" do
      payload = template_payload(field: "message_template_quality_update", value: quality_value("RED"), time: 1.hour.ago)
      run(payload)
      run(payload)

      expect(owner.notifications.count).to eq(1)
    end

    it "drops an event for a template this install does not have" do
      run(template_payload(field: "message_template_quality_update", value: quality_value("RED", id: 999_000_111)))

      template.reload
      expect(template.quality_rating).to eq("UNKNOWN")
      expect(template.quality_updated_at).to be_nil # nothing was written, not merely unchanged
      expect(owner.notifications).to be_empty
    end
  end

  describe "template_category_update" do
    # Meta's COMPLETED shape: previous_category is set, new_category is the truth.
    def completed_value(from: "UTILITY", to: "MARKETING", id: 806312974732579)
      {
        "message_template_id" => id,
        "message_template_name" => "welcome_template",
        "message_template_language" => "en-US",
        "previous_category" => from,
        "new_category" => to
      }
    end

    # Meta's IMPENDING shape (~24h notice): correct_category is what it WILL
    # become, and new_category still names what it is today.
    def impending_value(now: "UTILITY", becoming: "MARKETING", at: 1.day.from_now)
      {
        "message_template_id" => 806312974732579,
        "message_template_name" => "welcome_template",
        "message_template_language" => "en-US",
        "new_category" => now,
        "correct_category" => becoming,
        "category_update_timestamp" => at.to_i
      }
    end

    context "when the change has already taken effect" do
      it "records the new category and tells the owner what it costs" do
        create(:campaign, workspace:, message_template: template, status: "scheduled", scheduled_at: 1.day.from_now)

        run(template_payload(field: "template_category_update", value: completed_value, time: 1.hour.ago))

        expect(template.reload.category).to eq("MARKETING")
        expect(template.category_updated_at).to be_present

        note = owner.notifications.last
        expect(note.title).to eq("Template re-categorised by Meta")
        expect(note.body).to include("from UTILITY to MARKETING")
          .and include("cost more than")
          .and include("1 scheduled campaign using it has not gone out yet")
      end

      # Meta's own validation would refuse this template if we authored it as
      # MARKETING. Meta re-categorising it into MARKETING bypasses that entirely,
      # and the row must still record the truth we're being billed at.
      it "records a re-categorisation the model's own validation would reject, and says why it matters" do
        expect(template.body).not_to match(/stop|unsubscribe/i)

        run(template_payload(field: "template_category_update", value: completed_value))

        expect(template.reload.category).to eq("MARKETING")
        expect(owner.notifications.last.body).to include("carries no unsubscribe")
      end

      it "does not raise the opt-out warning when the template already carries one" do
        template.update_columns(body: "Your order is confirmed. Reply STOP to opt out.")

        run(template_payload(field: "template_category_update", value: completed_value))

        expect(owner.notifications.last.body).not_to include("carries no unsubscribe")
      end

      it "reports the cheaper direction when Meta moves a template out of marketing" do
        template.update_columns(category: "MARKETING")

        run(template_payload(field: "template_category_update", value: completed_value(from: "MARKETING", to: "UTILITY")))

        expect(template.reload.category).to eq("UTILITY")
        expect(owner.notifications.last.body).to include("cost less than")
      end

      it "clears an announced change once it takes effect" do
        run(template_payload(field: "template_category_update", value: impending_value, time: 2.hours.ago))
        expect(template.reload.pending_category).to eq("MARKETING")

        run(template_payload(field: "template_category_update", value: completed_value, time: 1.hour.ago))

        expect(template.reload.category).to eq("MARKETING")
        expect(template.pending_category).to be_nil
        expect(template.pending_category_at).to be_nil
      end

      it "ignores a category outside the vocabulary the CHECK constraint allows" do
        run(template_payload(field: "template_category_update", value: completed_value(to: "PROMOTIONAL")))

        template.reload
        expect(template.category).to eq("UTILITY")
        expect(template.category_updated_at).to be_nil
        expect(owner.notifications).to be_empty
      end

      it "is idempotent on redelivery" do
        payload = template_payload(field: "template_category_update", value: completed_value, time: 1.hour.ago)
        run(payload)
        run(payload)

        expect(template.reload.category).to eq("MARKETING")
        expect(owner.notifications.count).to eq(1)
      end

      # The billing-relevant one: a stale replay must not silently put the
      # customer back on the rate they are no longer being charged.
      it "refuses a category event older than the one already recorded" do
        run(template_payload(field: "template_category_update", value: completed_value, time: 2.hours.ago))
        run(template_payload(field: "template_category_update",
                             value: completed_value(from: "MARKETING", to: "UTILITY"), time: 3.hours.ago))

        expect(template.reload.category).to eq("MARKETING")
      end
    end

    context "when Meta is announcing an impending change" do
      # The trap: in this shape new_category is the CURRENT category. Writing it
      # would record a re-categorisation that has not happened, and (worse) would
      # look like a no-op while the real change lands 24h later.
      it "does not move the category — it records what is coming, and when" do
        at = 1.day.from_now

        run(template_payload(field: "template_category_update", value: impending_value(at:), time: 1.hour.ago))

        template.reload
        expect(template.category).to eq("UTILITY")
        expect(template.pending_category).to eq("MARKETING")
        expect(template.pending_category_at).to be_within(1.second).of(at)

        note = owner.notifications.last
        expect(note.title).to eq("Template category changing")
        expect(note.body).to include("will move").and include("from UTILITY to MARKETING").and include("cost more than")
      end

      it "warns about the missing opt-out before the change lands, not after" do
        run(template_payload(field: "template_category_update", value: impending_value))

        expect(owner.notifications.last.body).to include("carries no unsubscribe")
      end

      it "says roughly when if Meta sends no timestamp" do
        value = impending_value.except("category_update_timestamp")

        run(template_payload(field: "template_category_update", value:))

        expect(template.reload.pending_category_at).to be_nil
        expect(owner.notifications.last.body).to include("within about 24 hours")
      end

      it "ignores an announcement of the category the template already is" do
        run(template_payload(field: "template_category_update", value: impending_value(becoming: "UTILITY")))

        expect(template.reload.pending_category).to be_nil
        expect(owner.notifications).to be_empty
      end

      it "does not re-notify when Meta repeats the same announcement" do
        payload = template_payload(field: "template_category_update", value: impending_value, time: 1.hour.ago)
        run(payload)
        run(payload)

        expect(owner.notifications.count).to eq(1)
      end
    end
  end

  # The pre-existing handler, still routed through the same dispatch.
  describe "message_template_status_update" do
    it "still applies Meta's approval verdict" do
      template.update_columns(status: "pending")

      run(template_payload(field: "message_template_status_update",
                           value: { "event" => "APPROVED", "message_template_id" => 806312974732579 }))

      expect(template.reload.status).to eq("approved")
    end

    # Re-categorisation writes MARKETING onto a body with no opt-out, which the
    # authoring validation would reject. If that validation ran on every save,
    # this PAUSE — Meta's verdict on precisely the template that earned one —
    # would raise, retry five times and be lost, while the row still read
    # "approved" and dispatch kept going.
    it "still lands after Meta re-categorised the template into marketing without an opt-out" do
      run(template_payload(field: "template_category_update",
                           value: { "message_template_id" => 806312974732579, "previous_category" => "UTILITY",
                                    "new_category" => "MARKETING" }))
      expect(template.reload.category).to eq("MARKETING")
      expect(template.missing_marketing_opt_out?).to be(true) # the row Meta forced on us

      run(template_payload(field: "message_template_status_update",
                           value: { "event" => "PAUSED", "message_template_id" => 806312974732579,
                                    "reason" => "Low quality" }))

      expect(template.reload.status).to eq("paused")
      expect(template.rejected_reason).to eq("Low quality")
    end

    it "leaves the operator's block! working on a template Meta forced into marketing" do
      template.update_columns(category: "MARKETING")

      expect { template.block!("Misleading claims") }.not_to raise_error
      expect(template.reload).to be_blocked
    end
  end

  # The reason the notification is not the whole control: AU Spam Act s18 and UK
  # PECR reg 22(3)(c) require the unsubscribe IN the message, and holding consent
  # does not discharge that.
  describe "sending a template Meta re-categorised into marketing" do
    let(:contact) { create(:contact, workspace:, opt_in_status: "opted_in") }

    before do
      run(template_payload(field: "template_category_update",
                           value: { "message_template_id" => 806312974732579, "previous_category" => "UTILITY",
                                    "new_category" => "MARKETING" }))
      template.reload # the job wrote through its own instance
    end

    it "stops a campaign that was scheduled before the re-categorisation" do
      contact
      campaign = create(:campaign, workspace:, message_template: template, status: "scheduled",
                                   scheduled_at: 1.minute.ago)

      Campaigns::Dispatcher.new(campaign).call

      expect(campaign.reload.status).to eq("scheduled")
      expect(campaign.messages).to be_empty
    end

    it "sends normally once an unsubscribe is present" do
      contact
      template.update!(body: "Our sale is on. Reply STOP to opt out.")
      campaign = create(:campaign, workspace:, message_template: template, status: "scheduled",
                                   scheduled_at: 1.minute.ago)

      Campaigns::Dispatcher.new(campaign).call

      expect(campaign.reload.status).to eq("sending")
      # Re-snapshotted at dispatch: the campaign was created as UTILITY, and the
      # estimate beside it is priced from the live category.
      expect(campaign.template_category).to eq("MARKETING")
    end
  end
end

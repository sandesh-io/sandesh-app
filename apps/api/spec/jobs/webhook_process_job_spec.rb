require "rails_helper"

RSpec.describe WebhookProcessJob do
  let(:workspace) { create(:workspace, phone_number_id: "PN123") }

  def inbound_payload(from:, body:, id: "wamid.#{SecureRandom.hex(6)}", profile_name: nil, timestamp: nil, context: nil)
    message = { "from" => from, "id" => id, "type" => "text", "text" => { "body" => body } }
    message["timestamp"] = timestamp.to_i.to_s if timestamp
    message["context"] = { "id" => context } if context
    {
      "entry" => [ {
        "changes" => [ {
          "value" => {
            "metadata" => { "phone_number_id" => workspace.phone_number_id },
            "contacts" => [ { "wa_id" => from, "profile" => { "name" => profile_name } }.compact ],
            "messages" => [ message ]
          }
        } ]
      } ]
    }
  end

  def run(payload)
    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:)
    described_class.perform_now(event.id)
  end

  it "stores an inbound reply from a known contact and opens the 24h window" do
    contact = create(:contact, workspace:, wa_id: "6141000999", last_inbound_at: nil)
    run(inbound_payload(from: "6141000999", body: "What's the price?"))

    expect(contact.messages.inbound.sole.body).to eq("What's the price?")
    expect(contact.reload.window_open?).to be(true)
  end

  # The regression: a reply from a number we never imported must NOT be dropped.
  it "auto-creates a contact when an unknown number replies" do
    expect {
      run(inbound_payload(from: "9779823430360", body: "Hi, is this available?", profile_name: "Rajnita"))
    }.to change(workspace.contacts, :count).by(1)

    contact = workspace.contacts.find_by(wa_id: "9779823430360")
    expect(contact).to have_attributes(name: "Rajnita", opt_in_status: "unknown")
    expect(contact.messages.inbound.sole.body).to eq("Hi, is this available?")
    expect(contact.window_open?).to be(true)
  end

  it "names an unknown sender by number when Meta sends no profile name" do
    run(inbound_payload(from: "9779823430360", body: "Hello"))
    expect(workspace.contacts.find_by(wa_id: "9779823430360").name).to eq("+9779823430360")
  end

  # Regression: a simulated/demo inbound (injected locally) must NOT open a real 24h
  # window on a live workspace. It has no counterpart on Meta, so any free-form reply the
  # phantom window unlocks is accepted-but-never-delivered. See Message.simulated_wa_id?.
  it "ignores a simulated inbound on a live workspace (no phantom window)" do
    live = create(:workspace, :live, phone_number_id: "PNLIVE")
    contact = create(:contact, workspace: live, wa_id: "9779851177326", last_inbound_at: nil)

    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload: {
      "entry" => [ { "changes" => [ { "value" => {
        "metadata" => { "phone_number_id" => "PNLIVE" },
        "messages" => [ { "from" => "9779851177326", "id" => "wamid.sim.price1", "type" => "text", "text" => { "body" => "price kati ho?" } } ]
      } } ] } ]
    })
    described_class.perform_now(event.id)

    expect(contact.reload.window_open?).to be(false)
    expect(contact.messages.inbound.count).to eq(0)
  end

  # Per LINE, because the window is per (line, contact) and so is the transport:
  # a real second-WABA line inside a workspace with no primary credentials was
  # honouring fabricated inbounds and opening that phantom window (roadmap 9i).
  it "ignores a simulated inbound on a live line whose workspace resolves nothing" do
    mixed = create(:workspace, :live, waba_id: "9001", access_token: nil)
    create(:waba, workspace: mixed, waba_id: "9001", access_token: nil)
    second = create(:waba, workspace: mixed, waba_id: "9002", access_token: "second-token", primary: false)
    line = create(:phone_number, workspace: mixed, waba: second, meta_phone_number_id: "PNSECOND")
    contact = create(:contact, workspace: mixed, wa_id: "9779851177326", last_inbound_at: nil)

    expect(mixed.live?).to be(false)
    expect(line.live?).to be(true)

    event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload: {
      "entry" => [ { "changes" => [ { "value" => {
        "metadata" => { "phone_number_id" => "PNSECOND" },
        "messages" => [ { "from" => "9779851177326", "id" => "wamid.sim.price1", "type" => "text",
                          "text" => { "body" => "price kati ho?" } } ]
      } } ] } ]
    })
    described_class.perform_now(event.id)

    expect(contact.reload.window_open?).to be(false)
    expect(contact.messages.inbound.count).to eq(0)
  end

  it "still stores a simulated inbound on a mock workspace (demo mode)" do
    # mock is the factory default — the simulation tooling must keep working for demos.
    contact = create(:contact, workspace:, wa_id: "9779851177326", last_inbound_at: nil)
    run(inbound_payload(from: "9779851177326", body: "price kati ho?", id: "wamid.sim.price1"))

    expect(contact.reload.window_open?).to be(true)
    expect(contact.messages.inbound.count).to eq(1)
  end

  it "honours STOP by opting the contact out" do
    contact = create(:contact, workspace:, wa_id: "6141000999", opt_in_status: "opted_in")
    run(inbound_payload(from: "6141000999", body: "STOP"))
    expect(contact.reload.opt_in_status).to eq("opted_out")
  end

  it "honours UNSUBSCRIBE with the inbound_keyword evidence trail" do
    contact = create(:contact, workspace:, wa_id: "6141000998", opt_in_status: "opted_in")
    run(inbound_payload(from: "6141000998", body: "UNSUBSCRIBE"))

    expect(contact.reload.opt_in_status).to eq("opted_out")
    expect(contact.consent_events.order(:created_at).last)
      .to have_attributes(event: "opted_out", source: "inbound_keyword")
  end

  describe "button-tap opt-outs" do
    def raw_inbound(message)
      {
        "entry" => [ { "changes" => [ { "value" => {
          "metadata" => { "phone_number_id" => workspace.phone_number_id },
          "messages" => [ message ]
        } } ] } ]
      }
    end

    # A tapped quick-reply "Stop" button arrives as type "button" with no text key —
    # an advertised unsubscribe button must work, or the opt-out promise is a lie.
    it "opts out on a quick-reply button tap (type: button)" do
      contact = create(:contact, workspace:, wa_id: "6141000997", opt_in_status: "opted_in")

      run(raw_inbound(
        "from" => "6141000997", "id" => "wamid.btn1", "type" => "button",
        "button" => { "text" => "Stop", "payload" => "STOP_PROMOS" }
      ))

      expect(contact.reload.opt_in_status).to eq("opted_out")
      expect(contact.consent_events.order(:created_at).last)
        .to have_attributes(event: "opted_out", source: "inbound_keyword")
      expect(contact.messages.inbound.sole.body).to eq("Stop")
    end

    it "opts out on an interactive button reply" do
      contact = create(:contact, workspace:, wa_id: "6141000996", opt_in_status: "opted_in")

      run(raw_inbound(
        "from" => "6141000996", "id" => "wamid.btn2", "type" => "interactive",
        "interactive" => { "button_reply" => { "id" => "stop", "title" => "Stop" } }
      ))

      expect(contact.reload.opt_in_status).to eq("opted_out")
      expect(contact.messages.inbound.sole.body).to eq("Stop")
    end
  end

  # Regression: a previous attempt stored the message row, then died before the
  # opt-out. Dropping the STOP on retry because "the message already exists" would
  # permanently lose an unsubscribe — the opt-out must run outside the dedupe guard.
  it "still honours STOP on retry when the message row already exists" do
    workspace.update!(auto_reply_enabled: true)
    contact = create(:contact, workspace:, wa_id: "6141000995", opt_in_status: "opted_in")
    create(:message, workspace:, contact:, direction: "inbound", body: "STOP",
                     status: "delivered", wa_message_id: "wamid.retry.stop")

    expect {
      run(inbound_payload(from: "6141000995", body: "STOP", id: "wamid.retry.stop"))
    }.not_to change(Message, :count)

    expect(AutoReplyJob).not_to have_been_enqueued # no second bot reply either
    expect(contact.reload.opt_in_status).to eq("opted_out")
    expect(contact.consent_events.order(:created_at).last)
      .to have_attributes(event: "opted_out", source: "inbound_keyword")
  end

  # Regression: same partial-failure shape as STOP above — the row was stored, the
  # crash landed before last_inbound_at. Retry must still open the 24h window, or the
  # inbox shows a reply the agent can never answer free-form.
  it "still opens the 24h window on retry when the message row already exists" do
    contact = create(:contact, workspace:, wa_id: "6141000994", last_inbound_at: nil)
    create(:message, workspace:, contact:, direction: "inbound", body: "hello",
                     status: "delivered", wa_message_id: "wamid.retry.window")

    expect {
      run(inbound_payload(from: "6141000994", body: "hello", id: "wamid.retry.window"))
    }.not_to change(Message, :count)

    expect(contact.reload.window_open?).to be(true)
  end

  it "does not walk last_inbound_at backwards when an older inbound is redelivered" do
    contact = create(:contact, workspace:, wa_id: "6141000993", last_inbound_at: 1.hour.ago)
    create(:message, workspace:, contact:, direction: "inbound", body: "old",
                     status: "delivered", wa_message_id: "wamid.old.redeliver", created_at: 3.days.ago)

    run(inbound_payload(from: "6141000993", body: "old", id: "wamid.old.redeliver"))

    expect(contact.reload.last_inbound_at).to be_within(1.minute).of(1.hour.ago)
  end

  # Meta runs the 24h window from the customer's send time, not our processing time.
  # A webhook delivered late (outage backlog, retry backoff) must not hold the local
  # window open after Meta already closed it — the free-form send would fail upstream.
  it "anchors the window to Meta's inbound timestamp, not processing time" do
    contact = create(:contact, workspace:, wa_id: "6141000992", last_inbound_at: nil)
    run(inbound_payload(from: "6141000992", body: "hi", timestamp: 20.hours.ago))

    expect(contact.reload.last_inbound_at).to be_within(1.minute).of(20.hours.ago)
  end

  it "does not open a window for an inbound Meta timestamped beyond 24h ago" do
    contact = create(:contact, workspace:, wa_id: "6141000991", last_inbound_at: nil)
    run(inbound_payload(from: "6141000991", body: "hi", timestamp: 25.hours.ago))

    expect(contact.reload.window_open?).to be(false)
    expect(contact.messages.inbound.count).to eq(1) # still lands in the inbox
  end

  it "clamps a clock-skewed future timestamp to now" do
    contact = create(:contact, workspace:, wa_id: "6141000990", last_inbound_at: nil)
    run(inbound_payload(from: "6141000990", body: "hi", timestamp: 2.hours.from_now))

    expect(contact.reload.last_inbound_at).to be <= Time.current
    expect(contact.window_open?).to be(true)
  end

  describe "delivery receipts" do
    def receipt_payload(id:, status:, errors: nil)
      {
        "entry" => [ { "changes" => [ { "value" => {
          "metadata" => { "phone_number_id" => workspace.phone_number_id },
          "statuses" => [ { "id" => id, "status" => status, "errors" => errors }.compact ]
        } } ] } ]
      }
    end

    it "records Meta's error verdict on a failed receipt" do
      message = create(:message, workspace:, status: "sent", wa_message_id: "wamid.out.err1")

      run(receipt_payload(id: "wamid.out.err1", status: "failed",
                          errors: [ { "code" => 131049, "title" => "Frequency cap hit" } ]))

      expect(message.reload).to have_attributes(status: "failed", error_message: "131049: Frequency cap hit")
    end

    # 131050 = the user tapped WhatsApp's own "stop marketing messages" — an opt-out
    # signal as binding as an inbound STOP, delivered as a failed receipt.
    it "opts the contact out on Meta's marketing opt-out code (131050)" do
      contact = create(:contact, workspace:, opt_in_status: "opted_in")
      create(:message, workspace:, contact:, status: "sent", wa_message_id: "wamid.out.opt1")

      run(receipt_payload(id: "wamid.out.opt1", status: "failed",
                          errors: [ { "code" => 131050, "title" => "Marketing messages stopped" } ]))

      expect(contact.reload.opt_in_status).to eq("opted_out")
      expect(contact.consent_events.order(:created_at).last)
        .to have_attributes(event: "opted_out", source: "meta_marketing_optout")
    end

    # Regression: Meta retries + out-of-order delivery mean a `failed` receipt can land
    # after the message was already read. It must neither regress the status nor bill
    # the campaign funnel twice (delivered AND failed for the same message).
    it "ignores a late failed receipt after read — no status regression, no failed_count bump" do
      campaign = create(:campaign, workspace:)
      message = create(:message, workspace:, campaign:, status: "read", wa_message_id: "wamid.out.read1")

      run(receipt_payload(id: "wamid.out.read1", status: "failed"))

      expect(message.reload.status).to eq("read")
      expect(campaign.reload.failed_count).to eq(0)
    end

    it "still counts a failed receipt that lands before delivery" do
      campaign = create(:campaign, workspace:)
      message = create(:message, workspace:, campaign:, status: "sent", wa_message_id: "wamid.out.sent1")

      run(receipt_payload(id: "wamid.out.sent1", status: "failed"))

      expect(message.reload.status).to eq("failed")
      expect(campaign.reload.failed_count).to eq(1)
    end
  end

  describe "tenant routing" do
    it "never guesses a tenant for an unknown phone_number_id — acked, no workspace touched" do
      workspace # the would-be Workspace.first
      payload = inbound_payload(from: "9779800000001", body: "hello")
      payload["entry"][0]["changes"][0]["value"]["metadata"]["phone_number_id"] = "PN_NOBODY"

      event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:)
      expect { described_class.perform_now(event.id) }
        .to not_change(Contact, :count)
        .and not_change(Message, :count)

      event.reload
      expect(event.processed_at).to be_present # acked — Meta must not keep retrying
      expect(event.processing_error).to include("PN_NOBODY")
    end

    it "still processes delivery receipts alongside an unroutable change" do
      message = create(:message, workspace:, status: "sent", wa_message_id: "wamid.out1")
      event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload: {
        "entry" => [ { "changes" => [ { "value" => {
          "metadata" => { "phone_number_id" => "PN_NOBODY" },
          "statuses" => [ { "id" => "wamid.out1", "status" => "delivered" } ]
        } } ] } ]
      })

      described_class.perform_now(event.id)
      expect(message.reload.status).to eq("delivered")
    end
  end

  describe "template status updates" do
    def status_event(event_name, template_id, reason: nil)
      WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload: {
        "entry" => [ { "changes" => [ {
          "field" => "message_template_status_update",
          "value" => { "event" => event_name, "message_template_id" => template_id, "reason" => reason }.compact
        } ] } ]
      })
    end

    it "drives a template pending → approved → rejected from Meta's verdicts" do
      template = create(:message_template, workspace:, status: "pending", meta_template_id: "meta-77")

      described_class.perform_now(status_event("APPROVED", "meta-77").id)
      expect(template.reload).to have_attributes(status: "approved", rejected_reason: nil)

      described_class.perform_now(status_event("REJECTED", "meta-77", reason: "INVALID_FORMAT").id)
      expect(template.reload).to have_attributes(status: "rejected", rejected_reason: "INVALID_FORMAT")
    end

    it "records the pause reason so the UI can explain it" do
      template = create(:message_template, workspace:, status: "approved", meta_template_id: "meta-88")

      described_class.perform_now(status_event("PAUSED", "meta-88", reason: "Negative feedback").id)
      expect(template.reload).to have_attributes(status: "paused", rejected_reason: "Negative feedback")
    end

    it "ignores verdicts for unknown templates without erroring" do
      event = status_event("APPROVED", "meta-nobody")
      described_class.perform_now(event.id)
      expect(event.reload.processed_at).to be_present
      expect(event.processing_error).to be_nil
    end
  end

  describe "inbound reactions" do
    # Meta omits the `emoji` key entirely when the customer removes a reaction.
    def reaction_payload(from:, target:, emoji: nil, id: "wamid.reaction.1")
      reaction = { "message_id" => target }
      reaction["emoji"] = emoji if emoji
      {
        "entry" => [ {
          "changes" => [ {
            "value" => {
              "metadata" => { "phone_number_id" => workspace.phone_number_id },
              "contacts" => [ { "wa_id" => from } ],
              "messages" => [ { "from" => from, "id" => id, "type" => "reaction", "reaction" => reaction } ]
            }
          } ]
        } ]
      }
    end

    let(:contact) { create(:contact, workspace:, wa_id: "6141000999", last_inbound_at: nil) }
    let!(:target) { create(:message, workspace:, contact:, wa_message_id: "wamid.ours.1") }

    it "records the customer's reaction without adding a message bubble" do
      expect { run(reaction_payload(from: contact.wa_id, target: "wamid.ours.1", emoji: "❤️")) }
        .not_to change(workspace.messages, :count)

      expect(target.reactions.sole).to have_attributes(actor: "contact", emoji: "❤️", user_id: nil)
    end

    it "opens the 24h window — a reaction is still an inbound user event" do
      run(reaction_payload(from: contact.wa_id, target: "wamid.ours.1", emoji: "👍"))

      expect(contact.reload.window_open?).to be(true)
      # The thread's own window (the one the reply gate enforces) moves too.
      expect(workspace.conversations.find_by(contact_id: contact.id).window_open?).to be(true)
    end

    it "replaces the previous emoji instead of stacking" do
      run(reaction_payload(from: contact.wa_id, target: "wamid.ours.1", emoji: "👍", id: "wamid.r1"))
      run(reaction_payload(from: contact.wa_id, target: "wamid.ours.1", emoji: "😂", id: "wamid.r2"))

      expect(target.reactions.count).to eq(1)
      expect(target.reactions.sole.emoji).to eq("😂")
    end

    it "removes the reaction when the emoji key is omitted" do
      MessageReaction.set!(message: target, actor: "contact", emoji: "👍")

      run(reaction_payload(from: contact.wa_id, target: "wamid.ours.1"))

      expect(target.reactions).to be_empty
    end

    it "leaves the agent's reaction alone when the customer clears theirs" do
      agent = create(:user, workspace:)
      MessageReaction.set!(message: target, actor: "contact", emoji: "👍")
      MessageReaction.set!(message: target, actor: "agent", emoji: "🙏", user: agent)

      run(reaction_payload(from: contact.wa_id, target: "wamid.ours.1"))

      expect(target.reactions.pluck(:actor)).to eq([ "agent" ])
    end

    # Tenant/thread safety: a reaction quoting a message that belongs to a different
    # contact must not decorate it, even inside the same workspace.
    it "ignores a reaction from someone other than the target's contact" do
      other = create(:contact, workspace:, wa_id: "6141000888")

      run(reaction_payload(from: other.wa_id, target: "wamid.ours.1", emoji: "👍"))

      expect(target.reactions).to be_empty
    end

    it "drops a reaction quoting a message we don't have, and still acks the event" do
      event = WebhookEvent.ingest!(
        dedupe_key: SecureRandom.hex,
        payload: reaction_payload(from: contact.wa_id, target: "wamid.someone-elses", emoji: "👍")
      )
      described_class.perform_now(event.id)

      expect(event.reload.processed_at).to be_present
      expect(MessageReaction.count).to eq(0)
    end

    it "ignores a reaction pointed at another contact's message" do
      other = create(:contact, workspace:, wa_id: "6141000111")
      theirs = create(:message, workspace:, contact: other, wa_message_id: "wamid.theirs.1")

      run(reaction_payload(from: contact.wa_id, target: "wamid.theirs.1", emoji: "👍"))

      expect(theirs.reactions).to be_empty
    end
  end

  it "is idempotent — a re-delivered inbound is not stored twice" do
    payload = inbound_payload(from: "6141000999", body: "hey", id: "wamid.fixed")
    create(:contact, workspace:, wa_id: "6141000999")

    run(payload)
    run(payload)

    expect(workspace.messages.inbound.where(wa_message_id: "wamid.fixed").count).to eq(1)
  end

  describe "campaign reply linkage" do
    let(:contact) { create(:contact, workspace:, wa_id: "6141000999") }
    let(:campaign) { create(:campaign, workspace:) }
    let!(:sent) do
      create(:message, workspace:, contact:, campaign:,
             direction: "outbound", wa_message_id: "wamid.out.camp1")
    end

    def reply(id:, context: "wamid.out.camp1", from: "6141000999")
      run(inbound_payload(from:, body: "yes please", id:, context:))
    end

    it "stores the quoted wamid and bumps replied_count when an inbound quotes a campaign message" do
      expect { reply(id: "wamid.reply.1") }
        .to change { campaign.reload.replied_count }.by(1)

      expect(workspace.messages.inbound.find_by(wa_message_id: "wamid.reply.1").context_wa_message_id)
        .to eq("wamid.out.camp1")
    end

    it "counts a repeat reply to the same message only once" do
      reply(id: "wamid.reply.1")
      expect { reply(id: "wamid.reply.2") }
        .not_to change { campaign.reload.replied_count }
    end

    it "does not double-count when the same inbound is re-delivered" do
      reply(id: "wamid.reply.1")
      expect { reply(id: "wamid.reply.1") }
        .not_to change { campaign.reload.replied_count }
    end

    it "ignores a reply that quotes a non-campaign message" do
      create(:message, workspace:, contact:, campaign: nil,
             direction: "outbound", wa_message_id: "wamid.out.plain")

      expect { reply(id: "wamid.reply.1", context: "wamid.out.plain") }
        .not_to change { campaign.reload.replied_count }
    end

    it "ignores a reply quoting an unknown wamid" do
      expect { reply(id: "wamid.reply.1", context: "wamid.nonexistent") }
        .not_to change { campaign.reload.replied_count }
    end
  end

  describe "phone-number routing" do
    it "stamps the inbound with the receiving line and opens that thread's window" do
      sent_at = 10.minutes.ago
      run(inbound_payload(from: "6141000999", body: "hi", timestamp: sent_at))

      message = workspace.messages.inbound.sole
      expect(message.phone_number).to eq(workspace.default_phone_number)

      convo = workspace.conversations.sole
      expect(convo.phone_number_id).to eq(workspace.default_phone_number.id)
      expect(convo.last_inbound_at).to be_within(1.second).of(sent_at)
      expect(convo.window_open?).to be(true)
    end

    # The documented single-business `.env` go-live: workspace column NULL, so the
    # default row never learned its Meta id. A STOP arriving there must still be
    # routed (self-heal adoption) — dropping an unsubscribe is a legal failure.
    it "adopts the ENV-configured number onto the lone live workspace so a STOP is honoured" do
      env_workspace = create(:workspace, access_token: "env-era-token") # no phone_number_id column
      contact = create(:contact, workspace: env_workspace, wa_id: "6141000777")

      with_env("WHATSAPP_PHONE_NUMBER_ID" => "PNENV") do
        payload = inbound_payload(from: "6141000777", body: "STOP")
        payload["entry"][0]["changes"][0]["value"]["metadata"] = { "phone_number_id" => "PNENV" }
        described_class.perform_now(WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:).id)
      end

      expect(env_workspace.default_phone_number.reload.meta_phone_number_id).to eq("PNENV")
      expect(contact.reload.opt_in_status).to eq("opted_out")
    end

    # With a bound workspace the install is explicitly multi-tenant: adoption
    # follows the binding, and a bystander never inherits the ENV line.
    it "adopts the ENV number onto the bound workspace, not onto a bystander" do
      owner = create(:workspace, access_token: "env-era-token")
      bystander = create(:workspace, access_token: "env-era-token")
      contact = create(:contact, workspace: owner, wa_id: "6141000779")

      with_env("WHATSAPP_PHONE_NUMBER_ID" => "PNBOUND", "WHATSAPP_ENV_WORKSPACE_ID" => owner.id.to_s) do
        payload = inbound_payload(from: "6141000779", body: "STOP")
        payload["entry"][0]["changes"][0]["value"]["metadata"] = { "phone_number_id" => "PNBOUND" }
        described_class.perform_now(WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:).id)
      end

      expect(owner.default_phone_number.reload.meta_phone_number_id).to eq("PNBOUND")
      expect(bystander.default_phone_number.reload.meta_phone_number_id).to be_nil
      expect(contact.reload.opt_in_status).to eq("opted_out")
    end

    it "refuses ENV adoption in production when no workspace is bound" do
      allow(Rails.env).to receive(:production?).and_return(true)
      workspace = create(:workspace, access_token: "env-era-token")
      contact = create(:contact, workspace:, wa_id: "6141000780")

      with_env("WHATSAPP_PHONE_NUMBER_ID" => "PNPROD") do
        payload = inbound_payload(from: "6141000780", body: "STOP")
        payload["entry"][0]["changes"][0]["value"]["metadata"] = { "phone_number_id" => "PNPROD" }
        described_class.perform_now(WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:).id)
      end

      expect(PhoneNumber.find_by(meta_phone_number_id: "PNPROD")).to be_nil
      expect(contact.reload.opt_in_status).not_to eq("opted_out")
    end

    it "refuses ENV adoption when more than one workspace could match — never guess a tenant" do
      two = [ create(:workspace, access_token: "t1"), create(:workspace, access_token: "t2") ]
      contact = create(:contact, workspace: two.first, wa_id: "6141000778")

      with_env("WHATSAPP_PHONE_NUMBER_ID" => "PNENV2") do
        payload = inbound_payload(from: "6141000778", body: "STOP")
        payload["entry"][0]["changes"][0]["value"]["metadata"] = { "phone_number_id" => "PNENV2" }
        described_class.perform_now(WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:).id)
      end

      expect(PhoneNumber.find_by(meta_phone_number_id: "PNENV2")).to be_nil
      expect(contact.reload.opt_in_status).not_to eq("opted_out")
    end

    # Latent-misroute regression: unconnected workspaces hold a phone_numbers row
    # with a NULL meta id. An event whose metadata carries no phone_number_id must
    # be recorded as unroutable — never "matched" to one of those NULL rows.
    it "records an event with no phone_number_id as unroutable instead of guessing" do
      bystander = create(:workspace) # unconnected: meta id NULL
      payload = inbound_payload(from: "6141000999", body: "hi")
      payload["entry"][0]["changes"][0]["value"]["metadata"] = {}

      event = WebhookEvent.ingest!(dedupe_key: SecureRandom.hex, payload:)
      described_class.perform_now(event.id)

      expect(bystander.messages.count).to eq(0)
      expect(Message.count).to eq(0)
      expect(event.reload.processing_error).to match(/unroutable/)
    end
  end
end

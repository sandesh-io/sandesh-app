module Ai
  # Generates an auto-reply for one inbound customer message.
  # Resolution order: workspace keyword rules → Claude (if configured) → nil (human handles).
  #
  # Compliance: business-scoped bot only (Meta banned general-purpose AI chatbots
  # on WhatsApp, Jan 2026). The system prompt hard-scopes answers to this business.
  class Responder
    MODEL = ENV.fetch("AUTO_REPLY_MODEL", "claude-opus-4-8")
    HISTORY_TURNS = 10

    def initialize(workspace)
      @workspace = workspace
    end

    # Returns a reply string, or nil when no rule matches and no LLM is configured
    # (or the LLM declines/errors) — nil means a human should follow up.
    def call(contact:, inbound_body:)
      rule_reply(inbound_body) || claude_reply(contact, inbound_body)
    end

    private

    def rule_reply(body)
      down = body.downcase
      rule = Array(@workspace.auto_reply_rules).find do |r|
        Array(r["keywords"]).any? { |k| down.include?(k.to_s.downcase) }
      end
      rule && rule["reply"].presence
    end

    def claude_reply(contact, inbound_body)
      return nil unless llm_configured?

      client = Anthropic::Client.new
      response = client.messages.create(
        model: MODEL,
        max_tokens: 1024,
        system_: system_prompt,
        messages: conversation_history(contact, inbound_body)
      )

      text = response.content.filter_map { |b| b.text if b.type == :text }.join.strip
      text.presence
    rescue Anthropic::Errors::APIStatusError, Anthropic::Errors::APIConnectionError => e
      Rails.logger.warn("auto-reply LLM failed: #{e.class} #{e.message}")
      nil
    end

    def llm_configured?
      ENV["ANTHROPIC_API_KEY"].present? || ENV["ANTHROPIC_AUTH_TOKEN"].present?
    end

    def system_prompt
      <<~PROMPT
        You are the WhatsApp customer assistant for "#{@workspace.name}".

        Business information (your ONLY source of truth):
        #{@workspace.business_profile.presence || "No business details provided yet."}

        Rules:
        - Reply in the SAME language and script the customer used — Nepali (Devanagari),
          romanized Nepali, English, or a mix. Match their style.
        - Answer ONLY questions about this business using the information above.
          For anything outside it — other topics, other companies, general knowledge,
          personal advice — politely say a team member will follow up shortly.
        - If the business information doesn't cover the question, say a team member
          will confirm and get back to them. NEVER invent prices, stock, or policies.
        - Keep replies short and WhatsApp-friendly: 1-3 sentences, warm and helpful.
        - If the customer wants to stop receiving messages, tell them to reply STOP.
      PROMPT
    end

    def conversation_history(contact, inbound_body)
      history = contact.messages.order(created_at: :desc).limit(HISTORY_TURNS).reverse.map do |m|
        { role: m.direction == "inbound" ? "user" : "assistant", content: m.body }
      end
      history << { role: "user", content: inbound_body } unless history.last == { role: "user", content: inbound_body }
      # API requires the first message to be from the user
      history.shift while history.first && history.first[:role] == "assistant" && history.size > 1
      history
    end
  end
end

# Demo workspace + AU/UK-flavoured seed data. Idempotent.
workspace = Workspace.find_or_create_by!(name: "Sandesh HQ")

contacts = [
  [ "Olivia Bennett",  "61411000001", %w[customer sydney] ],
  [ "Jack Nguyen",     "61411000002", %w[customer melbourne] ],
  [ "Charlotte Doyle", "447710000003", %w[customer london vip] ],
  [ "Harry Patel",     "447710000004", %w[lead london] ],
  [ "Amelia Clarke",   "614110000005", %w[lead brisbane] ],
  [ "Rajan Shrestha",  "447710000006", %w[customer vip] ]
]
contacts.each do |name, wa_id, tags|
  workspace.contacts.find_or_create_by!(wa_id:) do |c|
    c.name = name
    c.tags = tags
    c.opt_in_status = "opted_in"
    c.opted_in_at = 2.weeks.ago
    c.opt_in_source = "website_form"
  end
end

workspace.message_templates.find_or_create_by!(name: "spring_sale", language: "en") do |t|
  t.category = "MARKETING"
  t.status = "approved"
  t.body = "Hi {{1}}! Our spring sale is live — {{2}} off everything this week. Reply STOP to opt out."
  t.variables = [ "Customer name", "Discount" ]
end

workspace.message_templates.find_or_create_by!(name: "order_update", language: "en") do |t|
  t.category = "UTILITY"
  t.status = "approved"
  t.body = "Hi {{1}}, your order {{2}} has shipped and will arrive by {{3}}."
  t.variables = [ "Customer name", "Order number", "ETA" ]
end

puts "Seeded: #{Workspace.count} workspace, #{Contact.count} contacts, #{MessageTemplate.count} templates"

workspace.users.find_or_create_by!(email: "owner@sandesh.dev") do |u|
  u.name = "Rajesh Regmi"
  u.role = "owner"
  u.password = "password1234"
end
puts "Seeded user: owner@sandesh.dev / password1234"

# Platform operator (admin console). Dev only — a known-password cross-tenant
# super admin must never reach production seeds; real admins come from
# `rake admin:create`.
if Rails.env.development?
  AdminUser.find_or_create_by!(email: "admin@sandesh.dev") do |a|
    a.name = "Sandesh Operator"
    a.role = "super_admin"
    a.password = "password1234"
  end
  puts "Seeded admin: admin@sandesh.dev / password1234"
end

# Per-message pricing deck (USD micros per delivered message). Approximate
# published Meta rates by market × category; effective-dated so future rate
# changes append a new row rather than mutating history.
RATES = {
  # market => { MARKETING, UTILITY, AUTHENTICATION }  (in micros)
  "AU"      => [ 61_600, 28_000, 28_000 ],
  "GB"      => [ 49_000, 20_000, 20_000 ],
  "NP"      => [ 73_200, 11_300, 11_300 ],
  "DEFAULT" => [ 50_000, 20_000, 20_000 ]
}
RATES.each do |market, (mkt, util, auth)|
  { "MARKETING" => mkt, "UTILITY" => util, "AUTHENTICATION" => auth }.each do |category, micros|
    MessageRate.find_or_create_by!(category:, market:, effective_from: Date.new(2026, 1, 1)) do |r|
      r.price_micros = micros
    end
  end
end
puts "Seeded #{MessageRate.count} message rates"

# Canned replies (typed as /shortcut in the composer)
[
  [ "hours", "Opening hours", "We're open Mon-Sat, 9am-6pm. How can we help, {{name}}?" ],
  [ "thanks", "Thank you", "Thank you {{name}}! Let us know if there's anything else we can do." ],
  [ "shipping", "Shipping info", "Hi {{name}}, standard delivery is 2-3 business days. Free across Sydney metro!" ],
  [ "stock", "Check stock", "Let me check that for you, {{name}} — one moment please." ]
].each do |shortcut, title, body|
  workspace.canned_replies.find_or_create_by!(shortcut:) { |r| r.title = title; r.body = body }
end

# Backfill conversations for any contact that already has messages
workspace.contacts.joins(:messages).distinct.find_each do |contact|
  convo = workspace.conversations.find_or_create_by!(contact:)
  convo.update!(
    last_customer_at: contact.messages.inbound.maximum(:created_at),
    last_agent_at: contact.messages.outbound.maximum(:created_at),
    last_inbound_at: contact.last_inbound_at
  )
end
puts "Seeded #{workspace.canned_replies.count} canned replies, #{workspace.conversations.count} conversations"

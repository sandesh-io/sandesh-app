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

# Per-message pricing deck (USD micros per delivered message). Approximate
# published Meta rates by market × category; effective-dated so future rate
# changes append a new row rather than mutating history.
RATES = {
  # market => { MARKETING, UTILITY, AUTHENTICATION }  (in micros)
  "AU"      => [61_600, 28_000, 28_000],
  "GB"      => [49_000, 20_000, 20_000],
  "NP"      => [73_200, 11_300, 11_300],
  "DEFAULT" => [50_000, 20_000, 20_000]
}
RATES.each do |market, (mkt, util, auth)|
  { "MARKETING" => mkt, "UTILITY" => util, "AUTHENTICATION" => auth }.each do |category, micros|
    MessageRate.find_or_create_by!(category:, market:, effective_from: Date.new(2026, 1, 1)) do |r|
      r.price_micros = micros
    end
  end
end
puts "Seeded #{MessageRate.count} message rates"

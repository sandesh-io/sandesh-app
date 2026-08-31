module Templates
  # Curated starter templates by use-case. "Use this" prefills the builder so a
  # new business is one edit away from their first approved template — a strong
  # onboarding + selling hook (every premium competitor ships a gallery).
  LIBRARY = [
    {
      key: "order_confirmation", title: "Order confirmation", use_case: "E-commerce", category: "UTILITY",
      header_type: "text", header_text: "Order confirmed 🎉", footer_text: "Thank you for shopping with us",
      body: "Hi {{1}}, your order {{2}} is confirmed and will be delivered by {{3}}. We'll notify you when it ships.",
      # The Track order link ends in {{1}}: WhatsApp locks the domain and path at
      # approval and lets only the tail vary, so the campaign (or a 1:1 send)
      # supplies the reference and the button resolves per recipient.
      variables: [ "Customer name", "Order number", "Delivery date", "Track order suffix" ],
      sample_values: [ "Priya", "#4821", "Fri 19 Jul", "4821" ],
      buttons: [ { "type" => "url", "text" => "Track order", "url" => "https://example.com/track/{{1}}" } ]
    },
    {
      key: "delivery_update", title: "Out for delivery", use_case: "Logistics", category: "UTILITY",
      header_type: "text", header_text: "On its way 🚚", footer_text: nil,
      body: "Hi {{1}}, your order {{2}} is out for delivery and should arrive today. Reply here if you have any questions.",
      variables: [ "Customer name", "Order number" ], sample_values: [ "Aarav", "#4821" ], buttons: []
    },
    {
      key: "abandoned_cart", title: "Abandoned cart nudge", use_case: "Marketing", category: "MARKETING",
      header_type: "image", header_text: nil, footer_text: "Reply STOP to opt out",
      body: "Hi {{1}}, you left {{2}} in your cart! Complete your order in the next 24 hours and enjoy {{3}} off.",
      variables: [ "Customer name", "Product", "Discount" ], sample_values: [ "Mia", "the Pashmina Shawl", "10%" ],
      buttons: [
        { "type" => "url", "text" => "Complete order", "url" => "https://example.com/cart" },
        { "type" => "quick_reply", "text" => "Stop promotions" }
      ]
    },
    {
      key: "sale_announcement", title: "Sale announcement", use_case: "Marketing", category: "MARKETING",
      header_type: "text", header_text: "{{1}} Sale is live!", footer_text: "Reply STOP to unsubscribe",
      body: "Namaste {{1}}! Our {{2}} sale is on — {{3}} off everything until {{4}}. Don't miss out!",
      variables: [ "Customer name", "Occasion", "Discount", "End date" ],
      sample_values: [ "Rajesh", "Dashain", "20%", "Kojagrat Purnima" ],
      buttons: [ { "type" => "url", "text" => "Shop now", "url" => "https://example.com/sale" } ]
    },
    {
      key: "otp", title: "One-time passcode", use_case: "Security", category: "AUTHENTICATION",
      header_type: "none", header_text: nil, footer_text: "This code expires in 5 minutes",
      body: "{{1}} is your verification code. For your security, do not share this code with anyone.",
      variables: [ "Code" ], sample_values: [ "482913" ],
      buttons: [ { "type" => "quick_reply", "text" => "Copy code" } ]
    },
    {
      key: "appointment_reminder", title: "Appointment reminder", use_case: "Services", category: "UTILITY",
      header_type: "text", header_text: "Appointment reminder", footer_text: nil,
      body: "Hi {{1}}, this is a reminder for your appointment on {{2}} at {{3}}. Reply here to reschedule.",
      variables: [ "Customer name", "Date", "Time" ], sample_values: [ "Charlotte", "Mon 21 Jul", "3:00 PM" ],
      buttons: [ { "type" => "phone", "text" => "Call us", "phone" => "+61400000000" } ]
    },
    {
      key: "feedback_request", title: "Feedback request", use_case: "Post-purchase", category: "MARKETING",
      header_type: "none", header_text: nil, footer_text: "Reply STOP to opt out",
      body: "Hi {{1}}, thanks for choosing us! How was your experience with {{2}}? Your feedback helps us improve.",
      variables: [ "Customer name", "Product/service" ], sample_values: [ "Liam", "your recent order" ],
      buttons: [
        { "type" => "quick_reply", "text" => "Loved it 😍" },
        { "type" => "quick_reply", "text" => "Could be better" }
      ]
    },
    {
      key: "welcome", title: "Welcome message", use_case: "Onboarding", category: "MARKETING",
      header_type: "text", header_text: "Welcome to {{1}}!", footer_text: "Reply STOP to opt out",
      body: "Hi {{1}}, welcome aboard! 🎉 We're thrilled to have you. Reply here anytime — we're happy to help.",
      variables: [ "Customer name" ], sample_values: [ "Elina" ],
      buttons: [ { "type" => "url", "text" => "Explore", "url" => "https://example.com" } ]
    }
  ].freeze
end

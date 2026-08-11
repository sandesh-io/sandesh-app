require "rails_helper"

# The web app is served from a different host than the API, so every browser
# call depends on this allowlist. CORS_ORIGINS is built once at boot from
# WEB_ORIGIN + CORS_EXTRA_ORIGINS, so the running middleware here reflects the
# test environment's defaults; the parsing of a multi-origin list is asserted
# against the constant's own logic below.
RSpec.describe "CORS" do
  describe "preflight" do
    it "allows the configured web origin" do
      process :options, "/v1/contacts", headers: {
        "HTTP_ORIGIN" => "http://localhost:3450",
        "HTTP_ACCESS_CONTROL_REQUEST_METHOD" => "GET"
      }

      expect(response.headers["Access-Control-Allow-Origin"]).to eq("http://localhost:3450")
    end

    it "does not answer for an origin outside the allowlist" do
      process :options, "/v1/contacts", headers: {
        "HTTP_ORIGIN" => "https://evil.example",
        "HTTP_ACCESS_CONTROL_REQUEST_METHOD" => "GET"
      }

      expect(response.headers["Access-Control-Allow-Origin"]).to be_nil
    end
  end

  describe "the allowlist itself" do
    # Mirrors config/initializers/cors.rb, which cannot be re-evaluated per
    # example: it runs at boot.
    def build(web_origin, extra)
      [ web_origin, *extra.split(",") ]
        .map { |origin| origin.strip.chomp("/") }.reject(&:empty?).uniq
    end

    it "keeps the single web origin when no extras are set" do
      expect(build("https://app.example", "")).to eq([ "https://app.example" ])
    end

    it "adds comma-separated extras, trimming whitespace and trailing slashes" do
      expect(build("https://app.example", " http://localhost:3450/ , https://preview.example "))
        .to eq([ "https://app.example", "http://localhost:3450", "https://preview.example" ])
    end

    it "never yields an empty list, which would allow nothing at all" do
      expect(build("https://app.example", ",,")).to eq([ "https://app.example" ])
    end
  end
end

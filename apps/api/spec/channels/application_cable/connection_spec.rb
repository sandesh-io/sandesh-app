require "rails_helper"

RSpec.describe ApplicationCable::Connection do
  let(:workspace) { create(:workspace) }
  let(:user) { create(:user, workspace:) }

  it "identifies the user and their workspace from a valid ticket" do
    connect "/cable?ticket=#{user.cable_ticket}"

    expect(connection.current_user).to eq(user)
    expect(connection.current_workspace).to eq(workspace)
  end

  it "rejects a handshake with no ticket" do
    expect { connect "/cable" }.to have_rejected_connection
  end

  it "rejects a garbage ticket" do
    expect { connect "/cable?ticket=not-a-ticket" }.to have_rejected_connection
  end

  # The whole point of the separate purpose: a stolen 30-day session token must
  # not be usable as a socket credential, and vice versa.
  it "rejects the long-lived api token used as a ticket" do
    expect { connect "/cable?ticket=#{user.api_token}" }.to have_rejected_connection
  end

  it "rejects a ticket presented to /v1 as a bearer token" do
    expect(User.from_token(user.cable_ticket)).to be_nil
  end

  it "rejects an expired ticket" do
    ticket = user.cable_ticket

    travel(User::CABLE_TOKEN_TTL + 1.second) do
      expect { connect "/cable?ticket=#{ticket}" }.to have_rejected_connection
    end
  end

  # Same revocation the bearer token has: the password salt is signed into the
  # ticket, so a password change kills sockets that have not opened yet.
  it "rejects a ticket minted before a password change" do
    ticket = user.cable_ticket
    user.update!(password: "a-brand-new-password")

    expect { connect "/cable?ticket=#{ticket}" }.to have_rejected_connection
  end

  it "rejects a disabled user" do
    user.disable!

    expect { connect "/cable?ticket=#{user.cable_ticket}" }.to have_rejected_connection
  end

  it "rejects a suspended workspace" do
    workspace.update!(suspended_at: Time.current)

    expect { connect "/cable?ticket=#{user.cable_ticket}" }.to have_rejected_connection
  end

  # A WebSocket handshake is exempt from CORS, so this allowlist — not cors.rb —
  # is what stops any page on the internet from opening an authenticated socket
  # with a ticket it phished. Widening it to a catch-all regex would be silent.
  describe "origin allowlist" do
    let(:origins) { Rails.application.config.action_cable.allowed_request_origins }

    # The two lists are built from the same env vars by the same expression, in
    # two places, because application.rb is evaluated long before initializers
    # and cannot read CORS_ORIGINS. This is the guard on that duplication: a
    # browser origin allowed to call the API must also be allowed a socket, and
    # nothing else may be.
    it "matches the CORS allowlist exactly" do
      expect(origins).to eq(CORS_ORIGINS)
    end

    it "is a list of literal origins, never a pattern" do
      expect(origins).to be_present
      expect(origins).to all(be_a(String))
      expect(origins).to all(match(%r{\Ahttps?://[^/]+\z}))
    end
  end
end

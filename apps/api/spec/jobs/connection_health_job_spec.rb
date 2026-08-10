require "rails_helper"

RSpec.describe ConnectionHealthJob do
  it "probes every connected workspace" do
    live_one = create(:workspace, :live, name: "One")
    live_two = create(:workspace, :live, name: "Two")

    checked = []
    allow(Whatsapp::ConnectionHealth).to receive(:call) { |ws| checked << ws.id }

    described_class.perform_now

    expect(checked).to contain_exactly(live_one.id, live_two.id)
  end

  it "skips demo and suspended workspaces" do
    create(:workspace, :live, force_mock: true)
    create(:workspace, :live, suspended_at: 1.day.ago)
    wanted = create(:workspace, :live)

    checked = []
    allow(Whatsapp::ConnectionHealth).to receive(:call) { |ws| checked << ws.id }

    described_class.perform_now

    expect(checked).to eq([ wanted.id ])
  end

  # One tenant's bad credentials must not cost every workspace after it in the
  # sweep — the whole point is finding the dead ones.
  it "keeps going when one workspace raises" do
    first = create(:workspace, :live)
    second = create(:workspace, :live)
    allow(Rails.error).to receive(:report)

    allow(Whatsapp::ConnectionHealth).to receive(:call) do |ws|
      raise "Meta exploded" if ws.id == first.id
    end

    expect { described_class.perform_now }.not_to raise_error
    expect(Whatsapp::ConnectionHealth).to have_received(:call).twice
    expect(Rails.error).to have_received(:report)
      .with(instance_of(RuntimeError), hash_including(context: hash_including(workspace_id: first.id)))
    expect(second.reload).to be_present
  end

  it "can be aimed at a single workspace" do
    create(:workspace, :live)
    target = create(:workspace, :live)

    checked = []
    allow(Whatsapp::ConnectionHealth).to receive(:call) { |ws| checked << ws.id }

    described_class.perform_now(target.id)

    expect(checked).to eq([ target.id ])
  end
end

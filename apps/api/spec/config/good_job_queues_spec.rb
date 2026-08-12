require "rails_helper"
require "yaml"

# The deployed worker's thread budget is arithmetic that is easy to break and
# impossible to notice: too many threads and the capsule stalls waiting on an
# Active Record connection it will never get; a queue missing from the string
# and its jobs simply never run. Both failures are silent in CI and obvious
# only in production, so the deploy file is checked here.
RSpec.describe "GoodJob queue allocation (config/deploy.yml)" do
  # Notifier, poller and cron listener each hold a connection outside the
  # execution pool (config/initializers/good_job.rb enables cron).
  LISTENER_CONNECTIONS = 3

  let(:deploy) { YAML.load_file(Rails.root.join("config/deploy.yml"), aliases: true) }
  let(:worker_env) { deploy.dig("servers", "job", "env", "clear") }
  let(:pools) do
    worker_env.fetch("GOOD_JOB_QUEUES").split(";").map do |segment|
      queues, threads = segment.split(":")
      { parsed: GoodJob::Job.queue_parser(queues), threads: threads.to_i }
    end
  end

  # Named from the filesystem rather than ApplicationJob.descendants: test
  # eager-loads only on CI, so descendants is empty locally and the whole
  # example would pass by finding nothing to check.
  let(:declared_queues) do
    Dir[Rails.root.join("app/jobs/**/*.rb")].map do |path|
      klass = path.delete_prefix("#{Rails.root.join('app/jobs')}/").delete_suffix(".rb").camelize.constantize
      klass.new.queue_name if klass < ApplicationJob
    end.compact.uniq
  end

  it "runs every queue the app enqueues to" do
    expect(declared_queues).to include("campaigns", "webhooks", "default")

    declared_queues.each do |queue|
      served = pools.any? do |pool|
        rule = pool[:parsed]
        rule[:all] || rule[:include]&.include?(queue) || (rule[:exclude] && rule[:exclude].exclude?(queue))
      end
      expect(served).to be(true), "no worker pool serves the #{queue.inspect} queue"
    end
  end

  # The reason for splitting at all: a pool shared with campaigns is a pool a
  # 10k-contact blast can hold entirely, and the inbox stops moving.
  it "keeps webhooks off any pool that also serves campaigns" do
    webhook_pools = pools.select { |p| p[:parsed][:include]&.include?("webhooks") }

    expect(webhook_pools).not_to be_empty
    webhook_pools.each do |pool|
      expect(pool[:parsed][:include]).not_to include("campaigns")
      expect(pool[:parsed][:all]).to be_falsey
    end
  end

  # Every execution thread checks out its own connection, as does each
  # listener. Exceed the pool and the capsule deadlocks against itself.
  it "fits its threads inside the container's Active Record pool" do
    threads = pools.sum { |pool| pool[:threads] }

    expect(threads + LISTENER_CONNECTIONS).to be <= worker_env.fetch("RAILS_MAX_THREADS")
  end
end

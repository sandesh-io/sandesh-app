# Run using bin/ci

CI.run do
  step "Setup", "bin/setup --skip-server"

  step "Style: Ruby", "bin/rubocop"

  step "Security: Gem audit", "bin/bundler-audit"
  step "Security: Brakeman code analysis", "bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error"

  step "Migrations: none pending", "bin/rails db:abort_if_pending_migrations"
  # bin/rspec, not `bundle exec rspec`: bundler execs the absolute binstub path as
  # a single string, so a checkout under a directory with a space in its name
  # (e.g. "Org projects/") splits and dies with "command not found: rspec".
  step "Tests: RSpec", "bin/rspec"


  # Optional: set a green GitHub commit status to unblock PR merge.
  # Requires the `gh` CLI and `gh extension install basecamp/gh-signoff`.
  # if success?
  #   step "Signoff: All systems go. Ready for merge and deploy.", "gh signoff"
  # else
  #   failure "Signoff: CI failed. Do not merge or deploy.", "Fix the issues and try again."
  # end
end

# Production image for the Sandesh API. Build context is apps/api.
#
#   docker build -t sandesh-api apps/api
#   docker run --rm -p 3451:3451 -e RAILS_MASTER_KEY=... sandesh-api
#
# API-only: no asset pipeline, so nothing is precompiled here. Thruster fronts
# Puma for gzip and X-Sendfile; TLS is deliberately left off (TLS_DOMAIN unset)
# because the edge terminates it.

ARG RUBY_VERSION=3.3.6
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

WORKDIR /rails

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test"

# libpq5 for pg at runtime, postgresql-client for db:prepare, jemalloc to keep
# long-lived Puma/GoodJob processes from fragmenting heap.
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libpq5 postgresql-client && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*


FROM base AS build

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libpq-dev pkg-config && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*

# Gems first: this layer only rebuilds when the Gemfile changes.
COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

COPY . .

RUN bundle exec bootsnap precompile app/ lib/


FROM base

COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /rails /rails

# Non-root, and only the directories the app actually writes to are handed over.
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    mkdir -p log tmp storage && \
    chown -R rails:rails db log tmp storage
USER 1000:1000

# Thruster listens on 3451; it starts Puma with PORT=3000 behind it.
ENV HTTP_PORT="3451" \
    TARGET_PORT="3000"

ENTRYPOINT ["/rails/bin/docker-entrypoint"]
EXPOSE 3451
CMD ["./bin/thrust", "./bin/rails", "server"]

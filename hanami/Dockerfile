# syntax=docker/dockerfile:1
# Production image: Hanami on Puma (config/puma.rb), assets compiled at build time with
# Node (build stage only). Build context: hanami/; named context `contract` (seed data).
FROM ruby:4.0.10-slim-trixie AS build
RUN apt-get update && apt-get install -y --no-install-recommends build-essential nodejs npm \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
ENV BUNDLE_DEPLOYMENT=1 BUNDLE_WITHOUT=development:test HANAMI_ENV=production
COPY Gemfile Gemfile.lock package.json package-lock.json ./
RUN bundle install --jobs 4 && rm -rf /usr/local/bundle/cache && npm ci
COPY . .
# `hanami assets compile` loads the app, whose settings require a secret; a throwaway one
# is enough to compile.
RUN SECRET_KEY_BASE=build-only-$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n') \
    DATABASE_URL=sqlite:///tmp/build.sqlite3 bundle exec hanami assets compile \
 && rm -rf node_modules

FROM ruby:4.0.10-slim-trixie
# `hanami db create/prepare` shells out to the sqlite3 CLI for SQLite databases.
RUN apt-get update && apt-get install -y --no-install-recommends sqlite3 \
 && rm -rf /var/lib/apt/lists/*
RUN useradd --system --uid 1000 --home /app desk && mkdir -p /data /mail && chown desk:desk /data /mail
COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build --chown=desk:desk /app /app
COPY --from=contract seed.json /seed.json
WORKDIR /app
ARG REVISION=dev
LABEL org.opencontainers.image.revision=$REVISION
ENV APP_ENV=production HANAMI_ENV=production PORT=8080 HANAMI_PORT=8080 \
    BUNDLE_DEPLOYMENT=1 BUNDLE_WITHOUT=development:test \
    HANAMI_WEB_CONCURRENCY=2 HANAMI_MAX_THREADS=1 \
    DATABASE_URL=sqlite:///data/desk.sqlite3 DATABASE_PATH=/data/desk.sqlite3 \
    STORAGE_DIR=/data/storage MAIL_SINK_DIR=/mail SEED_PATH=/seed.json
USER desk
VOLUME /data
EXPOSE 8080
CMD ["bundle", "exec", "hanami", "server", "--host", "0.0.0.0", "--port", "8080"]

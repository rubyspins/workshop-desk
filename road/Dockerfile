# syntax=docker/dockerfile:1
# road-rack: the same app on CRuby under Puma.
# Build context: road/; named context `contract` (seed).
FROM ruby:4.0.10-slim-trixie AS build
RUN apt-get update && apt-get install -y --no-install-recommends build-essential git ca-certificates pkg-config libsqlite3-dev \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY Gemfile Gemfile.lock ./
# spin-road and spin-off come from their GitHub release tags, pinned by commit in Gemfile.lock.
RUN bundle config set --local frozen true \
 && bundle install --jobs 4 && rm -rf /usr/local/bundle/cache
COPY . .

FROM ruby:4.0.10-slim-trixie
RUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-0 \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 1000 --home /app desk && mkdir -p /data /mail && chown desk:desk /data /mail
COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build --chown=desk:desk /app /app
COPY --from=contract seed.json /seed.json
WORKDIR /app
ARG REVISION=dev
LABEL org.opencontainers.image.revision=$REVISION
ENV APP_ENV=production PORT=8080 DATABASE_PATH=/data/desk.sqlite3 STORAGE_DIR=/data/storage \
    MAIL_SINK_DIR=/mail SEED_PATH=/seed.json
USER desk
VOLUME /data
EXPOSE 8080
CMD ["bundle", "exec", "puma", "-t", "1:1", "-w", "2", "-b", "tcp://0.0.0.0:8080", "config.ru"]

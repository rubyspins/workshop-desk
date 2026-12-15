# syntax=docker/dockerfile:1
# Production image: CRuby + Puma (2 workers, 1 thread each), gems built in a separate stage.
# Build context: sinatra/; named context `contract` = ../contract (seed data only).
FROM ruby:4.0.10-slim-trixie AS build
RUN apt-get update && apt-get install -y --no-install-recommends build-essential \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
ENV BUNDLE_DEPLOYMENT=1 BUNDLE_WITHOUT=test
COPY Gemfile Gemfile.lock ./
RUN bundle install --jobs 4 && rm -rf /usr/local/bundle/cache
COPY . .

FROM ruby:4.0.10-slim-trixie
RUN useradd --system --uid 1000 --home /app desk && mkdir -p /data /mail && chown desk:desk /data /mail
COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build --chown=desk:desk /app /app
COPY --from=contract seed.json /seed.json
WORKDIR /app
ARG REVISION=dev
LABEL org.opencontainers.image.revision=$REVISION
ENV APP_ENV=production PORT=8080 BUNDLE_DEPLOYMENT=1 BUNDLE_WITHOUT=test \
    DATABASE_PATH=/data/desk.sqlite3 STORAGE_DIR=/data/storage MAIL_SINK_DIR=/mail SEED_PATH=/seed.json
USER desk
VOLUME /data
EXPOSE 8080
CMD ["bundle", "exec", "puma", "-t", "1:1", "-w", "2", "-b", "tcp://0.0.0.0:8080", "config.ru"]

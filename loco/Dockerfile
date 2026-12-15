# syntax=docker/dockerfile:1
# Production image: the Loco CLI binary plus what it reads at runtime from its working
# directory (config/*.yaml and assets/: Tera views, static files, i18n).
# Build context: loco/; named context `contract` = ../contract (seed data only).
FROM rust:1.100-slim-trixie AS build
WORKDIR /src
COPY . .
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/src/target \
    cargo build --release --locked --bin desk-cli && cp target/release/desk-cli /desk-cli

FROM debian:trixie-slim
RUN useradd --system --uid 1000 --home /app desk && mkdir -p /app /data /mail && chown desk:desk /data /mail
WORKDIR /app
COPY --from=build /desk-cli /usr/local/bin/desk-cli
COPY config ./config
COPY assets ./assets
COPY --from=contract seed.json /seed.json
ARG REVISION=dev
LABEL org.opencontainers.image.revision=$REVISION
ENV APP_ENV=production PORT=8080 BINDING=0.0.0.0 DATABASE_PATH=/data/desk.sqlite3 \
    STORAGE_DIR=/data/storage MAIL_SINK_DIR=/mail SEED_PATH=/seed.json LOG_LEVEL=info
USER desk
VOLUME /data
EXPOSE 8080
CMD ["desk-cli", "start", "-e", "production"]

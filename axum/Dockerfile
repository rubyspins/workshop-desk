# syntax=docker/dockerfile:1
# Production image: one static-ish binary (SQLite is bundled by libsqlite3-sys) on Debian slim.
# Build context: axum/; named context `contract` = ../contract (seed data only).
FROM rust:1.100-slim-trixie AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY src ./src
COPY templates ./templates
COPY migrations ./migrations
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/src/target \
    cargo build --release --locked && cp target/release/desk /desk

FROM debian:trixie-slim
RUN useradd --system --uid 1000 --home /data desk && mkdir -p /data /mail && chown desk:desk /data /mail
COPY --from=build /desk /usr/local/bin/desk
COPY --from=contract seed.json /seed.json
ARG REVISION=dev
LABEL org.opencontainers.image.revision=$REVISION
ENV APP_ENV=production BIND=0.0.0.0 PORT=8080 DATABASE_PATH=/data/desk.sqlite3 \
    STORAGE_DIR=/data/storage MAIL_SINK_DIR=/mail SEED_PATH=/seed.json
USER desk
VOLUME /data
EXPOSE 8080
CMD ["desk", "serve"]

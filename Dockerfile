# Generic multi-stage production Dockerfile template for a Skein service.
# Copy this into your application directory and adjust APP_ENTRY / COPY paths.
#
# Build:
#   docker build --build-arg APP_ENTRY=bin/server.dart -t my-skein-app:latest .
# Run:
#   docker run --rm -p 8080:8080 --env-file .env my-skein-app:latest

FROM dart:stable AS builder

ARG APP_ENTRY=bin/server.dart

WORKDIR /app
COPY pubspec.* ./
RUN dart pub get

COPY . .
RUN dart compile exe "${APP_ENTRY}" -o /app/server

# Minimal glibc runtime running as a non-root user.
# For pure-Dart apps without native FFI libraries you can alternatively use
# `scratch` (with `/runtime/` copied from the Dart SDK image) or distroless.
FROM debian:bookworm-slim AS runtime

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --system skein \
    && useradd --system --gid skein --no-create-home skein

WORKDIR /app
COPY --from=builder /app/server /app/server

# Optional: copy static frontend assets when using `skein_static`.
# COPY --from=builder /app/public /app/public

# Optional: copy prebuilt Linux native libraries when using hybrid Rust plugins
# (e.g. fetched via `dart run tool/fetch_native.dart --platform linux-x64`).
# COPY --from=builder /app/native/linux-x64 /app/native/linux-x64

RUN chown -R skein:skein /app

ENV HOST=0.0.0.0 \
    PORT=8080 \
    SKEIN_DEBUG=false \
    SKEIN_WORKERS=0 \
    SKEIN_NATIVE_DIR=/app/native

EXPOSE 8080
USER skein

ENTRYPOINT ["/app/server"]

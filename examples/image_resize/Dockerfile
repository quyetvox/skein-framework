# Multi-stage build for Skein image_resize service (Rust FFI + Dart AOT).
# All stages use Debian bookworm (glibc) so the native .so and Dart runtime
# share the exact same libc family.

# Stage 1: Build the Rust native cdylib
FROM rust:1.98-slim-bookworm AS rust-builder

WORKDIR /native
COPY packages/hybrid/skein_image/native/Cargo.toml packages/hybrid/skein_image/native/Cargo.lock ./
COPY packages/hybrid/skein_image/native/src ./src
RUN cargo build --release --locked

# Stage 2: Compile the Dart AOT server binary
FROM dart:stable AS dart-builder

WORKDIR /workspace
COPY packages/core/skein /workspace/packages/core/skein
COPY packages/hybrid/skein_image/pubspec.yaml /workspace/packages/hybrid/skein_image/pubspec.yaml
COPY packages/hybrid/skein_image/lib /workspace/packages/hybrid/skein_image/lib
COPY examples/image_resize /workspace/examples/image_resize

WORKDIR /workspace/examples/image_resize
RUN dart pub get
RUN dart compile exe bin/server.dart -o /server

# Stage 3: Minimal glibc runtime running as a non-root user
FROM debian:bookworm-slim AS runtime

RUN groupadd --system skein && useradd --system --gid skein --no-create-home skein

WORKDIR /app
COPY --from=dart-builder /server /app/server
COPY --from=rust-builder /native/target/release/libskein_image_native.so /app/lib/libskein_image_native.so

RUN chown -R skein:skein /app

ENV PORT=8080 \
    SKEIN_WORKERS=2 \
    SKEIN_IMAGE_LIB_PATH=/app/lib/libskein_image_native.so

EXPOSE 8080
USER skein

ENTRYPOINT ["/app/server"]

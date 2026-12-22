# Multi-stage AOT build for Skein Hello API
FROM dart:stable AS build

WORKDIR /workspace

# Copy core package and example
COPY packages/core/skein /workspace/packages/core/skein
COPY examples/hello_api /workspace/examples/hello_api

WORKDIR /workspace/examples/hello_api
RUN dart pub get --offline || dart pub get
RUN dart compile exe bin/server.dart -o /server

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /server /app/server

ENV PORT=8080
EXPOSE 8080

ENTRYPOINT ["/app/server"]

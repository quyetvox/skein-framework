# full_stack_demo

Ví dụ end-to-end tích hợp **toàn bộ** plugin & lib hiện có của Skein trong một ứng dụng duy nhất:

- **Adapter thật chạy trên disk:** `Sqlite3CliDriver` (`skein_sqlite`) + `LocalDiskStorage` (`skein_storage`).
- **Tích hợp đầy đủ:** `skein` (kèm built-in JSON/Hash/Validate), `skein_auth`, `skein_rate_limit`, `skein_metrics`, `skein_ws`, `skein_sse`, `skein_jobs`, `skein_scheduler`, `skein_mail`, `skein_postgres`, `skein_mysql`, `skein_mongo`, `skein_vector`, `skein_graphql`, `skein_cache`, `skein_storage`, `skein_openapi`, `skein_idempotency`, `skein_sqlite`, `skein_query_builder`, `skein_webhook`.

## Chạy server

```bash
dart pub get
dart run bin/server.dart
```

## Chạy kiểm thử end-to-end toàn bộ API

```bash
dart analyze --fatal-infos
dart test
```

# skein_graphql

Plugin `[Plugin]` cung cấp HTTP endpoint GraphQL cho Skein theo kiến trúc port/adapter (`GraphQLExecutor`), không có external runtime dependency.

## Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_graphql:
    path: ../../plugins/skein_graphql
```

## Sử dụng nhanh

```dart
final app = SkeinApp()
  ..use(SkeinGraphQLModule(
    config: GraphQLConfig(
      path: '/graphql',
      maxDepth: 6,
      maxComplexity: 60,
      allowIntrospection: false,
    ),
    executor: myGraphQLExecutor,
  ));
```

## Bảo mật mặc định

- Giới hạn kích thước HTTP body (`maxBodyBytes: 64KB`).
- Giới hạn độ dài query (`maxQueryLength: 8192`).
- Bộ phân tích cú pháp đơn lượt `analyzeGraphQLQuery` tính độ sâu lồng nhau (`maxDepth: 8`) và độ phức tạp (`maxComplexity: 100`), bỏ qua comment và string literal.
- Tắt introspection (`__schema`, `__type`) theo mặc định (`allowIntrospection: false`).
- Che giấu lỗi nội bộ (`maskErrors: true`) để không làm lộ stack trace hoặc thông tin nhạy cảm.

## Kiến trúc

Tách rời engine thực thi qua `GraphQLExecutor`, nhận `GraphQLRequest` và `GraphQLContext` (có `req.container` và `req.cancellationToken`).

## Kiểm thử

```bash
dart analyze --fatal-infos
dart test
```

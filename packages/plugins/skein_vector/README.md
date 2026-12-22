# skein_vector

Plugin `[Plugin]` tích hợp Vector Database cho Skein theo kiến trúc port/adapter (`VectorStore`), không có external runtime dependency.

## Cài đặt

```yaml
dependencies:
  skein:
    path: ../../core/skein
  skein_vector:
    path: ../../plugins/skein_vector
```

## Sử dụng nhanh

```dart
final store = InMemoryVectorStore(
  VectorConfig(dimensions: 3, distanceMetric: DistanceMetric.cosine, maxTopK: 20),
);
final app = SkeinApp()..use(SkeinVectorModule(store: store));

app.router.post('/search', (req) async {
  final hits = await req.container.get<VectorStore>().search(
    [1, 0, 0],
    topK: 5,
    filter: {'tenant': 'acme'},
    cancellationToken: req.cancellationToken,
  );
  return SkeinResponse.json({
    'hits': [for (final h in hits) {'id': h.id, 'score': h.score, 'metric': h.metric.name}],
  });
});
```

## Bảo mật & Ràng buộc dữ liệu

- Kiểm tra chính xác số chiều (`dimensions`) và từ chối `NaN` / `Infinity`.
- Giới hạn cứng `topK <= maxTopK` và `maxRecords` cho `InMemoryVectorStore`.
- Bộ lọc metadata phẳng (`validateMetadataFilter`) từ chối key bắt đầu bằng `$`, ký tự NUL, và giá trị không phải scalar.

## Metric rõ ràng

Mỗi `SearchHit` luôn kèm `metric`:
- `cosine` / `dotProduct`: điểm càng cao càng tương đồng.
- `euclidean`: khoảng cách càng nhỏ càng gần.

## Adapter

Thay `InMemoryVectorStore` bằng adapter sản xuất (Qdrant, pgvector, Pinecone, ...) cài đặt `VectorStore`.

## Kiểm thử

```bash
dart analyze --fatal-infos
dart test
```

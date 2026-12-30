/// Делит [items] на порции не больше [maxPerBatch], по возможности поровну,
/// чтобы не оставалось «хвоста» из одной карточки.
///
/// Пример (maxPerBatch = 4): 9 → 3+3+3, 12 → 4+4+4, 10 → 4+3+3.
List<List<T>> chunkEvenly<T>(List<T> items, {int maxPerBatch = 4}) {
  if (items.isEmpty) return <List<T>>[];
  final batchCount = (items.length + maxPerBatch - 1) ~/ maxPerBatch;
  final base = items.length ~/ batchCount;
  final extra = items.length % batchCount;
  final batches = <List<T>>[];
  var start = 0;
  for (var i = 0; i < batchCount; i++) {
    final size = base + (i < extra ? 1 : 0);
    batches.add(items.sublist(start, start + size));
    start += size;
  }
  return batches;
}

import 'dart:io';

/// Атомарно записывает кэш через `.tmp` + `rename`, чтобы при обрыве записи
/// не оставался обрезанный JSON.
Future<void> writeAtomicCacheFile(File target, String content) async {
  final parent = target.parent;
  if (await parent.exists() == false) {
    await parent.create(recursive: true);
  }
  final tmp = File('${target.path}.tmp');
  await tmp.writeAsString(content, flush: true);
  await tmp.rename(target.path);
}

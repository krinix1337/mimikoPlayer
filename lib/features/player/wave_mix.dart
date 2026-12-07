import '../../core/content/artist_blocklist.dart';
import '../../core/content/remix_filter.dart';
import '../../core/sources/source_dto.dart';

/// Какие треки пачки волны стоит играть, в порядке выдачи.
///
/// Уходят: дизлайки, заблокированные исполнители, дубли и треки сверх
/// [perArtist] одного исполнителя. Треки из коллекции пользователя
/// ([collection] — лайкнутые, в плейлистах или скачанные; [downloaded])
/// исключаются, пока хватает по-настоящему новых треков ([minFresh]); и лишь
/// при жёстком дефиците добираются в хвост, затем [recent], чтобы волна
/// не пустела. При [allowCollectionFallback] == false треки из коллекции
/// не подмешиваются, если есть хотя бы один свежий трек.
List<int> pickWaveIndexes({
  required List<SourceTrack> tracks,
  required List<String> ids,
  required Set<String> recent,
  Set<String> disliked = const {},
  Set<String> downloaded = const {},
  Set<String> collection = const {},
  int perArtist = 2,
  int minFresh = 6,
  bool allowCollectionFallback = true,
}) {
  final fresh = <int>[];
  final inCollection = <int>[];
  final stale = <int>[];
  final perArtistCount = <String, int>{};
  final seen = <String>{};
  for (var i = 0; i < tracks.length; i++) {
    final id = ids[i];
    if (disliked.contains(id) || !seen.add(id)) continue;
    if (ArtistBlocklist.instance.isBlocked(tracks[i].artists)) continue;
    if (RemixFilter.instance.isFiltered(tracks[i])) continue;
    final artist = tracks[i].mainArtist.toLowerCase();
    final count = perArtistCount[artist] ?? 0;
    if (count >= perArtist) continue;
    perArtistCount[artist] = count + 1;
    if (recent.contains(id)) {
      stale.add(i);
    } else if (collection.contains(id) || downloaded.contains(id)) {
      inCollection.add(i);
    } else {
      fresh.add(i);
    }
  }
  if (!allowCollectionFallback) {
    if (fresh.isNotEmpty) return fresh;
    if (stale.isNotEmpty) return stale.take(minFresh).toList();
    return inCollection.take(minFresh).toList();
  }
  final missingAfterFresh = minFresh - fresh.length;
  final fromCollection = missingAfterFresh > 0
      ? inCollection.take(missingAfterFresh).toList()
      : const <int>[];
  final missingAfterCollection =
      minFresh - fresh.length - fromCollection.length;
  final fromStale = missingAfterCollection > 0
      ? stale.take(missingAfterCollection).toList()
      : const <int>[];
  return [...fresh, ...fromCollection, ...fromStale];
}

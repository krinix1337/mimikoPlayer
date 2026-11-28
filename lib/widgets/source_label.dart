import '../core/sources/source_id.dart';
import '../l10n/app_localizations.dart';

/// Локализованное название источника трека для UI-подписей и фильтров.
String sourceLabel(
  AppLocalizations l,
  SourceId source, {
  bool localAsCollection = false,
}) => switch (source) {
  SourceId.yandex => l.sourceYandex,
  SourceId.soundcloud => l.waveModeSoundCloud,
  SourceId.youtube => l.sourceRemoved,
  SourceId.local => localAsCollection ? l.collectionFiles : l.sourceLocalFile,
  SourceId.spotify => 'Spotify',
  SourceId.deezer => 'Deezer',
};

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app_providers.dart';
import '../../core/platform/mimiko_platform.dart';
import '../../l10n/app_localizations.dart';
import '../../router/routes.dart';
import '../../theme/app_motion.dart';
import '../../widgets/expressive_cards.dart';
import '../../widgets/pressable.dart';

/// Проверяет, что строковый id является числовым идентификатором Яндекса:
/// карточка артиста пока есть только в каталоге Яндекса, а SoundCloud и
/// суррогаты `name:…` открыли бы пустой экран.
bool isYandexNumericId(String? id) =>
    id != null && RegExp(r'^\d+$').hasMatch(id.trim());

/// Формирует текст для системного листа «Поделиться» по данным трека:
/// «Исполнитель — Название» и ссылку на Яндекс Музыку либо SoundCloud.
String? buildTrackShareText({
  required String title,
  required List<String> artists,
  String? yandexTrackId,
  String? yandexAlbumId,
  String? soundCloudPermalinkUrl,
}) {
  final cleanTitle = title.trim();
  if (cleanTitle.isEmpty) return null;
  final cleanArtists = [
    for (final a in artists)
      if (a.trim().isNotEmpty) a.trim(),
  ];
  final header = cleanArtists.isEmpty
      ? cleanTitle
      : '${cleanArtists.join(', ')} — $cleanTitle';

  final link = _shareLink(
    yandexTrackId: yandexTrackId,
    yandexAlbumId: yandexAlbumId,
    soundCloudPermalinkUrl: soundCloudPermalinkUrl,
  );
  return link == null ? header : '$header\n$link';
}

String? _shareLink({
  String? yandexTrackId,
  String? yandexAlbumId,
  String? soundCloudPermalinkUrl,
}) {
  final yTrack = yandexTrackId?.trim() ?? '';
  final yAlbum = yandexAlbumId?.trim() ?? '';
  if (isYandexNumericId(yTrack)) {
    if (isYandexNumericId(yAlbum)) {
      return 'https://music.yandex.ru/album/$yAlbum/track/$yTrack';
    }
    return 'https://music.yandex.ru/track/$yTrack';
  }
  final sc = soundCloudPermalinkUrl?.trim() ?? '';
  if (sc.startsWith('https://')) return sc;
  return null;
}

/// Загружает метаданные трека из базы и вызывает системный «Поделиться».
Future<bool> shareTrackById(WidgetRef ref, String localTrackId) async {
  final data = await ref
      .read(appServicesProvider)
      .db
      .tracksDao
      .shareDataOf(localTrackId);
  if (data == null) return false;
  final text = buildTrackShareText(
    title: data.title,
    artists: data.artists,
    yandexTrackId: data.yandexTrackId,
    yandexAlbumId: data.yandexAlbumId,
    soundCloudPermalinkUrl: data.soundCloudPermalinkUrl,
  );
  if (text == null) return false;
  return MimikoPlatform.shareText(text);
}

/// Текст для системного «Поделиться» альбомом Яндекса.
String? buildAlbumShareText({
  required String albumId,
  required String title,
  List<String> artists = const [],
}) {
  final cleanTitle = title.trim();
  if (cleanTitle.isEmpty) return null;
  final cleanArtists = [
    for (final a in artists)
      if (a.trim().isNotEmpty) a.trim(),
  ];
  final header = cleanArtists.isEmpty
      ? cleanTitle
      : '${cleanArtists.join(', ')} — $cleanTitle';
  final cleanId = albumId.trim();
  if (!isYandexNumericId(cleanId)) return header;
  return '$header\nhttps://music.yandex.ru/album/$cleanId';
}

/// Текст для системного «Поделиться» артистом Яндекса.
String? buildArtistShareText({
  required String artistId,
  required String name,
}) {
  final cleanName = name.trim();
  if (cleanName.isEmpty) return null;
  final cleanId = artistId.trim();
  if (!isYandexNumericId(cleanId)) return cleanName;
  return '$cleanName\nhttps://music.yandex.ru/artist/$cleanId';
}

Future<bool> shareAlbum({
  required String albumId,
  required String title,
  List<String> artists = const [],
}) async {
  final text = buildAlbumShareText(
    albumId: albumId,
    title: title,
    artists: artists,
  );
  if (text == null) return false;
  return MimikoPlatform.shareText(text);
}

Future<bool> shareArtist({
  required String artistId,
  required String name,
}) async {
  final text = buildArtistShareText(artistId: artistId, name: name);
  if (text == null) return false;
  return MimikoPlatform.shareText(text);
}

/// Открывает маршрут оболочки (`Routes.artistFor`, `Routes.albumFor`), при
/// необходимости сначала сворачивая экран плеера на корневом навигаторе.
void pushShellRoute(
  GoRouter router,
  String location, {
  bool closePlayer = false,
}) {
  if (closePlayer && router.canPop()) router.pop();
  router.push(location);
}

/// Переход к странице исполнителя трека (либо выбор, если в треке указано
/// несколько артистов Яндекса). Не-Яндекс id и суррогаты `name:…` игнорируются.
Future<void> openArtistFromTrack(
  BuildContext context,
  WidgetRef ref,
  String localTrackId, {
  bool closePlayer = false,
}) async {
  final router = GoRouter.of(context);
  final artists = await ref
      .read(appServicesProvider)
      .db
      .tracksDao
      .artistsOf(localTrackId);
  final valid = [
    for (final artist in artists)
      if (isYandexNumericId(artist.remoteId)) artist,
  ];
  if (valid.isEmpty || !context.mounted) return;
  if (valid.length == 1) {
    pushShellRoute(
      router,
      Routes.artistFor(valid.first.remoteId),
      closePlayer: closePlayer,
    );
    return;
  }
  await showArtistPickerSheet(
    context,
    valid,
    onPicked: (remoteId) => pushShellRoute(
      router,
      Routes.artistFor(remoteId),
      closePlayer: closePlayer,
    ),
  );
}

/// Лист выбора исполнителя, если трек записан в соавторстве.
Future<void> showArtistPickerSheet(
  BuildContext context,
  List<({String name, String remoteId})> artists, {
  ValueChanged<String>? onPicked,
}) {
  return showModalBottomSheet<void>(
    useRootNavigator: true,
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
    builder: (sheetContext) {
      final l = AppLocalizations.of(sheetContext);
      final theme = Theme.of(sheetContext);
      final scheme = theme.colorScheme;
      final outer = Motion.of(sheetContext).prefs.corner.radius.clamp(
        14.0,
        22.0,
      );
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Row(
                  children: [
                    ExpressiveShapeBadge(
                      size: 40,
                      lobes: 9,
                      depth: 0.08,
                      spin: false,
                      backgroundColor: scheme.primaryContainer,
                      child: Icon(
                        Icons.person_rounded,
                        size: 20,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        l.collectionArtists,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              for (var i = 0; i < artists.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                PressableScale(
                  minScale: 0.985,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    if (onPicked != null) {
                      onPicked(artists[i].remoteId);
                    } else {
                      unawaited(
                        context.push(Routes.artistFor(artists[i].remoteId)),
                      );
                    }
                  },
                  child: Material(
                    color: expressiveSheetCardColor(scheme),
                    borderRadius: BorderRadius.circular(outer),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          ExpressiveShapeBadge(
                            size: 36,
                            lobes: 8,
                            depth: 0.07,
                            spin: false,
                            backgroundColor: scheme.surfaceContainerHigh,
                            child: Icon(
                              Icons.person_outline_rounded,
                              size: 18,
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              artists[i].name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

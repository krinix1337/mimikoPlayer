import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app_providers.dart';
import '../../../core/content/artist_blocklist.dart';
import '../artist_block_action.dart';
import '../track_share.dart';
import '../../../core/db/daos/library_dao.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/sources/source_id.dart';
import '../../../features/downloads/download_service.dart';
import '../../../features/library/library_actions.dart';
import '../../../features/library/playlist_create.dart';
import '../../../l10n/app_localizations.dart';
import '../../../router/routes.dart';
import '../../../theme/app_motion.dart';
import '../../../widgets/expandable_bottom_sheet.dart';
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/track_cover.dart';
import 'track_details_sheet.dart';
import '../../../widgets/wavy_slider.dart';

/// Меню трека по образцу Я.Музыки: шапка с обложкой, круглые действия и
/// список. Только то, что действительно работает.
Future<void> showTrackMenu(
  BuildContext context,
  WidgetRef ref,
  String localTrackId, {
  String? title,
  String? artistName,
  String? coverUrl,
  int? durationSec,
  bool closePlayer = false,
}) {
  final l = AppLocalizations.of(context);
  final services = ref.read(appServicesProvider);
  final controller = ref.read(playbackControllerProvider);
  // Меню закрывается до сетевого запроса; контекст его билдера к тому
  // моменту уже не смонтирован, поэтому запоминаем контекст страницы.
  final hostContext = context;

  return showModalBottomSheet<void>(
    useRootNavigator: true,
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.88,
    ),
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
    builder: (sheetContext) => SafeArea(
      child: FutureBuilder(
        future: () async {
          final track = await services.db.tracksDao.byId(localTrackId);
          final liked = await services.db.libraryDao.likeState(localTrackId);
          final allArtists = await services.db.tracksDao.artistsOf(
            localTrackId,
          );
          final artist = allArtists.firstOrNull;
          final yandexArtists = [
            for (final item in allArtists)
              if (isYandexNumericId(item.remoteId)) item,
          ];
          final albumId = await services.db.tracksDao.albumRemoteIdOf(
            localTrackId,
          );
          final variants = await services.db.tracksDao.variantsOf(localTrackId);
          final hasRemote = variants.any((v) => v.ref.source != SourceId.local);
          final remoteRefs = variants
              .where((v) => v.ref.source != SourceId.local)
              .toList();
          final remoteTrackId = remoteRefs.isEmpty
              ? null
              : remoteRefs.first.ref.remoteId;
          final remoteSource = remoteRefs.isEmpty
              ? null
              : remoteRefs.first.ref.source.wire;
          // Яндекс принимает в свои плейлисты только свои треки.
          final yandexTrackId = variants
              .where((v) => v.ref.source == SourceId.yandex)
              .map((v) => v.ref.remoteId)
              .firstOrNull;
          final downloaded = await services.db.streamsDao.downloadedFilePath(
            localTrackId,
          );
          return (
            track,
            liked,
            artist,
            albumId,
            hasRemote,
            downloaded != null,
            remoteTrackId,
            remoteSource,
            yandexTrackId,
            yandexArtists,
          );
        }(),
        builder: (context, snapshot) {
          final data = snapshot.data;
          final track = data?.$1;
          final liked = data?.$2 ?? 0;
          final artist = data?.$3;
          final albumId = data?.$4;
          final hasRemote = data?.$5 ?? false;
          final wasDownloaded = data?.$6 ?? false;
          final remoteTrackId = data?.$7;
          final remoteSource = data?.$8;
          final yandexTrackId = data?.$9;
          final yandexArtists =
              data?.$10 ?? const <({String name, String remoteId})>[];
          final shownTitle = track?.title.isNotEmpty == true
              ? track!.title
              : (title?.isNotEmpty == true ? title! : localTrackId);
          final shownArtist = artist?.name.isNotEmpty == true
              ? artist!.name
              : (artistName ?? '');
          final shownDuration = track?.durationSec ?? durationSec ?? 0;

          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Row(
                    children: [
                      TrackCover(
                        url: track?.coverUrl ?? coverUrl,
                        size: 56,
                        radius: 12,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              shownTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              [
                                if (shownArtist.isNotEmpty) shownArtist,
                                if (shownDuration > 0) _duration(shownDuration),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    // По верху: подпись в две строки («Убрать из любимого»)
                    // иначе опускала соседние кружки ниже.
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _MenuCircle(
                        icon: liked == 1
                            ? Icons.favorite_rounded
                            : Icons.favorite_outline_rounded,
                        label: liked == 1 ? l.commonUnlike : l.menuLike,
                        highlighted: liked == 1,
                        onTap: () async {
                          final next = liked == 1 ? 0 : 1;
                          Navigator.of(sheetContext).pop();
                          final actions = LibraryActions(services);
                          final previous = await actions.setFeedbackLocal(
                            localTrackId,
                            next,
                          );
                          await controller.refreshLikedState();
                          if (hostContext.mounted) {
                            ref.invalidate(collectionProvider);
                          }
                          unawaited(
                            actions.syncFeedbackRemote(
                              localTrackId,
                              next,
                              previous: previous,
                            ),
                          );
                        },
                      ),
                      _MenuCircle(
                        icon: Icons.lyrics_rounded,
                        label: l.menuKaraoke,
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          context.push(Routes.karaokeFor(localTrackId));
                        },
                      ),
                      _MenuCircle(
                        icon: Icons.thumb_down_alt_outlined,
                        label: l.menuDislike,
                        highlighted: liked == -1,
                        destructive: true,
                        onTap: () async {
                          final next = liked == -1 ? 0 : -1;
                          Navigator.of(sheetContext).pop();
                          final actions = LibraryActions(services);
                          final previous = await actions.setFeedbackLocal(
                            localTrackId,
                            next,
                          );
                          if (next == -1 &&
                              controller.snapshot.current?.localTrackId ==
                                  localTrackId) {
                            unawaited(controller.dropCurrent());
                          } else {
                            await controller.refreshLikedState();
                          }
                          if (hostContext.mounted) {
                            ref.invalidate(collectionProvider);
                          }
                          unawaited(
                            actions.syncFeedbackRemote(
                              localTrackId,
                              next,
                              previous: previous,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _MenuCardGroup(
                  children: [
                    ListTile(
                      leading: const _MenuLeadingIcon(Icons.playlist_play_rounded),
                      title: Text(l.menuPlayNext),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        controller.playNext(localTrackId);
                      },
                    ),
                    ListTile(
                      leading: const _MenuLeadingIcon(Icons.queue_music_rounded),
                      title: Text(l.menuAddQueue),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        controller.enqueue(localTrackId);
                      },
                    ),
                    // Для любого трека, включая файлы из памяти: они уходят в
                    // плейлисты на устройстве.
                    ListTile(
                      leading: const _MenuLeadingIcon(Icons.playlist_add_rounded),
                      title: Text(l.menuAddToPlaylist),
                      trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(
                          _showAddToPlaylist(
                            hostContext,
                            ref,
                            localTrackId,
                            yandexTrackId: yandexTrackId,
                            albumId: albumId,
                            linkSource: remoteSource ?? SourceId.local.wire,
                            linkRemoteId: remoteTrackId ?? localTrackId,
                          ),
                        );
                      },
                    ),
                    Consumer(
                      builder: (context, ref, _) {
                        final status = ref.watch(
                          downloadStatusProvider(localTrackId),
                        );
                        final downloading =
                            status?.phase == DownloadPhase.downloading;
                        final paused = status?.phase == DownloadPhase.paused;
                        final complete =
                            status?.phase == DownloadPhase.complete ||
                            (status == null && wasDownloaded);
                        final percent = status?.progress == null
                            ? null
                            : (status!.progress! * 100).round();

                        final label = switch (status?.phase) {
                          DownloadPhase.downloading =>
                            percent == null
                                ? l.menuDownloading
                                : l.downloadProgress(percent),
                          DownloadPhase.complete => l.menuDownloaded,
                          DownloadPhase.failed => l.menuDownloadRetry,
                          // Пропущенный трек всё равно можно попробовать вручную,
                          // а причину показывает подзаголовок.
                          DownloadPhase.skipped => l.playerDownload,
                          DownloadPhase.paused => l.downloadsPaused,
                          null => complete ? l.menuDownloaded : l.playerDownload,
                        };
                        final icon = downloading
                            ? Icons.downloading_rounded
                            : paused
                            ? Icons.pause_circle_outline_rounded
                            : complete
                            ? Icons.offline_pin_rounded
                            : Icons.download_rounded;

                        return ListTile(
                          enabled: hasRemote && !downloading,
                          leading: _MenuLeadingIcon(
                            icon,
                            highlighted: complete,
                          ),
                          title: Text(label),
                          subtitle: downloading
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: WavyProgress(
                                    value: status?.progress ?? 0,
                                    playing: true,
                                  ),
                                )
                              : status?.phase == DownloadPhase.failed ||
                                    status?.phase == DownloadPhase.skipped
                              ? Text(
                                  status?.error ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : null,
                          onTap: !hasRemote
                              ? null
                              : () async {
                                  final downloader = ref.read(
                                    downloadControllerProvider.notifier,
                                  );
                                  if (complete) {
                                    await downloader.remove(localTrackId);
                                    if (sheetContext.mounted) {
                                      Navigator.of(sheetContext).pop();
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(
                                              content: Text(l.downloadRemoved),
                                            ),
                                          );
                                    }
                                  } else {
                                    try {
                                      if (paused) {
                                        await downloader.resume(localTrackId);
                                      } else {
                                        await downloader.start(localTrackId);
                                      }
                                    } on Object catch (error) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  l.downloadFailed('$error'),
                                                ),
                                              ),
                                            );
                                      }
                                    }
                                  }
                                },
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _MenuCardGroup(
                  children: [
                    ListTile(
                      leading: const _MenuLeadingIcon(Icons.share_rounded),
                      title: Text(l.collectionShare),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(shareTrackById(ref, localTrackId));
                      },
                    ),
                    if (yandexArtists.isNotEmpty)
                      ListTile(
                        leading: const _MenuLeadingIcon(
                          Icons.person_outline_rounded,
                        ),
                        title: Text(l.artistOpen),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                        ),
                        onTap: () {
                          final router = GoRouter.of(hostContext);
                          Navigator.of(sheetContext).pop();
                          if (yandexArtists.length == 1) {
                            pushShellRoute(
                              router,
                              Routes.artistFor(yandexArtists.first.remoteId),
                              closePlayer: closePlayer,
                            );
                          } else if (hostContext.mounted) {
                            unawaited(
                              showArtistPickerSheet(
                                hostContext,
                                yandexArtists,
                                onPicked: (remoteId) => pushShellRoute(
                                  router,
                                  Routes.artistFor(remoteId),
                                  closePlayer: closePlayer,
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    if (albumId != null && albumId.isNotEmpty)
                      ListTile(
                        leading: const _MenuLeadingIcon(Icons.album_outlined),
                        title: Text(l.albumOpen),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                        ),
                        onTap: () {
                          final router = GoRouter.of(hostContext);
                          Navigator.of(sheetContext).pop();
                          pushShellRoute(
                            router,
                            Routes.albumFor(albumId),
                            closePlayer: closePlayer,
                          );
                        },
                      ),
                    if (shownArtist.isNotEmpty)
                      ListenableBuilder(
                        listenable: ArtistBlocklist.instance,
                        builder: (context, _) {
                          final blocked = ArtistBlocklist.instance
                              .isBlockedName(shownArtist);
                          return ListTile(
                            leading: _MenuLeadingIcon(
                              Icons.block_rounded,
                              destructive: !blocked,
                              highlighted: blocked,
                            ),
                            title: Text(
                              blocked ? l.artistUnblock : l.artistBlock,
                            ),
                            onTap: () {
                              Navigator.of(sheetContext).pop();
                              unawaited(
                                toggleArtistBlock(
                                  hostContext,
                                  ref,
                                  shownArtist,
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ListTile(
                      leading: const _MenuLeadingIcon(
                        Icons.info_outline_rounded,
                      ),
                      title: Text(l.menuDetails),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                      ),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        showTrackDetails(context, ref, localTrackId);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
            ),
          );
        },
      ),
    ),
  );
}

/// Выбор плейлиста прямо из плеера: сам находит, откуда трек и в какие
/// плейлисты его можно положить.
Future<void> showAddToPlaylist(
  BuildContext context,
  WidgetRef ref,
  String localTrackId,
) async {
  final services = ref.read(appServicesProvider);
  final albumId = await services.db.tracksDao.albumRemoteIdOf(localTrackId);
  final variants = await services.db.tracksDao.variantsOf(localTrackId);
  final remote = variants
      .where((v) => v.ref.source != SourceId.local)
      .firstOrNull;
  final yandexTrackId = variants
      .where((v) => v.ref.source == SourceId.yandex)
      .map((v) => v.ref.remoteId)
      .firstOrNull;
  if (!context.mounted) return;
  await _showAddToPlaylist(
    context,
    ref,
    localTrackId,
    yandexTrackId: yandexTrackId,
    albumId: albumId,
    linkSource: remote?.ref.source.wire ?? SourceId.local.wire,
    linkRemoteId: remote?.ref.remoteId ?? localTrackId,
  );
}

/// Выбор плейлиста для трека. Свои плейлисты Яндекса принимают только треки
/// Яндекса (запись идёт на сервер), а плейлисты на устройстве — любые, в том
/// числе локальные файлы.
Future<void> _showAddToPlaylist(
  BuildContext context,
  WidgetRef ref,
  String localTrackId, {
  String? yandexTrackId,
  String? albumId,
  required String linkSource,
  required String linkRemoteId,
}) async {
  final l = AppLocalizations.of(context);
  final services = ref.read(appServicesProvider);
  final all = await services.db.libraryDao.playlistsOverview();
  final canYandex = yandexTrackId != null && (albumId?.isNotEmpty ?? false);
  final yandexOwn = [
    if (canYandex)
      for (final playlist in all)
        if (playlist.source == SourceId.yandex.wire &&
            !playlist.id.substring('yandex:'.length).contains(':'))
          playlist,
  ];
  final device = [
    for (final playlist in all)
      if (playlist.source == SourceId.local.wire) playlist,
  ];
  if (!context.mounted) return;

  final scheme = Theme.of(context).colorScheme;
  Widget section(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
    child: Text(
      title,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: scheme.primary,
      ),
    ),
  );

  final outer = Motion.of(context).prefs.corner.radius.clamp(12.0, 20.0);

  Widget playlistTile(
    BuildContext sheetContext,
    PlaylistOverview playlist, {
    required IconData fallbackIcon,
  }) {
    final cover = playlist.coverUrl;
    final hasCover = cover != null && cover.isNotEmpty;
    final sub = [
      l.commonTrackCount(playlist.trackCount),
      if (playlist.source == SourceId.local.wire) l.collectionLocalTag,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: PressableScale(
        minScale: 0.985,
        child: Material(
          color: expressiveSheetCardColor(scheme),
          borderRadius: BorderRadius.circular(outer),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 4,
            ),
            leading: hasCover
                ? TrackCover(url: cover, size: 48, radius: 10)
                : Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      fallbackIcon,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
            title: Text(
              playlist.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
            onTap: () => Navigator.of(
              sheetContext,
            ).pop((playlist: playlist, create: false)),
          ),
        ),
      ),
    );
  }

  final choice =
      await showExpandableBottomSheet<({PlaylistOverview? playlist, bool create})>(
        context: context,
        headerBuilder: (sheetContext) => Align(
          alignment: Alignment.centerLeft,
          child: Text(
            l.menuAddToPlaylist,
            style: Theme.of(sheetContext).textTheme.titleLarge,
          ),
        ),
        bodyBuilder: (sheetContext, scroll) => ListView(
          controller: scroll,
          padding: EdgeInsets.only(
            bottom: 12 + MediaQuery.viewPaddingOf(sheetContext).bottom,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: PressableScale(
                minScale: 0.985,
                onTap: () => Navigator.of(
                  sheetContext,
                ).pop((playlist: null, create: true)),
                child: Material(
                  color: scheme.primaryContainer.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(outer),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        ExpressiveShapeBadge(
                          size: 46,
                          lobes: 4,
                          depth: 0.14,
                          spin: false,
                          backgroundColor: scheme.primary,
                          child: Icon(
                            Icons.add_rounded,
                            color: scheme.onPrimary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            l.playlistCreate,
                            style: Theme.of(sheetContext).textTheme.titleMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onPrimaryContainer,
                                ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: scheme.onPrimaryContainer,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (device.isNotEmpty) section(l.playlistTargetDevice),
            for (final playlist in device)
              playlistTile(
                sheetContext,
                playlist,
                fallbackIcon: Icons.smartphone_rounded,
              ),
            if (yandexOwn.isNotEmpty) section(l.playlistTargetYandex),
            for (final playlist in yandexOwn)
              playlistTile(
                sheetContext,
                playlist,
                fallbackIcon: Icons.queue_music_rounded,
              ),
            if (device.isEmpty && yandexOwn.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: Text(
                  l.addToPlaylistEmpty,
                  style: Theme.of(sheetContext).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      );
  if (choice == null || !context.mounted) return;

  var playlistId = choice.playlist?.id;
  var title = choice.playlist?.title;
  var isLocal = choice.playlist?.source == SourceId.local.wire;
  String? yandexKind = playlistId != null && !isLocal
      ? playlistId.substring('yandex:'.length)
      : null;
  if (choice.create) {
    final draft = await showCreatePlaylistSheet(context, ref);
    if (draft == null || !context.mounted) return;
    playlistId = draft.id;
    title = draft.title;
    isLocal = draft.local;
    yandexKind = draft.local ? null : draft.kind;
  }
  if (playlistId == null || title == null) return;

  var ok = false;
  if (isLocal) {
    await services.db.libraryDao.appendPlaylistTrack(
      playlistId: playlistId,
      localTrackId: localTrackId,
      sourceId: linkSource,
      remoteId: linkRemoteId,
    );
    ok = true;
  } else if (yandexKind != null && canYandex) {
    ok =
        await services.yandex?.addTrackToPlaylist(
          kind: yandexKind,
          trackId: yandexTrackId,
          albumId: albumId!,
        ) ??
        false;
    if (ok) {
      await services.db.libraryDao.appendPlaylistTrack(
        playlistId: playlistId,
        localTrackId: localTrackId,
        sourceId: SourceId.yandex.wire,
        remoteId: yandexTrackId,
      );
    }
  }
  if (!context.mounted) return;
  if (ok) {
    ref.invalidate(playlistProvider(playlistId));
    ref.invalidate(playlistsProvider);
    AppLogger.instance.info('в плейлист $playlistId добавлен $localTrackId');
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l.addToPlaylistDone(title))));
  } else {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l.addToPlaylistFailed)));
  }
}

class _MenuCardGroup extends StatelessWidget {
  const _MenuCardGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = Motion.of(context).prefs.corner.radius.clamp(16.0, 24.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: expressiveSheetCardColor(scheme),
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  indent: 62,
                  endIndent: 16,
                  color: scheme.outlineVariant.withValues(alpha: 0.28),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _MenuLeadingIcon extends StatelessWidget {
  const _MenuLeadingIcon(
    this.icon, {
    this.highlighted = false,
    this.destructive = false,
  });

  final IconData icon;
  final bool highlighted;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = highlighted
        ? scheme.primaryContainer
        : destructive
        ? scheme.errorContainer.withValues(alpha: 0.65)
        : scheme.surfaceContainerHigh;
    final fg = highlighted
        ? scheme.onPrimaryContainer
        : destructive
        ? scheme.onErrorContainer
        : scheme.onSurfaceVariant;
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(icon, size: 19, color: fg),
    );
  }
}

class _MenuCircle extends StatelessWidget {
  const _MenuCircle({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlighted;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = highlighted
        ? (destructive ? scheme.errorContainer : scheme.primaryContainer)
        : expressiveSheetCardColor(scheme);
    final fg = highlighted
        ? (destructive ? scheme.onErrorContainer : scheme.onPrimaryContainer)
        : scheme.onSurface;
    return PressableScale(
      onTap: onTap,
      minScale: 0.9,
      child: Column(
        children: [
          AnimatedContainer(
            duration: Motion.of(context).micro(180),
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(highlighted ? 20 : 30),
              border: highlighted
                  ? null
                  : Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.28),
                    ),
            ),
            child: Icon(icon, color: fg),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: 82,
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontWeight: highlighted ? FontWeight.w700 : null,
                color: highlighted ? fg : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _duration(int seconds) {
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return '$minutes:${rest.toString().padLeft(2, '0')}';
}

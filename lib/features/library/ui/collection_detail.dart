import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phoneyandex/widgets/sliver_bottom_inset.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app_providers.dart';
import '../playlist_cover.dart';
import '../track_list_text.dart';
import '../../../core/db/daos/library_dao.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/platform/mimiko_platform.dart';
import '../../../core/sources/source_dto.dart';
import '../../../features/player/player_snapshot.dart';
import '../../../l10n/app_localizations.dart';
import '../../../router/player_launch.dart';
import '../../../router/routes.dart';
import '../../../theme/app_motion.dart';
import '../../../features/downloads/download_service.dart';
import '../../../features/player/ui/mini_player.dart';
import '../../import/track_list_sheet.dart';
import '../playlist_create.dart';
import '../../../widgets/glass_top_bar.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/track_cover.dart';
import '../../../widgets/track_tile.dart';
import 'collection_facets.dart';
import 'collection_screen.dart' show SectionHeader, showSortSheet;
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/expressive_skeleton.dart';
import '../../../widgets/fab_menu.dart';
import '../../../widgets/hero_actions.dart';
import '../../../widgets/select_pill.dart';

/// Один раздел коллекции на весь экран: заголовок, счётчик, play/shuffle
/// и список с тем же сортиром, что и на главной.
class CollectionKindScreen extends ConsumerStatefulWidget {
  const CollectionKindScreen({super.key, required this.kind});

  final CollectionKind kind;

  @override
  ConsumerState<CollectionKindScreen> createState() =>
      _CollectionKindScreenState();
}

class _CollectionKindScreenState extends ConsumerState<CollectionKindScreen> {
  final ScrollController _scroll = ScrollController();

  CollectionKind get kind => widget.kind;

  /// Выбранный фильтр по источнику или жанру; null — все треки.
  FacetKey _facet;

  bool get _hasFacets =>
      kind == CollectionKind.liked || kind == CollectionKind.downloaded;

  Map<String, TrackFacet> get _facets => _hasFacets
      ? ref.watch(trackFacetsProvider(kind)).value ??
            const <String, TrackFacet>{}
      : const <String, TrackFacet>{};

  List<CollectionRow> _filtered(List<CollectionRow> all) =>
      applyFacet(all, _facets, _facet);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  IconData get _kindIcon => switch (kind) {
    CollectionKind.liked => Icons.favorite_rounded,
    CollectionKind.disliked => Icons.thumb_down_alt_rounded,
    CollectionKind.files => Icons.folder_rounded,
    CollectionKind.recent => Icons.history_rounded,
    CollectionKind.downloaded => Icons.offline_pin_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final rows = ref.watch(collectionProvider(kind));

    final title = switch (kind) {
      CollectionKind.liked => l.collectionLiked,
      CollectionKind.disliked => l.collectionDisliked,
      CollectionKind.files => l.collectionFiles,
      CollectionKind.recent => l.collectionRecent,
      CollectionKind.downloaded => l.collectionDownloaded,
    };

    // Мини-плеер плавает поверх страницы, как во вкладках.
    return MiniPlayerHost(
      child: Scaffold(
        body: rows.when(
          loading: () => _statusView(
            context,
            title,
            const SliverToBoxAdapter(child: _CollectionDetailSkeleton()),
          ),
          error: (error, _) => _statusView(
            context,
            title,
            SliverFillRemaining(
              hasScrollBody: false,
              child: _ExpressiveEmptyView(
                icon: Icons.error_outline_rounded,
                text: l.dbError('$error'),
                action: FilledButton.tonalIcon(
                  onPressed: () => ref.invalidate(collectionProvider(kind)),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l.commonRetry),
                ),
              ),
            ),
          ),
          data: (data) => _content(context, l, title, data, _filtered(data)),
        ),
      ),
    );
  }

  Widget _statusView(
    BuildContext context,
    String title,
    Widget sliver,
  ) =>
      Stack(
        fit: StackFit.expand,
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [sliver, const SliverBottomInset()],
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopBar(
              title: title,
              controller: _scroll,
              revealAt: 160,
            ),
          ),
        ],
      );

  Widget _buildHeroCover(BuildContext context, List<String> covers) {
    if (covers.isNotEmpty) {
      return _CoverMosaic(covers: covers.take(4).toList(), size: 200);
    }
    final scheme = Theme.of(context).colorScheme;
    final colors = kind == CollectionKind.liked
        ? const [Color(0xFFFF6B6B), Color(0xFFC62828)]
        : [
            scheme.primary.withValues(alpha: 0.72),
            scheme.tertiary.withValues(alpha: 0.48),
          ];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Center(
        child: Icon(
          _kindIcon,
          size: 76,
          color: kind == CollectionKind.liked
              ? Colors.white
              : scheme.onPrimary.withValues(alpha: 0.92),
        ),
      ),
    );
  }

  /// [shown] — список после фильтра. Считается один раз на сборку: раньше
  /// фильтр прогонялся заново для каждой строки, и длинная коллекция с
  /// выбранным жанром прокручивалась рывками.
  Widget _content(
    BuildContext context,
    AppLocalizations l,
    String title,
    List<CollectionRow> data,
    List<CollectionRow> shown,
  ) {
    final theme = Theme.of(context);
    final covers = shown
        .map((row) => row.coverPath ?? row.coverUrl)
        .whereType<String>()
        .toList();
    final totalSec = shown.fold<int>(0, (sum, row) => sum + row.durationSec);
    final minutes = totalSec ~/ 60;
    final duration = minutes < 60
        ? l.listenedMinutes(minutes)
        : '${l.listenedHours(minutes ~/ 60)} ${l.listenedMinutes(minutes % 60)}';
    final subtitle = shown.isEmpty
        ? l.collectionCount(0)
        : '${l.collectionCount(shown.length)} · $duration';

    return Stack(
      fit: StackFit.expand,
      children: [
        CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverToBoxAdapter(
              child: CoverHeroBackdrop(
                coverUrl: covers.firstOrNull,
                coverSize: 200,
                coverRadius: 22,
                glowColor: kind == CollectionKind.liked
                    ? const Color(0xFFE53935)
                    : null,
                coverChild: _buildHeroCover(context, covers),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                child: Column(
                  children: [
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (data.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _ExpressiveEmptyView(
                  icon: Icons.music_note_rounded,
                  text: _emptyFor(l),
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: HeroActionRow(
                  items: [
                    if (kind == CollectionKind.liked)
                      HeroActionItem(
                        icon: Icons.download_rounded,
                        label: l.playerDownload,
                        tooltip: l.collectionDownloadAllLikes,
                        onTap: () => _downloadAll(context, ref),
                      ),
                    HeroActionItem(
                      icon: Icons.shuffle_rounded,
                      label: l.collectionShuffleAll,
                      onTap: shown.isEmpty
                          ? null
                          : () => _play(context, ref, shown, 0, shuffle: true),
                    ),
                    HeroActionItem(
                      icon: Icons.content_copy_rounded,
                      label: l.trackListCopy,
                      onTap: shown.isEmpty
                          ? null
                          : () => copyTrackList(context, shown),
                    ),
                    HeroActionItem(
                      icon: Icons.play_arrow_rounded,
                      label: l.commonPlay,
                      primary: true,
                      onTap: shown.isEmpty
                          ? null
                          : () => _play(context, ref, shown, 0),
                    ),
                  ],
                ),
              ),
              // Фильтр по источнику и жанру, как в «Мне нравится» на ПК.
              if (_hasFacets)
                SliverToBoxAdapter(
                  child: FacetBar(
                    rows: data,
                    facets: _facets,
                    selected: _facet,
                    onSelect: (key) => setState(() => _facet = key),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 6)),
              if (shown.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _ExpressiveEmptyView(
                    icon: Icons.filter_alt_off_rounded,
                    text: l.searchNoResults,
                  ),
                )
              else
                SliverList.builder(
                  itemCount: shown.length,
                  itemBuilder: (context, index) => TrackTile(
                    row: shown[index],
                    queue: shown,
                    index: index,
                    kind: kind.name,
                    sourceTitle: title,
                  ),
                ),
            ],
            const SliverBottomInset(),
          ],
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: GlassTopBar(
            title: title,
            controller: _scroll,
            revealAt: 300,
            actions: [
              IconButton(
                tooltip: l.collectionSort,
                icon: const Icon(Icons.swap_vert_rounded),
                onPressed: () => showSortSheet(context, ref),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _downloadAll(BuildContext context, WidgetRef ref) async {
    final l = AppLocalizations.of(context);
    final queued = await ref
        .read(downloadControllerProvider.notifier)
        .downloadAllLikes();
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(l.collectionDownloadQueued(queued))));
  }

  String _emptyFor(AppLocalizations l) => switch (kind) {
    CollectionKind.liked => l.collectionEmptyLiked,
    CollectionKind.disliked => l.collectionEmptyDisliked,
    CollectionKind.files => l.collectionEmptyFiles,
    CollectionKind.recent => l.collectionEmptyRecent,
    CollectionKind.downloaded => l.collectionEmptyDownloaded,
  };

  Future<void> _play(
    BuildContext context,
    WidgetRef ref,
    List<CollectionRow> rows,
    int index, {
    bool shuffle = false,
  }) async {
    final router = GoRouter.of(context);
    final controller = ref.read(playbackControllerProvider);
    final title = switch (kind) {
      CollectionKind.liked => AppLocalizations.of(context).collectionLiked,
      CollectionKind.disliked => AppLocalizations.of(
        context,
      ).collectionDisliked,
      CollectionKind.files => AppLocalizations.of(context).collectionFiles,
      CollectionKind.recent => AppLocalizations.of(context).collectionRecent,
      CollectionKind.downloaded => AppLocalizations.of(
        context,
      ).collectionDownloaded,
    };
    unawaited(
      controller
          .playQueue(
            [for (final row in rows) row.localTrackId],
            startIndex: shuffle ? shuffleStartIndex(rows.length) : index,
            sourceHint: {'kind': kind.name, 'title': title},
          )
          .then((_) {
            if (shuffle) {
              return controller.setShuffle(PlaybackShuffle.shuffled);
            }
          }),
    );
    openPlayerAfterPlay(router);
  }
}

class _CoverMosaic extends StatelessWidget {
  const _CoverMosaic({required this.covers, required this.size});

  final List<String> covers;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (covers.length == 1) {
      return TrackCover(url: covers.first, size: size, radius: 0);
    }
    final empty = Theme.of(context).colorScheme.surfaceContainerHighest;
    Widget cell(int index) => Expanded(
      child: covers.length > index
          ? TrackCover(url: covers[index], size: double.infinity, radius: 0)
          : ColoredBox(color: empty),
    );
    return Column(
      children: [
        Expanded(child: Row(children: [cell(0), cell(1)])),
        Expanded(child: Row(children: [cell(2), cell(3)])),
      ],
    );
  }
}

enum _PlaylistsFilter { all, own, liked, albums }

/// Плейлисты и понравившиеся альбомы коллекции с разделением по разделам.
class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  bool _importingYandex = false;
  _PlaylistsFilter _filter = _PlaylistsFilter.all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(playlistSyncProvider.notifier).refresh());
      }
    });
  }

  Future<void> _create() async {
    final draft = await showCreatePlaylistSheet(context, ref);
    if (draft != null && mounted) {
      context.push(Routes.playlist(draft.id));
    }
  }

  Future<void> _importByLink() async {
    final result = await showTrackListImportSheet(context, byLink: true);
    if (result?.playlistId != null && mounted) {
      ref.invalidate(playlistsProvider);
      context.push(Routes.playlist(result!.playlistId!));
    }
  }

  Future<void> _importFromYandex() async {
    if (_importingYandex) return;
    _importingYandex = true;
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l.collectionImporting)));
    AppLogger.instance.info('плейлисты: запуск ручного импорта из Яндекса');
    try {
      final services = ref.read(appServicesProvider);
      final source = ref.read(yandexSourceProvider);
      final lists = await importYandexPlaylists(
        source: source,
        db: services.db,
      );
      await importYandexLikedAlbums(source: source, db: services.db);
      if (!mounted) return;
      ref.invalidate(playlistsProvider);
      ref.invalidate(likedAlbumsProvider);
      AppLogger.instance.info('плейлисты: импортировано $lists');
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(l.collectionImportedPlaylists(lists))),
        );
    } on Object catch (error) {
      AppLogger.instance.warn('плейлисты: ошибка импорта: $error');
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(l.collectionImportFailed('$error'))),
        );
    } finally {
      _importingYandex = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final playlists = ref.watch(playlistsProvider);
    final albums = ref.watch(likedAlbumsProvider);
    final albumRows = albums.value ?? const <LikedAlbumOverview>[];

    // Мини-плеер плавает поверх страницы, как во вкладках.
    final yandexReady =
        ref.watch(yandexAuthStateProvider).value?.isReady ?? false;

    return MiniPlayerHost(
      child: Builder(
        builder: (hostContext) => Scaffold(
          // Scaffold ставит FAB над системной полосой, а не над мини-плеером:
          // добираем высоту пилюли, которую MiniPlayerHost кладёт в padding.
          // Читаем её снаружи Scaffold — внутри он этот отступ обнуляет.
          floatingActionButton: Builder(
            builder: (context) => Padding(
              padding: EdgeInsets.only(
                bottom:
                    (MediaQuery.paddingOf(hostContext).bottom -
                            MediaQuery.viewPaddingOf(hostContext).bottom)
                        .clamp(0.0, double.infinity),
              ),
              child: FabMenu(
                tooltip: l.playlistCreate,
                items: [
                  if (yandexReady)
                    FabMenuItem(
                      icon: Icons.cloud_download_outlined,
                      label: l.collectionImportPlaylists,
                      onTap: _importFromYandex,
                    ),
                  FabMenuItem(
                    icon: Icons.link_rounded,
                    label: l.importLinkTitle,
                    onTap: _importByLink,
                  ),
                  FabMenuItem(
                    icon: Icons.playlist_add_rounded,
                    label: l.playlistCreate,
                    onTap: _create,
                  ),
                ],
              ),
            ),
          ),
          body: SafeArea(
            bottom: false,
            child: RefreshIndicator(
              onRefresh: () =>
                  ref.read(playlistSyncProvider.notifier).refresh(force: true),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  // Крупный заголовок; создание плейлиста — в FAB-меню.
                  SliverAppBar(
                    primary: false,
                    floating: true,
                    toolbarHeight: 64,
                    leadingWidth: 64,
                    backgroundColor: Theme.of(context).colorScheme.surface,
                    surfaceTintColor: Colors.transparent,
                    leading: const Padding(
                      padding: EdgeInsets.only(left: 12),
                      child: Center(child: ExpressiveBackButton()),
                    ),
                    title: Text(l.collectionPlaylists),
                    titleTextStyle: Theme.of(context).textTheme.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  ...switch (playlists) {
                    AsyncError(:final error) => [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _ExpressiveEmptyView(
                          icon: Icons.error_outline_rounded,
                          text: l.dbError('$error'),
                          action: FilledButton.tonalIcon(
                            onPressed: () => ref.invalidate(playlistsProvider),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: Text(l.commonRetry),
                          ),
                        ),
                      ),
                    ],
                    AsyncData(:final value) => _buildContentSlivers(
                      context,
                      l,
                      value,
                      albumRows,
                    ),
                    _ => [
                      const SliverToBoxAdapter(
                        child: _PlaylistListSkeleton(showFilterBar: true),
                      ),
                    ],
                  },
                  const SliverBottomInset(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildContentSlivers(
    BuildContext context,
    AppLocalizations l,
    List<PlaylistOverview> allPlaylists,
    List<LikedAlbumOverview> likedAlbums,
  ) {
    final own = <PlaylistOverview>[
      for (final p in allPlaylists)
        if (p.effectiveKind == 'user' || p.effectiveKind == 'local') p,
    ];
    final likedPlaylists = <PlaylistOverview>[
      for (final p in allPlaylists)
        if (p.effectiveKind != 'user' && p.effectiveKind != 'local') p,
    ];

    final allTotal = own.length + likedPlaylists.length + likedAlbums.length;
    final emptyEverywhere = allPlaylists.isEmpty && likedAlbums.isEmpty;

    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: SelectPillStrip(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
          pills: [
            SelectPill(
              label: '${l.filterAll} · $allTotal',
              selected: _filter == _PlaylistsFilter.all,
              onTap: () => setState(() => _filter = _PlaylistsFilter.all),
            ),
            SelectPill(
              label: '${l.playlistsOwnTab} · ${own.length}',
              selected: _filter == _PlaylistsFilter.own,
              onTap: () => setState(() => _filter = _PlaylistsFilter.own),
            ),
            SelectPill(
              label: '${l.playlistsLikedTab} · ${likedPlaylists.length}',
              selected: _filter == _PlaylistsFilter.liked,
              onTap: () => setState(() => _filter = _PlaylistsFilter.liked),
            ),
            SelectPill(
              label: '${l.albumsTitle} · ${likedAlbums.length}',
              selected: _filter == _PlaylistsFilter.albums,
              onTap: () => setState(() => _filter = _PlaylistsFilter.albums),
            ),
          ],
        ),
      ),
    ];

    if (emptyEverywhere) {
      slivers.add(
        SliverFillRemaining(
          hasScrollBody: false,
          child: _ExpressiveEmptyView(
            icon: Icons.queue_music_rounded,
            text: l.collectionEmptyPlaylists,
            action: FilledButton.tonalIcon(
              onPressed: _create,
              icon: const Icon(Icons.playlist_add_rounded),
              label: Text(l.playlistCreate),
            ),
          ),
        ),
      );
      return slivers;
    }

    if (_filter == _PlaylistsFilter.all || _filter == _PlaylistsFilter.own) {
      if (_filter == _PlaylistsFilter.own) {
        slivers.add(
          SliverToBoxAdapter(child: _CreatePlaylistRow(onTap: _create)),
        );
      }
      if (own.isNotEmpty) {
        if (_filter == _PlaylistsFilter.all) {
          slivers.add(
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                child: SectionHeader(title: l.playlistsOwnTab),
              ),
            ),
          );
        }
        slivers.add(
          SliverList.builder(
            itemCount: own.length,
            itemBuilder: (context, index) => _PlaylistListTile(
              playlist: own[index],
              delay: Duration(milliseconds: (index * 18).clamp(0, 160)),
            ),
          ),
        );
      } else if (_filter == _PlaylistsFilter.own) {
        slivers.add(
          SliverToBoxAdapter(
            child: _EmptyFilterHint(text: l.collectionEmptyOwnPlaylists),
          ),
        );
      }
    }

    if (_filter == _PlaylistsFilter.all || _filter == _PlaylistsFilter.liked) {
      if (likedPlaylists.isNotEmpty) {
        if (_filter == _PlaylistsFilter.all) {
          slivers.add(
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: SectionHeader(title: l.playlistsLikedTab),
              ),
            ),
          );
        }
        slivers.add(
          SliverList.builder(
            itemCount: likedPlaylists.length,
            itemBuilder: (context, index) => _PlaylistListTile(
              playlist: likedPlaylists[index],
              delay: Duration(milliseconds: (index * 18).clamp(0, 160)),
            ),
          ),
        );
      } else if (_filter == _PlaylistsFilter.liked) {
        slivers.add(
          SliverToBoxAdapter(
            child: _EmptyFilterHint(text: l.collectionEmptyLikedPlaylists),
          ),
        );
      }
    }

    if (_filter == _PlaylistsFilter.all ||
        _filter == _PlaylistsFilter.albums) {
      if (likedAlbums.isNotEmpty) {
        if (_filter == _PlaylistsFilter.all) {
          slivers.add(
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: SectionHeader(title: l.playlistsLikedAlbumsSection),
              ),
            ),
          );
        }
        slivers.add(
          SliverList.builder(
            itemCount: likedAlbums.length,
            itemBuilder: (context, index) => _LikedAlbumListTile(
              album: likedAlbums[index],
              delay: Duration(milliseconds: (index * 18).clamp(0, 160)),
            ),
          ),
        );
      } else if (_filter == _PlaylistsFilter.albums) {
        slivers.add(
          SliverToBoxAdapter(child: _EmptyFilterHint(text: l.albumsEmpty)),
        );
      }
    }

    return slivers;
  }
}

class _ExpressiveEmptyView extends StatelessWidget {
  const _ExpressiveEmptyView({
    required this.icon,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExpressiveShapeBadge(
              size: 72,
              lobes: 9,
              depth: 0.08,
              backgroundColor: scheme.surfaceContainerHigh,
              child: Icon(icon, size: 32, color: scheme.primary),
            ),
            const SizedBox(height: 14),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 16),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyFilterHint extends StatelessWidget {
  const _EmptyFilterHint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => _ExpressiveEmptyView(
    icon: Icons.library_music_outlined,
    text: text,
  );
}

class _CreatePlaylistRow extends StatelessWidget {
  const _CreatePlaylistRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: PressableScale(
        minScale: 0.985,
        onTap: onTap,
        child: Material(
          color: expressiveCardColor(scheme),
          borderRadius: BorderRadius.circular(outer),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                ExpressiveShapeBadge(
                  size: 56,
                  lobes: 4,
                  depth: 0.14,
                  backgroundColor: scheme.primaryContainer,
                  child: Icon(
                    Icons.playlist_add_rounded,
                    size: 26,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    l.playlistCreate,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(
                  Icons.add_rounded,
                  color: scheme.primary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaylistListTile extends StatelessWidget {
  const _PlaylistListTile({
    required this.playlist,
    this.delay = Duration.zero,
  });

  final PlaylistOverview playlist;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);
    final coverRadius = (outer - 6).clamp(8.0, 16.0);
    final sub = [
      l.commonTrackCount(playlist.trackCount),
      if (playlist.source == 'local') l.collectionLocalTag,
    ].join(' · ');

    return RiseIn(
      delay: delay,
      offset: 10,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: PressableScale(
          minScale: 0.985,
          onTap: () => context.push(Routes.playlist(playlist.id)),
          child: Material(
            color: expressiveCardColor(scheme),
            borderRadius: BorderRadius.circular(outer),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                children: [
                  TrackCover(
                    url: playlist.coverUrl,
                    size: 58,
                    radius: coverRadius,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          playlist.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LikedAlbumListTile extends StatelessWidget {
  const _LikedAlbumListTile({
    required this.album,
    this.delay = Duration.zero,
  });

  final LikedAlbumOverview album;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);
    final coverRadius = (outer - 6).clamp(8.0, 16.0);
    final sub = [
      if (album.artistName.isNotEmpty) album.artistName,
      if (album.year != null) '${album.year}',
      if (album.trackCount != null) l.commonTrackCount(album.trackCount!),
    ].join(' · ');

    return RiseIn(
      delay: delay,
      offset: 10,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: PressableScale(
          minScale: 0.985,
          onTap: () => context.push(Routes.albumFor(album.remoteAlbumId)),
          child: Material(
            color: expressiveCardColor(scheme),
            borderRadius: BorderRadius.circular(outer),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                children: [
                  TrackCover(
                    url: album.coverUrl,
                    size: 58,
                    radius: coverRadius,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          album.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (sub.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Понравившиеся альбомы коллекции — отдельный раздел рядом с «Плейлистами».
class AlbumsScreen extends ConsumerWidget {
  const AlbumsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final albums = ref.watch(likedAlbumsProvider);

    return MiniPlayerHost(
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () async {
              final services = ref.read(appServicesProvider);
              final source = ref.read(yandexSourceProvider);
              await importYandexLikedAlbums(source: source, db: services.db);
              ref.invalidate(likedAlbumsProvider);
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverAppBar(
                  primary: false,
                  floating: true,
                  toolbarHeight: 64,
                  leadingWidth: 64,
                  backgroundColor: Theme.of(context).colorScheme.surface,
                  surfaceTintColor: Colors.transparent,
                  leading: const Padding(
                    padding: EdgeInsets.only(left: 12),
                    child: Center(child: ExpressiveBackButton()),
                  ),
                  title: Text(l.albumsTitle),
                  titleTextStyle: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                switch (albums) {
                  AsyncError(:final error) => SliverFillRemaining(
                    hasScrollBody: false,
                    child: _ExpressiveEmptyView(
                      icon: Icons.error_outline_rounded,
                      text: l.dbError('$error'),
                      action: FilledButton.tonalIcon(
                        onPressed: () => ref.invalidate(likedAlbumsProvider),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: Text(l.commonRetry),
                      ),
                    ),
                  ),
                  AsyncData(:final value) when value.isEmpty =>
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: _EmptyFilterHint(text: l.albumsEmpty)),
                    ),
                  AsyncData(:final value) => SliverList.builder(
                    itemCount: value.length,
                    itemBuilder: (context, index) => _LikedAlbumListTile(
                      album: value[index],
                      delay: Duration(milliseconds: (index * 18).clamp(0, 160)),
                    ),
                  ),
                  _ => const SliverToBoxAdapter(
                    child: _PlaylistListSkeleton(showFilterBar: false),
                  ),
                },
                const SliverBottomInset(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Плейлист целиком: обложка, кнопки, треки в порядке источника.
class PlaylistScreen extends ConsumerStatefulWidget {
  const PlaylistScreen({super.key, required this.playlistId});

  final String playlistId;

  @override
  ConsumerState<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends ConsumerState<PlaylistScreen> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final detail = ref.watch(playlistProvider(widget.playlistId));

    // Мини-плеер плавает поверх страницы, как во вкладках.
    return MiniPlayerHost(
      child: Scaffold(
        body: detail.when(
          loading: () => _statusView(
            context,
            const SliverToBoxAdapter(child: _CollectionDetailSkeleton()),
          ),
          error: (error, _) => _statusView(
            context,
            SliverFillRemaining(
              hasScrollBody: false,
              child: _ExpressiveEmptyView(
                icon: Icons.error_outline_rounded,
                text: l.dbError('$error'),
                action: FilledButton.tonalIcon(
                  onPressed: () =>
                      ref.invalidate(playlistProvider(widget.playlistId)),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l.commonRetry),
                ),
              ),
            ),
          ),
          data: (value) {
            if (value == null) {
              return _statusView(
                context,
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _ExpressiveEmptyView(
                    icon: Icons.queue_music_rounded,
                    text: l.playlistNotFound,
                  ),
                ),
              );
            }
            final rows = value.rows;
            final theme = Theme.of(context);
            final subtitle = [
              l.commonTrackCount(rows.length),
              if (value.overview.source == 'local') l.collectionLocalTag,
            ].join(' · ');
            return Stack(
              fit: StackFit.expand,
              children: [
                CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverToBoxAdapter(
                      child: CoverHeroBackdrop(
                        coverUrl: value.overview.coverUrl,
                        coverSize: 200,
                        coverRadius: 22,
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                        child: Column(
                          children: [
                            Text(
                              value.overview.title,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              subtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: HeroActionRow(
                        items: [
                          HeroActionItem(
                            icon: Icons.download_rounded,
                            label: l.playerDownload,
                            tooltip: l.collectionDownloadAllLikes,
                            onTap: rows.isEmpty
                                ? null
                                : () => _downloadAll(context, ref, rows),
                          ),
                          HeroActionItem(
                            icon: Icons.shuffle_rounded,
                            label: l.collectionShuffleAll,
                            onTap: rows.isEmpty
                                ? null
                                : () => _play(
                                    context,
                                    ref,
                                    rows,
                                    0,
                                    title: value.overview.title,
                                    shuffle: true,
                                  ),
                          ),
                          if (value.overview.source == 'yandex')
                            HeroActionItem(
                              icon: Icons.share_rounded,
                              label: l.collectionShare,
                              onTap: () => _share(context, ref, value.overview),
                            )
                          else
                            HeroActionItem(
                              icon: Icons.image_outlined,
                              label: l.playlistCoverChange,
                              onTap: () => changePlaylistCover(
                                context,
                                ref,
                                widget.playlistId,
                              ),
                            ),
                          HeroActionItem(
                            icon: Icons.play_arrow_rounded,
                            label: l.commonPlay,
                            primary: true,
                            onTap: rows.isEmpty
                                ? null
                                : () => _play(
                                    context,
                                    ref,
                                    rows,
                                    0,
                                    title: value.overview.title,
                                  ),
                          ),
                        ],
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 6)),
                    if (rows.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _ExpressiveEmptyView(
                          icon: Icons.queue_music_rounded,
                          text: l.playlistEmpty,
                        ),
                      )
                    else
                      SliverList.builder(
                        itemCount: rows.length,
                        itemBuilder: (context, index) => TrackTile(
                          row: rows[index],
                          queue: rows,
                          index: index,
                          kind: 'playlist',
                          sourceTitle: value.overview.title,
                        ),
                      ),
                    const SliverBottomInset(),
                  ],
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: GlassTopBar(
                    title: value.overview.title,
                    controller: _scroll,
                    revealAt: 300,
                    actions: [
                      if (rows.isNotEmpty)
                        IconButton(
                          tooltip: l.trackListCopy,
                          icon: const Icon(Icons.content_copy_rounded),
                          onPressed: () => copyTrackList(context, rows),
                        ),
                      if (value.overview.source == 'yandex')
                        IconButton(
                          tooltip: l.playlistCoverChange,
                          icon: const Icon(Icons.image_outlined),
                          onPressed: () => changePlaylistCover(
                            context,
                            ref,
                            widget.playlistId,
                          ),
                        ),
                      if (value.overview.source == 'local')
                        IconButton(
                          tooltip: l.playlistDeleteLocal,
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () =>
                              _deleteLocal(context, ref, value.overview),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _statusView(BuildContext context, Widget sliver) => Stack(
    fit: StackFit.expand,
    children: [
      CustomScrollView(
        controller: _scroll,
        slivers: [sliver, const SliverBottomInset()],
      ),
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: GlassTopBar(
          title: '',
          controller: _scroll,
          revealAt: 300,
        ),
      ),
    ],
  );

  Future<void> _play(
    BuildContext context,
    WidgetRef ref,
    List<CollectionRow> rows,
    int index, {
    required String title,
    bool shuffle = false,
  }) async {
    final router = GoRouter.of(context);
    final controller = ref.read(playbackControllerProvider);
    unawaited(
      controller
          .playQueue(
            [for (final row in rows) row.localTrackId],
            startIndex: shuffle ? shuffleStartIndex(rows.length) : index,
            sourceHint: {
              'kind': 'playlist',
              'playlist': widget.playlistId,
              'title': title,
            },
          )
          .then((_) {
            if (shuffle) {
              return controller.setShuffle(PlaybackShuffle.shuffled);
            }
          }),
    );
    openPlayerAfterPlay(router);
  }

  /// Ссылка на плейлист Яндекса: `ownerUid:kind` уже внутри локального id,
  /// а для своих плейлистов владелец - текущий аккаунт.
  String? _shareLink(WidgetRef ref, PlaylistOverview overview) {
    if (overview.source != 'yandex') return null;
    final raw = overview.id.startsWith('yandex:')
        ? overview.id.substring(7)
        : overview.id;
    final parts = raw.split(':');
    final String owner;
    final String kind;
    if (parts.length == 2) {
      owner = parts.first;
      kind = parts.last;
    } else {
      final auth = ref.read(appServicesProvider).yandex?.auth;
      if (auth is! AuthReady) return null;
      owner = auth.uid;
      kind = raw;
    }
    return 'https://music.yandex.ru/users/$owner/playlists/$kind';
  }

  Future<void> _deleteLocal(
    BuildContext context,
    WidgetRef ref,
    PlaylistOverview overview,
  ) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showExpressiveConfirmDialog(
      context,
      icon: Icons.delete_outline_rounded,
      title: l.playlistDeleteLocal,
      message: l.playlistDeleteConfirm(overview.title),
      cancelLabel: l.commonCancel,
      confirmLabel: l.commonDelete,
    );
    if (!confirmed || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    await ref
        .read(appServicesProvider)
        .db
        .libraryDao
        .deleteLocalPlaylist(overview.id);
    if (!context.mounted) return;
    ref.invalidate(playlistsProvider);
    Navigator.of(context).maybePop();
    messenger.showSnackBar(SnackBar(content: Text(l.playlistDeleted)));
  }

  Future<void> _share(
    BuildContext context,
    WidgetRef ref,
    PlaylistOverview overview,
  ) async {
    final link = _shareLink(ref, overview);
    if (link == null) return;
    await MimikoPlatform.shareText('${overview.title}\n$link');
  }

  Future<void> _downloadAll(
    BuildContext context,
    WidgetRef ref,
    List<CollectionRow> rows,
  ) async {
    final l = AppLocalizations.of(context);
    final queued = await ref
        .read(downloadControllerProvider.notifier)
        .downloadAllTracks([for (final row in rows) row.localTrackId]);
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(l.collectionDownloadQueued(queued))));
  }
}

class _CollectionDetailSkeleton extends StatelessWidget {
  const _CollectionDetailSkeleton();

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return SkeletonPulseScope(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, top + 48, 16, 24),
        child: Column(
          children: [
            const SkeletonBox(
              width: 200,
              height: 200,
              radius: 22,
              tint: true,
            ),
            const SizedBox(height: 18),
            const SkeletonLine(width: 170, height: 22, tint: true),
            const SizedBox(height: 8),
            const SkeletonLine(width: 112, height: 12),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: const [
                SkeletonBox(width: 54, height: 54, radius: 27),
                SizedBox(width: 14),
                SkeletonBox(width: 54, height: 54, radius: 27),
                SizedBox(width: 14),
                SkeletonBox(width: 54, height: 54, radius: 27, tint: true),
              ],
            ),
            const SizedBox(height: 22),
            const SkeletonTrackList(
              count: 6,
              padding: EdgeInsets.symmetric(vertical: 6),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistListSkeleton extends StatelessWidget {
  const _PlaylistListSkeleton({required this.showFilterBar});

  final bool showFilterBar;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outer = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);
    final coverRadius = (outer - 6).clamp(8.0, 16.0);
    return SkeletonPulseScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showFilterBar)
            const SelectPillStrip(
              padding: EdgeInsets.fromLTRB(16, 2, 16, 12),
              pills: [
                SkeletonBox(width: 76, height: 40, radius: 20, tint: true),
                SkeletonBox(width: 132, height: 40, radius: 20),
                SkeletonBox(width: 132, height: 40, radius: 20),
                SkeletonBox(width: 102, height: 40, radius: 20),
              ],
            ),
          for (var i = 0; i < 6; i++)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: expressiveCardColor(scheme),
                  borderRadius: BorderRadius.circular(outer),
                ),
                child: Row(
                  children: [
                    SkeletonBox(
                      width: 58,
                      height: 58,
                      radius: coverRadius,
                      tint: i == 0,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonLine(
                            width: i.isEven ? 168 : 132,
                            height: 15,
                            tint: i == 0,
                          ),
                          const SizedBox(height: 6),
                          const SkeletonLine(width: 82, height: 11),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

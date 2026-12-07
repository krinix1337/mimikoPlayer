import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:phoneyandex/widgets/sliver_bottom_inset.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/content/artist_blocklist.dart';
import '../artist_block_action.dart';
import '../track_share.dart';
import '../../../app_providers.dart';
import '../../../core/content/ai_filter.dart';
import '../../../core/sources/source_dto.dart';
import '../../../features/downloads/download_service.dart';
import '../../../features/player/player_snapshot.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/app_motion.dart';
import '../../library/track_list_text.dart';
import '../../../router/player_launch.dart';
import '../../../router/routes.dart';
import '../../../sources/yandex/yandex_source.dart';
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/feedback_icon.dart';
import '../../../widgets/glass_top_bar.dart';
import '../../../widgets/hero_actions.dart';
import '../../../widgets/play_shuffle_row.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/remote_track_actions.dart';
import '../../../widgets/track_badges.dart';
import '../../../widgets/track_cover.dart';
import '../../../widgets/track_tile.dart';
import '../../../widgets/expressive_loader.dart';
import '../../../widgets/expressive_skeleton.dart';

/// Проигрывание пачки удалённых треков: свести в базу, поставить очередь,
/// открыть плеер. Одно место на все карточки каталога.
Future<void> playRemoteTracks(
  BuildContext context,
  WidgetRef ref,
  List<SourceTrack> tracks, {
  int startIndex = 0,
  String kind = 'catalog',
  String? title,
  bool shuffle = false,
}) async {
  if (tracks.isEmpty) return;
  final router = GoRouter.of(context);
  final services = ref.read(appServicesProvider);
  final controller = ref.read(playbackControllerProvider);
  final ids = await services.db.tracksDao.ingestAll(tracks);
  unawaited(
    controller
        .playQueue(
          ids,
          startIndex: shuffle ? shuffleStartIndex(tracks.length) : startIndex,
          sourceHint: {
            'kind': kind,
            if (title != null && title.isNotEmpty) 'title': title,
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

class ArtistScreen extends ConsumerStatefulWidget {
  const ArtistScreen({super.key, required this.artistId});

  final String artistId;

  @override
  ConsumerState<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends ConsumerState<ArtistScreen> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final brief = ref.watch(artistBriefProvider(widget.artistId));

    return brief.when(
      loading: () => const _CatalogStatusScaffold(
        body: _ArtistDetailSkeleton(),
      ),
      error: (error, _) => _CatalogStatusScaffold(
        body: _CatalogStateMessage(
          icon: Icons.error_outline_rounded,
          message: l.dbError('$error'),
          onRetry: () => ref.invalidate(artistBriefProvider(widget.artistId)),
        ),
      ),
      data: (artist) {
        if (artist == null) {
          return _CatalogStatusScaffold(
            body: _CatalogStateMessage(
              icon: Icons.person_off_rounded,
              message: l.searchNoResults,
              onRetry: () =>
                  ref.invalidate(artistBriefProvider(widget.artistId)),
            ),
          );
        }
        final topPopular = artist.popular.take(9).toList();
        return Scaffold(
          body: Stack(
            children: [
              CustomScrollView(
                controller: _scroll,
                slivers: [
                  SliverToBoxAdapter(
                    child: _ArtistHero(
                      title: artist.name,
                      coverUrl: artist.coverUrl,
                      listeners: artist.listeners?.toInt(),
                      trackCount: artist.trackCount,
                      onAvatarTap: artist.coverUrl == null
                          ? null
                          : () => _showArtistPhoto(
                              context,
                              artist.coverUrl!,
                              artist.name,
                            ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: ListenableBuilder(
                      listenable: ArtistBlocklist.instance,
                      builder: (context, _) {
                        final blocked = ArtistBlocklist.instance.isBlockedName(
                          artist.name,
                        );
                        return HeroActionRow(
                          items: [
                            HeroActionItem(
                              icon: Icons.play_arrow_rounded,
                              label: l.commonPlay,
                              primary: true,
                              onTap: artist.popular.isEmpty
                                  ? null
                                  : () => playRemoteTracks(
                                      context,
                                      ref,
                                      artist.popular,
                                      kind: 'artist',
                                      title: artist.name,
                                    ),
                            ),
                            HeroActionItem(
                              icon: Icons.shuffle_rounded,
                              label: l.collectionShuffleAll,
                              onTap: artist.popular.isEmpty
                                  ? null
                                  : () => playRemoteTracks(
                                      context,
                                      ref,
                                      artist.popular,
                                      kind: 'artist',
                                      title: artist.name,
                                      shuffle: true,
                                    ),
                            ),
                            HeroActionItem(
                              icon: Icons.share_rounded,
                              label: l.collectionShare,
                              onTap: () => shareArtist(
                                artistId: widget.artistId,
                                name: artist.name,
                              ),
                            ),
                            HeroActionItem(
                              icon: Icons.block_rounded,
                              label: blocked
                                  ? l.artistActionShow
                                  : l.artistActionHide,
                              tooltip: blocked
                                  ? l.artistUnblock
                                  : l.artistBlock,
                              active: blocked,
                              destructive: true,
                              onTap: () => toggleArtistBlock(
                                context,
                                ref,
                                artist.name,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  if (topPopular.isNotEmpty)
                    SliverToBoxAdapter(
                      child: _SectionLinkHeader(
                        title: l.artistPopularTracks,
                        actionLabel: l.artistAllTracks,
                        onTap: () => context.push(
                          Routes.artistTracksFor(widget.artistId),
                        ),
                      ),
                    ),
                  if (topPopular.length > 3)
                    SliverToBoxAdapter(
                      child: _PopularTracksPager(
                        tracks: topPopular,
                        queue: artist.popular,
                        artistName: artist.name,
                      ),
                    )
                  else if (topPopular.isNotEmpty)
                    SliverList.builder(
                      itemCount: topPopular.length,
                      itemBuilder: (context, index) => _RemoteTrackTile(
                        track: topPopular[index],
                        queue: artist.popular,
                        index: index,
                        kind: 'artist',
                        title: artist.name,
                      ),
                    ),
                  if (artist.albums.isNotEmpty || (artist.albumCount ?? 0) > 0)
                    SliverToBoxAdapter(
                      child: _SectionLinkHeader(
                        title: l.albumsTitle,
                        actionLabel: l.artistAllAlbums,
                        onTap: () => context.push(
                          Routes.artistAlbumsFor(widget.artistId),
                        ),
                      ),
                    ),
                  if (artist.albums.isNotEmpty)
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: ExpressiveAlbumCard.preferredHeight(
                          context,
                          156,
                        ),
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: artist.albums.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 12),
                          itemBuilder: (context, index) {
                            final item = artist.albums[index];
                            return SizedBox(
                              width: 156,
                              child: ExpressiveAlbumCard(
                                album: item,
                                coverSize: 140,
                                onTap: () =>
                                    context.push(Routes.albumFor(item.remoteId)),
                              ),
                            );
                          },
                        ),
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
                  title: artist.name,
                  controller: _scroll,
                  revealAt: 220,
                  actions: [
                    if (artist.coverUrl != null)
                      IconButton(
                        tooltip: l.artistPhoto,
                        icon: const Icon(Icons.open_in_full_rounded),
                        onPressed: () => _showArtistPhoto(
                          context,
                          artist.coverUrl!,
                          artist.name,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static String _compact(int value) {
    if (value < 1000) return '$value';
    if (value < 1000000) return '${(value / 1000).toStringAsFixed(0)}K';
    return '${(value / 1000000).toStringAsFixed(1)}M';
  }
}

class _SectionLinkHeader extends StatelessWidget {
  const _SectionLinkHeader({
    required this.title,
    required this.actionLabel,
    required this.onTap,
  });

  final String title;
  final String actionLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          ExpressiveActionPill(label: actionLabel, onTap: onTap),
        ],
      ),
    );
  }
}

/// Трёхстрочные горизонтальные столбцы популярных треков, как в Яндекс Музыке.
class _PopularTracksPager extends StatefulWidget {
  const _PopularTracksPager({
    required this.tracks,
    required this.queue,
    required this.artistName,
  });

  final List<SourceTrack> tracks;
  final List<SourceTrack> queue;
  final String artistName;

  @override
  State<_PopularTracksPager> createState() => _PopularTracksPagerState();
}

class _PopularTracksPagerState extends State<_PopularTracksPager> {
  final PageController _controller = PageController(viewportFraction: 0.90);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = (widget.tracks.length / 3).ceil();
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.35);
    return SizedBox(
      height: 244 * scale,
      child: PageView.builder(
        controller: _controller,
        padEnds: false,
        itemCount: pages,
        itemBuilder: (context, pageIndex) {
          final start = pageIndex * 3;
          final end = (start + 3).clamp(0, widget.tracks.length);
          return Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = start; i < end; i++)
                  _RemoteTrackTile(
                    track: widget.tracks[i],
                    queue: widget.queue,
                    index: i,
                    kind: 'artist',
                    title: widget.artistName,
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ArtistBackdrop extends StatelessWidget {
  const _ArtistBackdrop({this.coverUrl, this.onAvatarTap});

  final String? coverUrl;
  final VoidCallback? onAvatarTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onAvatarTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (coverUrl != null)
            CachedNetworkImage(
              imageUrl: coverUrl!,
              fit: BoxFit.cover,
              alignment: const Alignment(0, -0.28),
              placeholder: (_, _) => BlurredCover(url: coverUrl, opacity: 0.4),
              errorWidget: (_, _, _) =>
                  Container(color: scheme.surfaceContainerHigh),
            )
          else
            Container(
              color: scheme.surfaceContainerHigh,
              child: Icon(
                Icons.person_rounded,
                size: 72,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  scheme.surface.withValues(alpha: 0.30),
                  Colors.transparent,
                  scheme.surface.withValues(alpha: 0.72),
                  scheme.surface,
                ],
                stops: const [0.0, 0.28, 0.78, 1.0],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistHero extends StatelessWidget {
  const _ArtistHero({
    required this.title,
    this.coverUrl,
    this.listeners,
    this.trackCount,
    this.onAvatarTap,
  });

  final String title;
  final String? coverUrl;
  final int? listeners;
  final int? trackCount;
  final VoidCallback? onAvatarTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    final meta = [
      if (listeners != null) l.artistListeners(_ArtistScreenState._compact(listeners!)),
      if (trackCount != null) l.commonTrackCount(trackCount!),
    ].join(' · ');

    return SizedBox(
      height: topInset + 276,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRect(
            child: _ArtistBackdrop(
              coverUrl: coverUrl,
              onAvatarTap: onAvatarTap,
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 10,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.headphones_rounded,
                        size: 15,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Все треки артиста отдельным экраном: полный список вместо популярной
/// пятёрки на карточке.
class ArtistTracksScreen extends ConsumerWidget {
  const ArtistTracksScreen({super.key, required this.artistId});

  final String artistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final tracks = ref.watch(artistTracksProvider(artistId));

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            leadingWidth: 64,
            backgroundColor: Theme.of(context).colorScheme.surface,
            surfaceTintColor: Colors.transparent,
            leading: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Center(
                child: ExpressiveBackButton(onPressed: () => context.pop()),
              ),
            ),
            title: Text(l.artistAllTracks),
            titleTextStyle: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          ...tracks.when(
            loading: () => const [
              SliverToBoxAdapter(
                child: SkeletonPulseScope(
                  child: Padding(
                    padding: EdgeInsets.only(top: 8, bottom: 24),
                    child: SkeletonTrackList(count: 8),
                  ),
                ),
              ),
            ],
            error: (error, _) => [
              SliverFillRemaining(
                hasScrollBody: false,
                child: _CatalogStateMessage(
                  icon: Icons.error_outline_rounded,
                  message: l.dbError('$error'),
                  onRetry: () => ref.invalidate(artistTracksProvider(artistId)),
                ),
              ),
            ],
            data: (list) => list.isEmpty
                ? [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _CatalogStateMessage(
                        icon: Icons.music_off_rounded,
                        message: l.searchNoResults,
                      ),
                    ),
                  ]
                : [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        child: PlayShuffleRow(
                          onPlay: () => playRemoteTracks(
                            context,
                            ref,
                            list,
                            kind: 'artist',
                          ),
                          onShuffle: () => playRemoteTracks(
                            context,
                            ref,
                            list,
                            kind: 'artist',
                            shuffle: true,
                          ),
                        ),
                      ),
                    ),
                    SliverList.builder(
                      itemCount: list.length,
                      itemBuilder: (context, index) => _RemoteTrackTile(
                        track: list[index],
                        queue: list,
                        index: index,
                        kind: 'artist',
                      ),
                    ),
                  ],
          ),
          const SliverBottomInset(),
        ],
      ),
    );
  }
}

/// Вся дискография артиста: сетка обложек, а не обрезанная лента на карточке.
class ArtistAlbumsScreen extends ConsumerWidget {
  const ArtistAlbumsScreen({super.key, required this.artistId});

  final String artistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final albums = ref.watch(artistAlbumsProvider(artistId));

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            leadingWidth: 64,
            backgroundColor: Theme.of(context).colorScheme.surface,
            surfaceTintColor: Colors.transparent,
            leading: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Center(
                child: ExpressiveBackButton(onPressed: () => context.pop()),
              ),
            ),
            title: Text(l.artistAllAlbums),
            titleTextStyle: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          albums.when(
            loading: () => const SliverToBoxAdapter(
              child: _CatalogAlbumGridSkeleton(),
            ),
            error: (error, _) => SliverFillRemaining(
              hasScrollBody: false,
              child: _CatalogStateMessage(
                icon: Icons.error_outline_rounded,
                message: l.dbError('$error'),
                onRetry: () => ref.invalidate(artistAlbumsProvider(artistId)),
              ),
            ),
            data: (list) => list.isEmpty
                ? SliverFillRemaining(
                    hasScrollBody: false,
                    child: _CatalogStateMessage(
                      icon: Icons.album_outlined,
                      message: l.searchNoResults,
                    ),
                  )
                : SliverLayoutBuilder(
                    builder: (context, constraints) {
                      const horizontalPadding = 16.0;
                      const crossAxisSpacing = 12.0;
                      final cardWidth =
                          (constraints.crossAxisExtent -
                              horizontalPadding * 2 -
                              crossAxisSpacing) /
                          2;
                      final coverSize = (cardWidth - 16).clamp(64.0, 400.0);
                      return SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          horizontalPadding,
                          8,
                          horizontalPadding,
                          16,
                        ),
                        sliver: SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: crossAxisSpacing,
                                mainAxisExtent:
                                    ExpressiveAlbumCard.preferredHeight(
                                      context,
                                      cardWidth,
                                    ),
                              ),
                          delegate: SliverChildBuilderDelegate(
                            childCount: list.length,
                            (context, index) {
                              final album = list[index];
                              return ExpressiveAlbumCard(
                                album: album,
                                coverSize: coverSize,
                                onTap: () =>
                                    context.push(Routes.albumFor(album.remoteId)),
                              );
                            },
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const SliverBottomInset(),
        ],
      ),
    );
  }
}

Future<void> _showArtistPhoto(BuildContext context, String url, String name) =>
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (dialogContext) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 5,
                child: Center(
                  child: CachedNetworkImage(
                    imageUrl: url,
                    width: double.infinity,
                    height: double.infinity,
                    fit: BoxFit.contain,
                    placeholder: (_, _) => const Center(
                      child: ExpressiveLoader(color: Colors.white),
                    ),
                    errorWidget: (_, _, _) => const Center(
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white54,
                        size: 52,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: IconButton(
                  tooltip: AppLocalizations.of(dialogContext).playerBack,
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

class AlbumScreen extends ConsumerStatefulWidget {
  const AlbumScreen({super.key, required this.albumId});

  final String albumId;

  @override
  ConsumerState<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends ConsumerState<AlbumScreen> {
  final ScrollController _scroll = ScrollController();
  bool? _likedOverride;

  @override
  void didUpdateWidget(covariant AlbumScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.albumId != widget.albumId) {
      _likedOverride = null;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _toggleAlbumLike(AlbumSnapshot album, bool nextLiked) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final services = ref.read(appServicesProvider);
    setState(() => _likedOverride = nextLiked);

    await setAlbumLikeLocal(services, album, nextLiked);
    if (!mounted) return;
    ref.invalidate(albumLikedProvider(widget.albumId));
    ref.invalidate(likedAlbumsProvider);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(nextLiked ? l.albumLikeAdded : l.albumLikeRemoved),
        ),
      );
    unawaited(
      syncAlbumLikeRemote(services, widget.albumId, nextLiked).then((synced) {
        if (!synced && services.yandex != null && mounted) {
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  '${nextLiked ? l.albumLikeAdded : l.albumLikeRemoved} · ${l.feedbackLocalOnly}',
                ),
              ),
            );
        }
      }),
    );
  }

  Future<void> _downloadAlbum(AlbumSnapshot album) async {
    if (album.tracks.isEmpty) return;
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final services = ref.read(appServicesProvider);
    final ids = await services.db.tracksDao.ingestAll(album.tracks);
    if (!mounted) return;
    final queued = await ref
        .read(downloadControllerProvider.notifier)
        .downloadAllTracks(ids);
    if (!mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l.collectionDownloadQueued(queued))));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final album = ref.watch(albumProvider(widget.albumId));
    final dbLiked = ref.watch(albumLikedProvider(widget.albumId)).value;
    final liked = _likedOverride ?? dbLiked ?? false;

    return album.when(
      loading: () => const _CatalogStatusScaffold(
        body: _AlbumDetailSkeleton(),
      ),
      error: (error, _) => _CatalogStatusScaffold(
        body: _CatalogStateMessage(
          icon: Icons.error_outline_rounded,
          message: l.dbError('$error'),
          onRetry: () => ref.invalidate(albumProvider(widget.albumId)),
        ),
      ),
      data: (value) {
        if (value == null) {
          return _CatalogStatusScaffold(
            body: _CatalogStateMessage(
              icon: Icons.album_outlined,
              message: l.searchNoResults,
              onRetry: () => ref.invalidate(albumProvider(widget.albumId)),
            ),
          );
        }
        final theme = Theme.of(context);
        final metaParts = <String>[
          if (value.year != null) '${value.year}',
          l.commonTrackCount(value.tracks.length),
        ];
        return Scaffold(
          body: Stack(
            children: [
              CustomScrollView(
                controller: _scroll,
                slivers: [
                  SliverToBoxAdapter(
                    child: CoverHeroBackdrop(
                      coverUrl: value.coverUrl,
                      coverSize: 196,
                      coverRadius: 22,
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                      child: Column(
                        children: [
                          Text(
                            value.title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            runSpacing: 2,
                            children: [
                              if (value.artists.isNotEmpty)
                                _AlbumArtistsLinks(
                                  artists: value.artists,
                                  artistIds: value.artistIds,
                                ),
                              if (metaParts.isNotEmpty)
                                Text(
                                  [
                                    if (value.artists.isNotEmpty) '·',
                                    metaParts.join(' · '),
                                  ].join(' '),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                            ],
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
                          onTap: value.tracks.isEmpty
                              ? null
                              : () => _downloadAlbum(value),
                        ),
                        HeroActionItem(
                          icon: liked
                              ? Icons.favorite_rounded
                              : Icons.favorite_outline_rounded,
                          label: l.menuLike,
                          tooltip: liked ? l.commonUnlike : l.commonLike,
                          active: liked,
                          feedbackKind: FeedbackAnimKind.like,
                          feedbackItemKey: value.remoteId,
                          onTap: () => _toggleAlbumLike(value, !liked),
                        ),
                        HeroActionItem(
                          icon: Icons.share_rounded,
                          label: l.collectionShare,
                          onTap: () => shareAlbum(
                            albumId: value.remoteId,
                            title: value.title,
                            artists: value.artists,
                          ),
                        ),
                        HeroActionItem(
                          icon: Icons.play_arrow_rounded,
                          label: l.commonPlay,
                          primary: true,
                          onTap: value.tracks.isEmpty
                              ? null
                              : () => playRemoteTracks(
                                  context,
                                  ref,
                                  value.tracks,
                                  kind: 'album',
                                  title: value.title,
                                ),
                        ),
                      ],
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 6)),
                  SliverList.builder(
                    itemCount: value.tracks.length,
                    itemBuilder: (context, index) => _RemoteTrackTile(
                      track: value.tracks[index],
                      queue: value.tracks,
                      index: index,
                      kind: 'album',
                      title: value.title,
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
                  title: value.title,
                  controller: _scroll,
                  revealAt: 300,
                  actions: [
                    if (value.tracks.isNotEmpty)
                      IconButton(
                        tooltip: l.collectionShuffleAll,
                        icon: const Icon(Icons.shuffle_rounded),
                        onPressed: () => playRemoteTracks(
                          context,
                          ref,
                          value.tracks,
                          kind: 'album',
                          title: value.title,
                          shuffle: true,
                        ),
                      ),
                    if (value.tracks.isNotEmpty)
                      IconButton(
                        tooltip: l.trackListCopy,
                        icon: const Icon(Icons.content_copy_rounded),
                        onPressed: () =>
                            copyRemoteTrackList(context, value.tracks),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class ChartScreen extends ConsumerStatefulWidget {
  const ChartScreen({super.key});

  @override
  ConsumerState<ChartScreen> createState() => _ChartScreenState();
}

class _ChartScreenState extends ConsumerState<ChartScreen> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final chart = ref.watch(chartProvider);

    if (chart.isLoading && chart.value == null) {
      return _CatalogStatusScaffold(
        title: l.chartTitle,
        body: const _ChartPageSkeleton(),
      );
    }
    if (chart.hasError && chart.value == null) {
      return _CatalogStatusScaffold(
        title: l.chartTitle,
        body: _CatalogStateMessage(
          icon: Icons.error_outline_rounded,
          message: l.dbError('${chart.error}'),
          onRetry: () => ref.invalidate(chartProvider),
        ),
      );
    }

    final entries = chart.value ?? const <ChartEntry>[];
    if (entries.isEmpty) {
      return _CatalogStatusScaffold(
        title: l.chartTitle,
        body: _CatalogStateMessage(
          icon: Icons.trending_up_rounded,
          message: l.searchNoResults,
          onRetry: () => ref.invalidate(chartProvider),
        ),
      );
    }

    final tracks = [for (final entry in entries) entry.track];
    final covers = [
      for (final entry in entries)
        if (entry.track.coverUrl != null) entry.track.coverUrl!,
    ].take(4).toList();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final topEntry = entries.first;
    final restCount = entries.length - 1;

    return Scaffold(
      body: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(
                child: CoverHeroBackdrop(
                  coverUrl: covers.isNotEmpty ? covers.first : null,
                  glowColor: scheme.primary,
                  coverSize: 196,
                  coverRadius: 22,
                  coverChild: covers.isEmpty
                      ? ColoredBox(
                          color: scheme.surfaceContainerHigh,
                          child: Icon(
                            Icons.trending_up_rounded,
                            color: scheme.primary,
                            size: 56,
                          ),
                        )
                      : _ChartMosaic(covers: covers),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                  child: Column(
                    children: [
                      Text(
                        l.discoverChart,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l.chartSubtitle,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          l.commonTrackCount(entries.length),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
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
                      icon: Icons.play_arrow_rounded,
                      label: l.commonPlay,
                      primary: true,
                      onTap: () => playRemoteTracks(
                        context,
                        ref,
                        tracks,
                        kind: 'chart',
                        title: l.discoverChart,
                      ),
                    ),
                    HeroActionItem(
                      icon: Icons.shuffle_rounded,
                      label: l.collectionShuffleAll,
                      onTap: () => playRemoteTracks(
                        context,
                        ref,
                        tracks,
                        kind: 'chart',
                        title: l.discoverChart,
                        shuffle: true,
                      ),
                    ),
                  ],
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: _ChartTrackCard(
                    entry: topEntry,
                    queue: tracks,
                    index: 0,
                    chartTitle: l.discoverChart,
                    highlighted: true,
                  ),
                ),
              ),
              if (restCount > 0)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  sliver: SliverList.builder(
                    itemCount: restCount,
                    itemBuilder: (context, offset) {
                      final index = offset + 1;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: _ChartTrackCard(
                          entry: entries[index],
                          queue: tracks,
                          index: index,
                          chartTitle: l.discoverChart,
                          isFirstInGroup: offset == 0,
                          isLastInGroup: offset == restCount - 1,
                        ),
                      );
                    },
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
              title: l.discoverChart,
              controller: _scroll,
              revealAt: 300,
              actions: [
                IconButton(
                  tooltip: l.collectionShuffleAll,
                  icon: const Icon(Icons.shuffle_rounded),
                  onPressed: () => playRemoteTracks(
                    context,
                    ref,
                    tracks,
                    kind: 'chart',
                    title: l.discoverChart,
                    shuffle: true,
                  ),
                ),
                IconButton(
                  tooltip: l.trackListCopy,
                  icon: const Icon(Icons.content_copy_rounded),
                  onPressed: () => copyRemoteTrackList(context, tracks),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChartMosaic extends StatelessWidget {
  const _ChartMosaic({required this.covers});

  final List<String> covers;

  @override
  Widget build(BuildContext context) {
    if (covers.length == 1) {
      return TrackCover(url: covers.first, size: double.infinity, radius: 0);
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

class _ChartTrackCard extends ConsumerWidget {
  const _ChartTrackCard({
    required this.entry,
    required this.queue,
    required this.index,
    required this.chartTitle,
    this.highlighted = false,
    this.isFirstInGroup = false,
    this.isLastInGroup = false,
  });

  final ChartEntry entry;
  final List<SourceTrack> queue;
  final int index;
  final String chartTitle;
  final bool highlighted;
  final bool isFirstInGroup;
  final bool isLastInGroup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final track = entry.track;
    final isCurrent = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => s.current?.matchesRemote(track.ref) ?? false,
      ),
    );
    final aiReady = ref.watch(aiBadgeReadyProvider).hasValue;
    final isAi =
        aiReady &&
        AiFilter.instance.isAiRow(
          track.title,
          track.mainArtist,
          track.artistIds,
          allArtists: track.artists,
        );
    final outer = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);
    final BorderRadius cardRadius = highlighted
        ? BorderRadius.circular(outer)
        : BorderRadius.vertical(
            top: Radius.circular(isFirstInGroup ? outer : 10),
            bottom: Radius.circular(isLastInGroup ? outer : 10),
          );
    final cardColor = highlighted
        ? Color.lerp(scheme.primaryContainer, scheme.surfaceContainerHigh, 0.35)!
        : (isCurrent
              ? scheme.primaryContainer.withValues(alpha: 0.35)
              : expressiveCardColor(scheme));
    final coverRadius = (outer - 6).clamp(8.0, 14.0);

    final Widget rankWidget = switch (entry.position) {
      1 => ExpressiveShapeBadge(
        size: 36,
        lobes: 12,
        depth: 0.05,
        backgroundColor: scheme.primary,
        child: Text(
          '1',
          style: theme.textTheme.labelLarge?.copyWith(
            color: scheme.onPrimary,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      2 || 3 => ExpressiveShapeBadge(
        size: 32,
        lobes: entry.position == 2 ? 8 : 6,
        depth: 0.07,
        backgroundColor: entry.position == 2
            ? scheme.secondaryContainer
            : scheme.tertiaryContainer,
        child: Text(
          '${entry.position}',
          style: theme.textTheme.labelMedium?.copyWith(
            color: entry.position == 2
                ? scheme.onSecondaryContainer
                : scheme.onTertiaryContainer,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      _ => SizedBox(
        width: 32,
        child: Center(
          child: Text(
            '${entry.position}',
            style: theme.textTheme.labelLarge?.copyWith(
              color: isCurrent ? scheme.primary : scheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    };

    return PressableScale(
      minScale: 0.985,
      onTap: () => playRemoteTracks(
        context,
        ref,
        queue,
        startIndex: index,
        kind: 'chart',
        title: chartTitle,
      ),
      child: Material(
        color: cardColor,
        borderRadius: cardRadius,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            highlighted ? 12 : 10,
            highlighted ? 12 : 9,
            4,
            highlighted ? 12 : 9,
          ),
          child: Row(
            children: [
              rankWidget,
              const SizedBox(width: 10),
              PlayingCoverBadge(
                playing: isCurrent,
                child: TrackCover(
                  url: track.coverUrl,
                  size: highlighted ? 54 : 50,
                  radius: coverRadius,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: isCurrent
                                  ? scheme.primary
                                  : (highlighted
                                        ? scheme.onPrimaryContainer
                                        : scheme.onSurface),
                              fontWeight: isCurrent || highlighted
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                            ),
                          ),
                        ),
                        if (track.explicitFlag || isAi) ...[
                          const SizedBox(width: 6),
                          TrackBadges(
                            explicit: track.explicitFlag,
                            ai: isAi,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.artists.join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: highlighted
                            ? scheme.onPrimaryContainer.withValues(alpha: 0.8)
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              RemoteTrackActions(track: track, showDownload: false),
            ],
          ),
        ),
      ),
    );
  }
}

class _CatalogStatusScaffold extends StatelessWidget {
  const _CatalogStatusScaffold({this.title = '', required this.body});

  final String title;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 64,
        backgroundColor: Theme.of(context).colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Center(
            child: ExpressiveBackButton(onPressed: () => context.pop()),
          ),
        ),
        title: title.isEmpty ? null : Text(title),
        titleTextStyle: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      body: body,
    );
  }
}

class _CatalogStateMessage extends StatelessWidget {
  const _CatalogStateMessage({
    required this.icon,
    required this.message,
    this.onRetry,
  });

  final IconData icon;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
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
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              FilledButton.tonalIcon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(l.commonRetry),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Строка удалённого трека с меню «три точки» справа и индикатором
/// текущего воспроизведения, как в коллекции.
class _RemoteTrackTile extends ConsumerWidget {
  const _RemoteTrackTile({
    required this.track,
    required this.queue,
    required this.index,
    required this.kind,
    this.title,
  });

  final SourceTrack track;
  final List<SourceTrack> queue;
  final int index;
  final String kind;
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isCurrent = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => s.current?.matchesRemote(track.ref) ?? false,
      ),
    );
    final aiReady = ref.watch(aiBadgeReadyProvider).hasValue;
    final isAi =
        aiReady &&
        AiFilter.instance.isAiRow(
          track.title,
          track.mainArtist,
          track.artistIds,
          allArtists: track.artists,
        );
    final leading = PlayingCoverBadge(
      playing: isCurrent,
      child: TrackCover(url: track.coverUrl, size: 52),
    );

    return ListTile(
      onTap: () => playRemoteTracks(
        context,
        ref,
        queue,
        startIndex: index,
        kind: kind,
        title: title,
      ),
      leading: leading,
      title: Row(
        children: [
          Flexible(
            child: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                color: isCurrent ? scheme.primary : scheme.onSurface,
                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
          if (track.explicitFlag || isAi) ...[
            const SizedBox(width: 6),
            TrackBadges(explicit: track.explicitFlag, ai: isAi),
          ],
        ],
      ),
      subtitle: Text(
        track.artists.join(', '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: RemoteTrackActions(track: track),
    );
  }
}

class _AlbumArtistsLinks extends StatelessWidget {
  const _AlbumArtistsLinks({
    required this.artists,
    required this.artistIds,
  });

  final List<String> artists;
  final List<String> artistIds;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodyMedium;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < artists.length; i++) ...[
          _artistItem(
            context,
            name: artists[i],
            id: i < artistIds.length ? artistIds[i] : null,
            scheme: scheme,
            style: style,
          ),
          if (i < artists.length - 1) Text(', ', style: style),
        ],
      ],
    );
  }

  Widget _artistItem(
    BuildContext context, {
    required String name,
    required String? id,
    required ColorScheme scheme,
    required TextStyle? style,
  }) {
    if (!isYandexNumericId(id)) {
      return Text(name, style: style);
    }
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => context.push(Routes.artistFor(id!.trim())),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Text(
          name,
          style: style?.copyWith(
            color: scheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _ArtistDetailSkeleton extends StatelessWidget {
  const _ArtistDetailSkeleton();

  @override
  Widget build(BuildContext context) {
    return SkeletonPulseScope(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          children: [
            const SkeletonCircle(size: 164, tint: true),
            const SizedBox(height: 18),
            const SkeletonLine(width: 180, height: 24, tint: true),
            const SizedBox(height: 10),
            const SkeletonLine(width: 120, height: 13),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: const [
                SkeletonBox(width: 132, height: 46, radius: 23, tint: true),
                SizedBox(width: 10),
                SkeletonBox(width: 120, height: 46, radius: 23),
              ],
            ),
            const SizedBox(height: 24),
            const Align(
              alignment: Alignment.centerLeft,
              child: SkeletonLine(width: 146, height: 18, tint: true),
            ),
            const SizedBox(height: 10),
            const SkeletonTrackList(count: 5, padding: EdgeInsets.symmetric(vertical: 6)),
          ],
        ),
      ),
    );
  }
}

class _AlbumDetailSkeleton extends StatelessWidget {
  const _AlbumDetailSkeleton();

  @override
  Widget build(BuildContext context) {
    final radius = Motion.of(context).prefs.corner.radius.clamp(16.0, 26.0);
    return SkeletonPulseScope(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          children: [
            SkeletonBox(width: 210, height: 210, radius: radius, tint: true),
            const SizedBox(height: 18),
            const SkeletonLine(width: 190, height: 22, tint: true),
            const SizedBox(height: 8),
            const SkeletonLine(width: 130, height: 14),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: const [
                SkeletonBox(width: 132, height: 44, radius: 22, tint: true),
                SizedBox(width: 10),
                SkeletonBox(width: 44, height: 44, radius: 22),
                SizedBox(width: 10),
                SkeletonBox(width: 44, height: 44, radius: 22),
              ],
            ),
            const SizedBox(height: 20),
            const SkeletonTrackList(
              count: 6,
              numbered: true,
              padding: EdgeInsets.symmetric(vertical: 6),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChartPageSkeleton extends StatelessWidget {
  const _ChartPageSkeleton();

  @override
  Widget build(BuildContext context) {
    final radius = Motion.of(context).prefs.corner.radius.clamp(16.0, 24.0);
    return SkeletonPulseScope(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: SkeletonBox(
                width: 184,
                height: 184,
                radius: radius,
                tint: true,
              ),
            ),
            const SizedBox(height: 18),
            const SkeletonLine(width: 112, height: 24, tint: true),
            const SizedBox(height: 8),
            const SkeletonLine(width: 220, height: 13),
            const SizedBox(height: 16),
            Row(
              children: const [
                Expanded(
                  child: SkeletonBox(height: 46, radius: 23, tint: true),
                ),
                SizedBox(width: 10),
                Expanded(child: SkeletonBox(height: 46, radius: 23)),
              ],
            ),
            const SizedBox(height: 18),
            const SkeletonTrackList(
              count: 7,
              numbered: true,
              padding: EdgeInsets.symmetric(vertical: 6),
            ),
          ],
        ),
      ),
    );
  }
}

class _CatalogAlbumGridSkeleton extends StatelessWidget {
  const _CatalogAlbumGridSkeleton();

  @override
  Widget build(BuildContext context) {
    final radius = Motion.of(context).prefs.corner.radius.clamp(12.0, 22.0);
    return SkeletonPulseScope(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          children: [
            for (var row = 0; row < 3; row++)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                  children: [
                    for (var col = 0; col < 2; col++) ...[
                      if (col > 0) const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AspectRatio(
                              aspectRatio: 1,
                              child: SkeletonBox(
                                height: 150,
                                radius: radius,
                                tint: row == 0 && col == 0,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const SkeletonLine(width: 118, height: 13),
                            const SizedBox(height: 5),
                            const SkeletonLine(width: 82, height: 11),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

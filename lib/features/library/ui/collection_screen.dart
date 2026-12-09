import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phoneyandex/widgets/sliver_bottom_inset.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app_providers.dart';
import '../../../core/db/daos/library_dao.dart';
import '../../../core/prefs/prefs.dart';
import '../../player/player_snapshot.dart';
import '../../../l10n/app_localizations.dart';
import '../../catalog/track_share.dart';
import '../../../router/player_launch.dart';
import '../../../router/routes.dart';
import '../../../theme/app_motion.dart';
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/expressive_skeleton.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/track_cover.dart';

/// Коллекция в стиле Material 3 Expressive: выделенная карточка «Любимое»
/// со скруглённым squircle-запуском, компактная лента треков, фигурные
/// карточки артистов и симметричная bento-сетка разделов.
class CollectionScreen extends ConsumerStatefulWidget {
  const CollectionScreen({super.key});

  @override
  ConsumerState<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends ConsumerState<CollectionScreen> {
  static bool _importing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(playlistSyncProvider.notifier).refresh());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final liked = ref.watch(collectionProvider(CollectionKind.liked));
    final playlists = ref.watch(playlistsProvider);
    final albums = ref.watch(likedAlbumsProvider);
    final files = ref.watch(collectionProvider(CollectionKind.files));
    final recent = ref.watch(collectionProvider(CollectionKind.recent));
    final disliked = ref.watch(collectionProvider(CollectionKind.disliked));
    final downloaded = ref.watch(collectionProvider(CollectionKind.downloaded));
    final artists = ref.watch(topArtistsProvider);
    final auth = ref.watch(yandexAuthStateProvider).value;
    // Разворачиваем AsyncValue один раз здесь: замыкания кнопок живут дольше
    // этого build, и `liked.value!` внутри onPlay падало экраном ошибки,
    // когда к тапу данные уже пересобрались.
    final likedRows = liked.value ?? const <CollectionRow>[];
    final artistRows = artists.value ?? const <ArtistPlaycount>[];
    final iconStyle = IconButton.styleFrom(
      backgroundColor: scheme.surfaceContainerHigh,
      foregroundColor: scheme.onSurface,
    );

    final likedLoading = liked.isLoading && !liked.hasValue;
    final artistsLoading = artists.isLoading && !artists.hasValue;
    final likedCount = liked.hasValue ? likedRows.length : null;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              primary: false,
              floating: true,
              toolbarHeight: 64,
              backgroundColor: scheme.surface,
              surfaceTintColor: Colors.transparent,
              title: Text(l.collectionTitle),
              titleTextStyle: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              actions: [
                IconButton.filledTonal(
                  tooltip: l.navSearch,
                  style: iconStyle,
                  icon: const Icon(Icons.search_rounded),
                  onPressed: () => context.push(Routes.search),
                ),
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  tooltip: l.collectionSort,
                  style: iconStyle,
                  icon: const Icon(Icons.swap_vert_rounded),
                  onPressed: () => showSortSheet(context, ref),
                ),
                if (auth?.isReady ?? false) ...[
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: l.collectionImportPlaylists,
                    style: iconStyle,
                    icon: const Icon(Icons.cloud_download_outlined),
                    onPressed: () => _importEverything(context),
                  ),
                ],
                const SizedBox(width: 12),
              ],
            ),
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 6),
                RiseIn(
                  delay: const Duration(milliseconds: 30),
                  offset: 16,
                  child: _LikedHeroCard(
                    title: l.collectionLiked,
                    count: likedCount,
                    loading: likedLoading,
                    icon: Icons.favorite_rounded,
                    covers: likedRows,
                    onTap: () => context.push(Routes.collectionLiked),
                    onPlay: likedRows.isEmpty
                        ? null
                        : () => _playAll(
                            likedRows,
                            CollectionKind.liked,
                            title: l.collectionLiked,
                          ),
                  ),
                ),
                if (likedLoading)
                  const _RecentCarouselSkeleton()
                else
                  RiseIn(
                    delay: const Duration(milliseconds: 70),
                    offset: 16,
                    child: _RecentCarousel(rows: likedRows),
                  ),
                if (artistsLoading) ...[
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SectionHeader(title: l.collectionArtists),
                  ),
                  const SizedBox(height: 8),
                  const _ArtistStripSkeleton(),
                ] else if (artistRows.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SectionHeader(title: l.collectionArtists),
                  ),
                  const SizedBox(height: 8),
                  RiseIn(
                    delay: const Duration(milliseconds: 100),
                    offset: 16,
                    child: _ArtistStrip(artists: artistRows),
                  ),
                ],
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SectionHeader(title: l.collectionAlsoIn),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: RiseIn(
                    delay: const Duration(milliseconds: 130),
                    offset: 16,
                    child: _AlsoInGrid(
                      playlists: playlists.hasValue || albums.hasValue
                          ? (playlists.value?.length ?? 0) +
                                (albums.value?.length ?? 0)
                          : null,
                      files: files.value?.length,
                      recent: recent.value?.length,
                      disliked: disliked.value?.length,
                      downloaded: downloaded.value?.length,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SliverBottomInset(),
        ],
      ),
      ),
    );
  }

  Future<void> _importEverything(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final services = ref.read(appServicesProvider);
    final source = ref.read(yandexSourceProvider);
    if (_importing) return;
    _importing = true;
    // Импорт тысячи лайков идёт десятки секунд. Без этого сообщения кнопка
    // выглядела нерабочей.
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l.collectionImporting),
          duration: const Duration(minutes: 5),
        ),
      );

    try {
      final likes = await importYandexLikes(source: source, db: services.db);
      await importYandexDislikes(source: source, db: services.db);
      final lists = await importYandexPlaylists(
        source: source,
        db: services.db,
      );
      await importYandexLikedAlbums(source: source, db: services.db);
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      ref.invalidate(collectionProvider);
      ref.invalidate(playlistsProvider);
      ref.invalidate(likedAlbumsProvider);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${l.collectionImportedLikes(likes)} · '
            '${l.collectionImportedPlaylists(lists)}',
          ),
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(content: Text(l.collectionImportFailed('$error'))),
      );
    } finally {
      _importing = false;
    }
  }

  Future<void> _playAll(
    List<CollectionRow> rows,
    CollectionKind kind, {
    required String title,
  }) async {
    final controller = ref.read(playbackControllerProvider);
    final shuffled = controller.snapshot.shuffle == PlaybackShuffle.shuffled;
    await controller.playQueue(
      [for (final row in rows) row.localTrackId],
      startIndex: shuffled ? shuffleStartIndex(rows.length) : 0,
      sourceHint: {'kind': kind.name, 'title': title},
    );
  }
}

class _SquirclePlay extends StatelessWidget {
  const _SquirclePlay({
    required this.size,
    required this.radius,
    required this.tooltip,
    required this.onTap,
  });

  final double size;
  final double radius;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: PressableScale(
        minScale: 0.9,
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: Icon(
            Icons.play_arrow_rounded,
            color: scheme.onPrimary,
            size: size * 0.56,
          ),
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.onTap});

  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (onTap != null)
          IconButton(
            onPressed: onTap,
            icon: const Icon(Icons.chevron_right_rounded),
            color: theme.colorScheme.onSurfaceVariant,
          ),
      ],
    );
  }
}

/// Карточка-герой «Любимого»: тональный градиент M3 Expressive, мозаика 2×2
/// со значком сердечка и squircle-кнопка запуска.
class _LikedHeroCard extends StatelessWidget {
  const _LikedHeroCard({
    required this.title,
    required this.count,
    required this.icon,
    required this.covers,
    required this.onTap,
    this.loading = false,
    this.onPlay,
  });

  final String title;
  final int? count;
  final bool loading;
  final IconData icon;
  final List<CollectionRow> covers;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = AppLocalizations.of(context);
    final urls = covers
        .map((row) => row.coverPath ?? row.coverUrl)
        .whereType<String>()
        .take(4)
        .toList();
    final outer = Motion.of(context).prefs.corner.radius;
    final mosaicRadius = (outer * 0.65).clamp(8.0, 18.0);
    final playRadius = (outer * 0.8).clamp(10.0, 20.0);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: PressableScale(
        minScale: 0.97,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(outer),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  scheme.primary.withValues(alpha: 0.20),
                  scheme.surfaceContainerHigh,
                ),
                Color.alphaBlend(
                  scheme.tertiary.withValues(alpha: 0.10),
                  expressiveCardColor(scheme),
                ),
              ],
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 82,
                height: 82,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 82,
                      height: 82,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(mosaicRadius),
                      ),
                      child: urls.isEmpty
                          ? (loading
                                ? SkeletonPulseScope(
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        SkeletonBox(
                                          width: 82,
                                          height: 82,
                                          radius: mosaicRadius,
                                          tint: true,
                                        ),
                                        Icon(
                                          icon,
                                          size: 32,
                                          color: scheme.primary.withValues(
                                            alpha: 0.45,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          scheme.primary.withValues(
                                            alpha: 0.85,
                                          ),
                                          scheme.tertiary.withValues(
                                            alpha: 0.6,
                                          ),
                                        ],
                                      ),
                                    ),
                                    child: Icon(
                                      icon,
                                      size: 38,
                                      color: scheme.onPrimary,
                                    ),
                                  ))
                          : _BigCoverMosaic(covers: urls),
                    ),
                    if (urls.isNotEmpty)
                      Positioned(
                        right: -4,
                        bottom: -4,
                        child: ExpressiveShapeBadge(
                          size: 28,
                          lobes: 9,
                          depth: 0.08,
                          backgroundColor: scheme.primary,
                          child: Icon(icon, size: 15, color: scheme.onPrimary),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (loading && count == null) ...[
                      const SizedBox(height: 6),
                      const SkeletonPulseScope(
                        child: SkeletonBox(
                          width: 96,
                          height: 24,
                          radius: 100,
                          tint: true,
                        ),
                      ),
                    ] else if (count != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surface.withValues(alpha: 0.56),
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          l.commonTrackCount(count!),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onPlay != null) ...[
                const SizedBox(width: 8),
                _SquirclePlay(
                  size: 52,
                  radius: playRadius,
                  tooltip: l.commonPlay,
                  onTap: onPlay!,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Мозаика 2×2 из обложек раздела, как обложка «Мне нравится» в Яндексе.
class _BigCoverMosaic extends StatelessWidget {
  const _BigCoverMosaic({required this.covers});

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

/// Горизонтальная лента недавних треков из «Любимого» в компактных карточках.
class _RecentCarousel extends StatelessWidget {
  const _RecentCarousel({required this.rows});

  final List<CollectionRow> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final shown = rows.take(12).toList();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = (Motion.of(context).prefs.corner.radius * 0.85).clamp(
      10.0,
      22.0,
    );
    final coverRadius = (outer * 0.6).clamp(6.0, 14.0);
    final textHeight = MediaQuery.textScalerOf(context).scale(42).ceilToDouble();
    final stripHeight = 12 + 6 + 100 + 6 + textHeight + 6 + 4;

    return SizedBox(
      height: stripHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        itemCount: shown.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final row = shown[index];
          return SizedBox(
            width: 112,
            child: PressableScale(
              minScale: 0.94,
              onTap: () => _play(context, index, rows),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: expressiveCardColor(scheme),
                  borderRadius: BorderRadius.circular(outer),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TrackCover(
                      url: row.coverPath ?? row.coverUrl,
                      size: 100,
                      radius: coverRadius,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      row.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      row.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _play(
    BuildContext context,
    int startIndex,
    List<CollectionRow> rows,
  ) {
    final router = GoRouter.maybeOf(context);
    final ref = ProviderScope.containerOf(context);
    // В ленте показаны первые 12 карточек, но в очередь отправляем всё
    // «Любимое»: иначе при включённом перемешивании крутятся только последние
    // 12 добавленных треков и после них воспроизведение обрывается.
    ref
        .read(playbackControllerProvider)
        .playQueue(
          [for (final item in rows) item.localTrackId],
          startIndex: startIndex,
          sourceHint: {
            'kind': CollectionKind.liked.name,
            'title': AppLocalizations.of(context).collectionLiked,
          },
        );
    if (router != null) openPlayerAfterPlay(router);
  }
}

class _RecentCarouselSkeleton extends StatelessWidget {
  const _RecentCarouselSkeleton();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outer = (Motion.of(context).prefs.corner.radius * 0.85).clamp(
      10.0,
      22.0,
    );
    final coverRadius = (outer * 0.6).clamp(6.0, 14.0);
    final textHeight = MediaQuery.textScalerOf(context).scale(42).ceilToDouble();
    final stripHeight = 12 + 6 + 100 + 6 + textHeight + 6 + 4;

    return SkeletonPulseScope(
      child: SizedBox(
        height: stripHeight,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          itemCount: 4,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (_, index) => Container(
            width: 112,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: expressiveCardColor(scheme),
              borderRadius: BorderRadius.circular(outer),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(
                  width: 100,
                  height: 100,
                  radius: coverRadius,
                  tint: index == 0,
                ),
                const SizedBox(height: 6),
                const SkeletonLine(width: 84, height: 13),
                const SizedBox(height: 5),
                const SkeletonLine(width: 62, height: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ArtistStripSkeleton extends StatelessWidget {
  const _ArtistStripSkeleton();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outer = (Motion.of(context).prefs.corner.radius * 0.9).clamp(
      10.0,
      24.0,
    );
    final stripHeight = ExpressiveArtistCard.preferredHeight(
      context,
      avatarSize: 80,
      hasSubtitle: true,
    );
    return SkeletonPulseScope(
      child: SizedBox(
        height: stripHeight,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: 4,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (_, index) => Container(
            width: 112,
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
            decoration: BoxDecoration(
              color: expressiveCardColor(scheme),
              borderRadius: BorderRadius.circular(outer),
            ),
            child: Column(
              children: [
                SkeletonCircle(size: 80, tint: index == 0),
                const SizedBox(height: 8),
                const SkeletonLine(width: 72, height: 12),
                const SizedBox(height: 5),
                const SkeletonLine(width: 48, height: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ArtistStrip extends StatelessWidget {
  const _ArtistStrip({required this.artists});

  final List<ArtistPlaycount> artists;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final hasSubtitle = artists.any(
      (a) => ExpressiveArtistCard.formatSubtitle(
        l,
        a,
        showZeroPlays: true,
      ) != null,
    );
    final stripHeight = ExpressiveArtistCard.preferredHeight(
      context,
      avatarSize: 80,
      hasSubtitle: hasSubtitle,
    );

    return SizedBox(
      height: stripHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: artists.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final artist = artists[index];
          final canOpen = isYandexNumericId(artist.remoteId);
          return ExpressiveArtistCard(
            name: artist.name,
            index: index,
            width: 112,
            avatarSize: 80,
            coverUrl: artist.coverUrl,
            subtitle: ExpressiveArtistCard.formatSubtitle(
              l,
              artist,
              showZeroPlays: true,
            ),
            onTap: canOpen
                ? () => context.push(Routes.artistFor(artist.remoteId))
                : null,
          );
        },
      ),
    );
  }
}

/// Симметричная bento-сетка разделов коллекции: широкая шапка «Плейлисты»
/// сверху и ровная сетка 2×2 без висящей пятой карточки внизу.
class _AlsoInGrid extends StatelessWidget {
  const _AlsoInGrid({
    required this.playlists,
    required this.files,
    required this.recent,
    required this.disliked,
    required this.downloaded,
  });

  final int? playlists;
  final int? files;
  final int? recent;
  final int? disliked;
  final int? downloaded;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final subTiles = [
      (
        title: l.collectionRecent,
        count: recent,
        icon: Icons.history_rounded,
        route: Routes.collectionRecent,
        lobes: 8,
        depth: 0.08,
        badgeBg: scheme.secondaryContainer,
        badgeFg: scheme.onSecondaryContainer,
      ),
      (
        title: l.collectionDownloaded,
        count: downloaded,
        icon: Icons.offline_pin_rounded,
        route: Routes.collectionDownloaded,
        lobes: 12,
        depth: 0.05,
        badgeBg: scheme.primaryContainer,
        badgeFg: scheme.onPrimaryContainer,
      ),
      (
        title: l.collectionFiles,
        count: files,
        icon: Icons.folder_rounded,
        route: Routes.collectionFiles,
        lobes: 4,
        depth: 0.16,
        badgeBg: scheme.tertiaryContainer,
        badgeFg: scheme.onTertiaryContainer,
      ),
      (
        title: l.collectionDisliked,
        count: disliked,
        icon: Icons.thumb_down_alt_rounded,
        route: Routes.collectionDisliked,
        lobes: 6,
        depth: 0.10,
        badgeBg: scheme.surfaceContainerHighest,
        badgeFg: scheme.onSurfaceVariant,
      ),
    ];

    final cardHeight = (104.0 + (MediaQuery.textScalerOf(context).scale(22) - 22))
        .clamp(104.0, 148.0)
        .toDouble();

    return Column(
      children: [
        _FeaturedCategoryBanner(
          title: l.collectionPlaylists,
          count: playlists,
          icon: Icons.queue_music_rounded,
          onTap: () => context.push(Routes.collectionPlaylists),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = (constraints.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final tile in subTiles)
                  SizedBox(
                    width: width,
                    height: cardHeight,
                    child: _BentoTile(
                      title: tile.title,
                      count: tile.count,
                      icon: tile.icon,
                      lobes: tile.lobes,
                      depth: tile.depth,
                      badgeBg: tile.badgeBg,
                      badgeFg: tile.badgeFg,
                      onTap: () => context.push(tile.route),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _FeaturedCategoryBanner extends StatelessWidget {
  const _FeaturedCategoryBanner({
    required this.title,
    required this.count,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final int? count;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = Motion.of(context).prefs.corner.radius;

    return PressableScale(
      minScale: 0.97,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.14),
            expressiveCardColor(scheme),
          ),
          borderRadius: BorderRadius.circular(outer),
        ),
        child: Row(
          children: [
            ExpressiveShapeBadge(
              size: 44,
              lobes: 9,
              depth: 0.08,
              backgroundColor: scheme.primaryContainer,
              child: Icon(icon, size: 22, color: scheme.onPrimaryContainer),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (count != null) ...[
              _CountPill(count: count!),
              const SizedBox(width: 6),
            ],
            Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _BentoTile extends StatelessWidget {
  const _BentoTile({
    required this.title,
    required this.count,
    required this.icon,
    required this.lobes,
    required this.depth,
    required this.badgeBg,
    required this.badgeFg,
    required this.onTap,
  });

  final String title;
  final int? count;
  final IconData icon;
  final int lobes;
  final double depth;
  final Color badgeBg;
  final Color badgeFg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = (Motion.of(context).prefs.corner.radius * 0.9).clamp(
      10.0,
      24.0,
    );

    return PressableScale(
      minScale: 0.95,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: expressiveCardColor(scheme),
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ExpressiveShapeBadge(
                  size: 38,
                  lobes: lobes,
                  depth: depth,
                  backgroundColor: badgeBg,
                  child: Icon(icon, size: 20, color: badgeFg),
                ),
                const Spacer(),
                if (count != null) _CountPill(count: count!),
              ],
            ),
            const Spacer(),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Text(
        '$count',
        style: theme.textTheme.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Лист сортировки — один на все разделы, значение живёт в [Prefs].
Future<void> showSortSheet(BuildContext context, WidgetRef ref) {
  final l = AppLocalizations.of(context);
  final current = ref.read(prefsProvider).collectionSort;

  String label(CollectionSort sort) => switch (sort) {
    CollectionSort.added => l.sortAdded,
    CollectionSort.title => l.sortTitle,
    CollectionSort.artist => l.sortArtist,
    CollectionSort.duration => l.sortDuration,
  };

  IconData iconFor(CollectionSort sort) => switch (sort) {
    CollectionSort.added => Icons.schedule_rounded,
    CollectionSort.title => Icons.sort_by_alpha_rounded,
    CollectionSort.artist => Icons.person_outline_rounded,
    CollectionSort.duration => Icons.timer_outlined,
  };

  return showModalBottomSheet<void>(
    useRootNavigator: true,
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    // В AMOLED-теме лист по умолчанию почти чёрный и сливался с затемнённым
    // фоном — выглядел выключенным. Берём поднятую поверхность.
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
    builder: (sheetContext) {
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
                      lobes: 8,
                      depth: 0.08,
                      spin: false,
                      backgroundColor: scheme.primaryContainer,
                      child: Icon(
                        Icons.swap_vert_rounded,
                        size: 20,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        l.collectionSort,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              for (var i = 0; i < CollectionSort.values.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                Builder(
                  builder: (context) {
                    final sort = CollectionSort.values[i];
                    final selected = sort == current;
                    return PressableScale(
                      minScale: 0.98,
                      onTap: () {
                        ref.read(prefsProvider.notifier).setCollectionSort(sort);
                        ref.invalidate(collectionProvider);
                        Navigator.of(sheetContext).pop();
                      },
                      child: AnimatedContainer(
                        duration: Motion.of(context).micro(180),
                        curve: Curves.easeOutCubic,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? scheme.primaryContainer.withValues(alpha: 0.72)
                              : expressiveSheetCardColor(scheme),
                          borderRadius: BorderRadius.circular(outer),
                          border: selected
                              ? Border.all(
                                  color: scheme.primary.withValues(alpha: 0.45),
                                )
                              : null,
                        ),
                        child: Row(
                          children: [
                            ExpressiveShapeBadge(
                              size: 36,
                              lobes: selected ? 9 : 8,
                              depth: 0.07,
                              spin: false,
                              backgroundColor: selected
                                  ? scheme.primary
                                  : scheme.surfaceContainerHigh,
                              child: Icon(
                                iconFor(sort),
                                size: 18,
                                color: selected
                                    ? scheme.onPrimary
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                label(sort),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: selected
                                      ? scheme.onPrimaryContainer
                                      : scheme.onSurface,
                                ),
                              ),
                            ),
                            Icon(
                              selected
                                  ? Icons.check_circle_rounded
                                  : Icons.circle_outlined,
                              size: 20,
                              color: selected
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant.withValues(
                                      alpha: 0.55,
                                    ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

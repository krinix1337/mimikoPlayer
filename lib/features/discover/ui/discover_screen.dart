import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:phoneyandex/widgets/sliver_bottom_inset.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app_providers.dart';
import '../../../core/db/daos/library_dao.dart';
import '../../../core/sources/source_dto.dart';
import '../../../l10n/app_localizations.dart';
import '../../../router/player_launch.dart';
import '../../../router/routes.dart';
import '../../../sources/yandex/yandex_source.dart';
import '../../../sources/yandex/yandex_station.dart';
import '../../../theme/app_motion.dart';
import '../../../wave_providers.dart';
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/expressive_loader.dart';
import '../../../widgets/expressive_skeleton.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/remote_track_actions.dart';
import '../../../widgets/track_cover.dart';
import '../../../widgets/track_tile.dart';

/// «Что послушать» — обзорный раздел в стиле Material 3 Expressive:
/// выделенный чарт, карточки релизов, двухрядная лента станций и артисты.
class DiscoverScreen extends ConsumerWidget {
  const DiscoverScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final chart = ref.watch(chartProvider);
    final releases = ref.watch(newReleasesProvider);
    final stations = ref.watch(waveStationsProvider);
    final artists = ref.watch(topArtistsProvider);

    final hasAnyData =
        (chart.value?.isNotEmpty ?? false) ||
        (releases.value?.isNotEmpty ?? false) ||
        (stations.value?.isNotEmpty ?? false) ||
        (artists.value?.isNotEmpty ?? false);
    final anyLoading =
        chart.isLoading ||
        releases.isLoading ||
        stations.isLoading ||
        artists.isLoading;
    final anyError =
        chart.hasError ||
        releases.hasError ||
        stations.hasError ||
        artists.hasError;

    void refreshAll() {
      ref.invalidate(chartProvider);
      ref.invalidate(newReleasesProvider);
      ref.invalidate(waveStationsProvider);
      ref.invalidate(topArtistsProvider);
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () async => refreshAll(),
          child: CustomScrollView(
            slivers: [
              SliverAppBar(
                primary: false,
                floating: true,
                toolbarHeight: 64,
                backgroundColor: scheme.surface,
                surfaceTintColor: Colors.transparent,
                title: Text(l.discoverTitle),
                titleTextStyle: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                actions: [
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: IconButton.filledTonal(
                      tooltip: l.navSearch,
                      style: IconButton.styleFrom(
                        backgroundColor: scheme.surfaceContainerHigh,
                        foregroundColor: scheme.onSurface,
                      ),
                      icon: const Icon(Icons.search_rounded),
                      onPressed: () => context.push(Routes.search),
                    ),
                  ),
                ],
              ),
            if (!hasAnyData && (anyError || !anyLoading))
              SliverFillRemaining(
                hasScrollBody: false,
                child: _DiscoverEmptyState(
                  failed: anyError,
                  onRetry: refreshAll,
                ),
              )
            else
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    RiseIn(
                      delay: Duration(milliseconds: 30),
                      offset: 16,
                      child: _ChartSection(),
                    ),
                    RiseIn(
                      delay: Duration(milliseconds: 70),
                      offset: 16,
                      child: _NewReleasesSection(),
                    ),
                    RiseIn(
                      delay: Duration(milliseconds: 110),
                      offset: 16,
                      child: _StationsSection(),
                    ),
                    RiseIn(
                      delay: Duration(milliseconds: 150),
                      offset: 16,
                      child: _ArtistsSection(),
                    ),
                  ],
                ),
              ),
            const SliverBottomInset(),
          ],
        ),
      ),
      ),
    );
  }
}

class _DiscoverEmptyState extends StatelessWidget {
  const _DiscoverEmptyState({required this.failed, required this.onRetry});

  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = Motion.of(context).prefs.corner.radius;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          decoration: BoxDecoration(
            color: expressiveCardColor(scheme),
            borderRadius: BorderRadius.circular(outer),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExpressiveShapeBadge(
                size: 64,
                lobes: 9,
                depth: 0.08,
                backgroundColor: scheme.secondaryContainer,
                child: Icon(
                  failed
                      ? Icons.cloud_off_rounded
                      : Icons.travel_explore_rounded,
                  size: 30,
                  color: scheme.onSecondaryContainer,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                failed ? l.searchFailed : l.searchNoResults,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(l.commonRetry),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChartSection extends ConsumerWidget {
  const _ChartSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final chart = ref.watch(chartProvider);
    final entries = chart.value ?? const <ChartEntry>[];
    if (entries.isEmpty) {
      return chart.isLoading ? const _ChartSkeleton() : const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = Motion.of(context).prefs.corner.radius;
    final inner = (outer * 0.35).clamp(4.0, 8.0);
    final current = ref.watch(
      playerSnapshotProviderValue.select((s) => s.current),
    );
    final top = entries.take(5).toList();
    final tracks = [for (final entry in entries) entry.track];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          title: l.discoverChart,
          action: l.discoverAll,
          onAction: () => context.push(Routes.chart),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              for (var i = 0; i < top.length; i++) ...[
                if (i > 0) const SizedBox(height: 3),
                _ChartTrackCard(
                  entry: top[i],
                  isTopOne: i == 0,
                  isLast: i == top.length - 1,
                  isCurrent: current?.matchesRemote(top[i].track.ref) ?? false,
                  outerRadius: outer,
                  innerRadius: inner,
                  onTap: () => _play(context, ref, tracks, i, 'chart'),
                ),
              ],
            ],
          ),
        ),
        if (top.length < 5 && chart.isLoading)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: LinearProgressIndicator(
              color: scheme.primary,
              backgroundColor: scheme.surfaceContainerHigh,
            ),
          ),
      ],
    );
  }
}

class _ChartTrackCard extends StatelessWidget {
  const _ChartTrackCard({
    required this.entry,
    required this.isTopOne,
    required this.isLast,
    required this.isCurrent,
    required this.outerRadius,
    required this.innerRadius,
    required this.onTap,
  });

  final ChartEntry entry;
  final bool isTopOne;
  final bool isLast;
  final bool isCurrent;
  final double outerRadius;
  final double innerRadius;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final borderRadius = BorderRadius.vertical(
      top: Radius.circular(isTopOne ? outerRadius : innerRadius),
      bottom: Radius.circular(isLast ? outerRadius : innerRadius),
    );
    final baseCard = expressiveCardColor(scheme);
    final background = isCurrent
        ? Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.20),
            baseCard,
          )
        : isTopOne
        ? Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.12),
            scheme.surfaceContainerHigh,
          )
        : baseCard;
    final coverSize = isTopOne ? 54.0 : 46.0;
    final coverRadius = (outerRadius * 0.5).clamp(6.0, 12.0);

    return Container(
      decoration: BoxDecoration(color: background, borderRadius: borderRadius),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              12,
              isTopOne ? 12 : 9,
              4,
              isTopOne ? 12 : 9,
            ),
            child: Row(
              children: [
                if (isTopOne)
                  ExpressiveShapeBadge(
                    size: 28,
                    lobes: 9,
                    depth: 0.09,
                    backgroundColor: isCurrent
                        ? scheme.primary
                        : scheme.primaryContainer,
                    child: Text(
                      '${entry.position}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: isCurrent
                            ? scheme.onPrimary
                            : scheme.onPrimaryContainer,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  )
                else
                  SizedBox(
                    width: 28,
                    child: Text(
                      '${entry.position}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: isCurrent
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                const SizedBox(width: 10),
                PlayingCoverBadge(
                  playing: isCurrent,
                  child: TrackCover(
                    url: entry.track.coverUrl,
                    size: coverSize,
                    radius: coverRadius,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: isCurrent ? scheme.primary : scheme.onSurface,
                          fontWeight: isCurrent || isTopOne
                              ? FontWeight.w700
                              : FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        entry.track.artists.join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                // В чартах нет ручной загрузки: только воспроизведение и меню.
                RemoteTrackActions(track: entry.track, showDownload: false),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChartSkeleton extends StatelessWidget {
  const _ChartSkeleton();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final outer = Motion.of(context).prefs.corner.radius;
    final inner = (outer * 0.35).clamp(4.0, 8.0);
    return SkeletonPulseScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(title: l.discoverChart),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                for (var i = 0; i < 5; i++) ...[
                  if (i > 0) const SizedBox(height: 3),
                  Container(
                    height: i == 0 ? 78 : 64,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: expressiveCardColor(
                        Theme.of(context).colorScheme,
                      ),
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(i == 0 ? outer : inner),
                        bottom: Radius.circular(i == 4 ? outer : inner),
                      ),
                    ),
                    child: Row(
                      children: [
                        const SkeletonLine(width: 14, height: 12),
                        const SizedBox(width: 10),
                        SkeletonBox(
                          width: i == 0 ? 54 : 46,
                          height: i == 0 ? 54 : 46,
                          radius: (outer * 0.45).clamp(6.0, 12.0),
                          tint: i == 0,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SkeletonLine(
                                width: i.isEven ? 156 : 128,
                                height: i == 0 ? 15 : 13,
                                tint: i == 0,
                              ),
                              const SizedBox(height: 6),
                              const SkeletonLine(width: 92, height: 11),
                            ],
                          ),
                        ),
                        const SkeletonBox(width: 24, height: 24, radius: 12),
                      ],
                    ),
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

class _NewReleasesSection extends ConsumerWidget {
  const _NewReleasesSection();

  static const _cardWidth = 152.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final releases = ref.watch(newReleasesProvider);
    final albums = releases.value ?? const <AlbumBrief>[];
    // Пока грузится, держим место и показываем скелет: иначе секция
    // появляется позже экрана и сдвигает уже показанные карточки.
    if (albums.isEmpty) {
      return releases.isLoading
          ? const _NewReleasesSkeleton()
          : const SizedBox.shrink();
    }

    final cardHeight = ExpressiveAlbumCard.preferredHeight(context, _cardWidth);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          title: l.discoverNewReleases,
          action: l.discoverAll,
          onAction: () => context.push(Routes.newReleases),
        ),
        SizedBox(
          height: cardHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: albums.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final album = albums[index];
              return SizedBox(
                width: _cardWidth,
                child: ExpressiveAlbumCard(
                  album: album,
                  coverSize: _cardWidth - 16,
                  onTap: () => context.push(Routes.albumFor(album.remoteId)),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _NewReleasesSkeleton extends StatelessWidget {
  const _NewReleasesSkeleton();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final outer = Motion.of(context).prefs.corner.radius;
    const cardWidth = _NewReleasesSection._cardWidth;
    final cardHeight = ExpressiveAlbumCard.preferredHeight(context, cardWidth);
    final innerRadius = (outer * 0.68).clamp(8.0, 16.0);
    return SkeletonPulseScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(title: l.discoverNewReleases),
          SizedBox(
            height: cardHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: 3,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) => Container(
                width: cardWidth,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: expressiveCardColor(Theme.of(context).colorScheme),
                  borderRadius: BorderRadius.circular(outer),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(
                      width: cardWidth - 16,
                      height: cardWidth - 16,
                      radius: innerRadius,
                      tint: index == 0,
                    ),
                    const SizedBox(height: 8),
                    const SkeletonLine(width: 108, height: 13),
                    const SizedBox(height: 5),
                    const SkeletonLine(width: 78, height: 10),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StationsSection extends ConsumerStatefulWidget {
  const _StationsSection();

  @override
  ConsumerState<_StationsSection> createState() => _StationsSectionState();
}

class _StationsSectionState extends ConsumerState<_StationsSection> {
  String? _launchingId;

  Future<void> _launch(WaveStation station) async {
    if (_launchingId != null) return;
    setState(() => _launchingId = station.id);
    try {
      await _startStation(context, ref, station.id);
    } finally {
      if (mounted) setState(() => _launchingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final stationsAsync = ref.watch(waveStationsProvider);
    final stations = stationsAsync.value ?? const <WaveStation>[];
    if (stations.isEmpty) {
      return stationsAsync.isLoading
          ? const _StationsSkeleton()
          : const SizedBox.shrink();
    }

    final tileHeight = (58.0 + (MediaQuery.textScalerOf(context).scale(16) - 16))
        .clamp(58.0, 82.0)
        .toDouble();
    final columns = (stations.length / 2).ceil();
    final stripHeight = stations.length <= 1 ? tileHeight : tileHeight * 2 + 10;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(title: l.discoverStations),
        SizedBox(
          height: stripHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: columns,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, colIndex) {
              final firstIndex = colIndex * 2;
              final secondIndex = firstIndex + 1;
              return SizedBox(
                width: 196,
                child: Column(
                  children: [
                    SizedBox(
                      height: tileHeight,
                      child: _StationTile(
                        station: stations[firstIndex],
                        colorIndex: firstIndex,
                        loading: _launchingId == stations[firstIndex].id,
                        onTap: () => _launch(stations[firstIndex]),
                      ),
                    ),
                    if (secondIndex < stations.length) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        height: tileHeight,
                        child: _StationTile(
                          station: stations[secondIndex],
                          colorIndex: secondIndex,
                          loading: _launchingId == stations[secondIndex].id,
                          onTap: () => _launch(stations[secondIndex]),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _StationTile extends StatelessWidget {
  const _StationTile({
    required this.station,
    required this.colorIndex,
    required this.loading,
    required this.onTap,
  });

  final WaveStation station;
  final int colorIndex;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = (Motion.of(context).prefs.corner.radius * 0.85).clamp(
      10.0,
      24.0,
    );
    final shape = kExpressiveShapes[colorIndex % kExpressiveShapes.length];
    final baseCard = expressiveCardColor(scheme);
    final palette = [
      (
        bg: Color.alphaBlend(
          scheme.primary.withValues(alpha: 0.16),
          baseCard,
        ),
        badge: scheme.primaryContainer,
        fg: scheme.onPrimaryContainer,
      ),
      (
        bg: Color.alphaBlend(
          scheme.secondary.withValues(alpha: 0.16),
          baseCard,
        ),
        badge: scheme.secondaryContainer,
        fg: scheme.onSecondaryContainer,
      ),
      (
        bg: Color.alphaBlend(
          scheme.tertiary.withValues(alpha: 0.14),
          baseCard,
        ),
        badge: scheme.tertiaryContainer,
        fg: scheme.onTertiaryContainer,
      ),
      (
        bg: scheme.surfaceContainerHigh,
        badge: scheme.surfaceContainerHighest,
        fg: scheme.onSurface,
      ),
    ];
    final tone = palette[colorIndex % palette.length];

    return PressableScale(
      minScale: 0.94,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: tone.bg,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Row(
          children: [
            ExpressiveShapeBadge(
              size: 38,
              lobes: shape.$1,
              depth: shape.$2,
              backgroundColor: tone.badge,
              clipChild: true,
              child: loading
                  ? ExpressiveLoader(size: 18, color: tone.fg)
                  : _StationBadgeIcon(
                      stationId: station.id,
                      iconUrl: normalizeStationIconUrl(station.iconUrl),
                      foreground: tone.fg,
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                station.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StationBadgeIcon extends StatelessWidget {
  const _StationBadgeIcon({
    required this.stationId,
    required this.iconUrl,
    required this.foreground,
  });

  final String stationId;
  final String? iconUrl;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      _stationFallbackIcon(stationId),
      size: 20,
      color: foreground,
    );
    final url = iconUrl;
    if (url == null || url.isEmpty) return fallback;
    return CachedNetworkImage(
      imageUrl: url,
      width: 38,
      height: 38,
      fit: BoxFit.cover,
      memCacheWidth: 114,
      fadeInDuration: const Duration(milliseconds: 160),
      placeholder: (_, _) => fallback,
      errorWidget: (_, _, _) => fallback,
    );
  }

  static IconData _stationFallbackIcon(String id) {
    final key = id.toLowerCase();
    if (id == WaveStationIds.coolMusic) return Icons.local_fire_department_rounded;
    if (key.contains('rap') || key.contains('hip')) {
      return Icons.mic_external_on_rounded;
    }
    if (key.contains('rock') || key.contains('metal') || key.contains('punk')) {
      return Icons.electric_bolt_rounded;
    }
    if (key.contains('pop')) return Icons.music_note_rounded;
    if (key.contains('sleep') || key.contains('chill') || key.contains('calm')) {
      return Icons.nights_stay_rounded;
    }
    if (key.contains('sport') || key.contains('work') || key.contains('run')) {
      return Icons.directions_run_rounded;
    }
    if (key.contains('focus') || key.contains('study')) {
      return Icons.headphones_rounded;
    }
    if (key.contains('car') || key.contains('road') || key.contains('drive')) {
      return Icons.directions_car_rounded;
    }
    if (key.contains('mood') || key.contains('happy') || key.contains('party')) {
      return Icons.auto_awesome_rounded;
    }
    return Icons.graphic_eq_rounded;
  }
}

class _ArtistsSection extends ConsumerWidget {
  const _ArtistsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final top = ref.watch(topArtistsProvider);
    final artists = top.value ?? const <ArtistPlaycount>[];
    if (artists.isEmpty) {
      return top.isLoading ? const _ArtistsSkeleton() : const SizedBox.shrink();
    }

    final hasSubtitle = artists.any(
      (a) => ExpressiveArtistCard.formatSubtitle(l, a) != null,
    );
    final stripHeight = ExpressiveArtistCard.preferredHeight(
      context,
      avatarSize: 84,
      hasSubtitle: hasSubtitle,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(title: l.discoverArtists),
        SizedBox(
          height: stripHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: artists.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final artist = artists[index];
              return ExpressiveArtistCard(
                name: artist.name,
                index: index,
                coverUrl: artist.coverUrl,
                subtitle: ExpressiveArtistCard.formatSubtitle(l, artist),
                onTap: artist.remoteId.isEmpty
                    ? null
                    : () => context.push(Routes.artistFor(artist.remoteId)),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Все новинки сеткой по три в ряд — сюда ведёт «Все» из обзора.
class NewReleasesScreen extends ConsumerWidget {
  const NewReleasesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final albums = ref.watch(newReleasesPageProvider);

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            leadingWidth: 64,
            backgroundColor: scheme.surface,
            surfaceTintColor: Colors.transparent,
            leading: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Center(
                child: ExpressiveBackButton(onPressed: () => context.pop()),
              ),
            ),
            title: Text(l.discoverNewReleases),
            titleTextStyle: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          albums.when(
            loading: () => const _NewReleasesGridSkeleton(),
            error: (error, _) => SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: Text(l.dbError('$error'))),
            ),
            data: (list) => SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 10.0;
                  final itemWidth =
                      (constraints.crossAxisExtent - spacing * 2) / 3;
                  final extent = ExpressiveAlbumCard.preferredHeight(
                    context,
                    itemWidth,
                  );
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: spacing,
                      mainAxisExtent: extent,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      childCount: list.length,
                      (context, index) => RiseIn(
                        delay: Duration(
                          milliseconds: (index * 18).clamp(0, 220),
                        ),
                        child: ExpressiveAlbumCard(
                          album: list[index],
                          coverSize: itemWidth - 16,
                          onTap: () => context.push(
                            Routes.albumFor(list[index].remoteId),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          const SliverBottomInset(),
        ],
      ),
    );
  }
}

class _StationsSkeleton extends StatelessWidget {
  const _StationsSkeleton();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final radius = (Motion.of(context).prefs.corner.radius * 0.85).clamp(
      10.0,
      24.0,
    );
    return SkeletonPulseScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(title: l.discoverStations),
          SizedBox(
            height: 124,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: 3,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, col) => SizedBox(
                width: 176,
                child: Column(
                  children: [
                    SkeletonBox(
                      height: 58,
                      radius: radius,
                      tint: col == 0,
                    ),
                    const SizedBox(height: 8),
                    SkeletonBox(height: 58, radius: radius),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistsSkeleton extends StatelessWidget {
  const _ArtistsSkeleton();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SkeletonPulseScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(title: l.discoverArtists),
          SizedBox(
            height: 120,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: 4,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, index) => Column(
                children: [
                  SkeletonCircle(size: 84, tint: index == 0),
                  const SizedBox(height: 8),
                  const SkeletonLine(width: 68, height: 11),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NewReleasesGridSkeleton extends StatelessWidget {
  const _NewReleasesGridSkeleton();

  @override
  Widget build(BuildContext context) {
    final radius = Motion.of(context).prefs.corner.radius.clamp(12.0, 22.0);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      sliver: SliverToBoxAdapter(
        child: SkeletonPulseScope(
          child: Column(
            children: [
              for (var row = 0; row < 3; row++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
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
                              const SkeletonLine(width: 112, height: 13),
                              const SizedBox(height: 5),
                              const SkeletonLine(width: 76, height: 11),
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
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.action, this.onAction});

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (action != null && onAction != null)
            ExpressiveActionPill(label: action!, onTap: onAction!),
        ],
      ),
    );
  }
}

Future<void> _startStation(
  BuildContext context,
  WidgetRef ref,
  String station,
) async {
  ref.read(stationProvider.notifier).select(station);
  ref.invalidate(waveTracksProvider);
  ref.invalidate(waveSettingsProvider);
  if (await startWave(ref) && context.mounted) context.go(Routes.home);
}

Future<void> _play(
  BuildContext context,
  WidgetRef ref,
  List<SourceTrack> tracks,
  int index,
  String kind,
) async {
  final router = GoRouter.maybeOf(context);
  final l = AppLocalizations.of(context);
  final services = ref.read(appServicesProvider);
  final controller = ref.read(playbackControllerProvider);
  final title = switch (kind) {
    'chart' => l.discoverChart,
    'artist' => l.discoverArtists,
    'newReleases' => l.discoverNewReleases,
    _ => null,
  };
  final ids = await services.db.tracksDao.ingestAll(tracks);
  if (ids.isEmpty) return;
  unawaited(
    controller.playQueue(
      ids,
      startIndex: index.clamp(0, ids.length - 1),
      sourceHint: {'kind': kind, 'title': ?title},
    ),
  );
  if (router != null) openPlayerAfterPlay(router);
}

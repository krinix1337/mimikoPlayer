import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app_providers.dart';
import '../../../core/content/ai_filter.dart';
import '../../../core/sources/source_dto.dart';
import '../../../features/auth/ui/yandex_login.dart';
import '../../../l10n/app_localizations.dart';
import '../../../router/player_launch.dart';
import '../../../router/routes.dart';
import '../../../sources/yandex/yandex_source.dart';
import '../../../theme/app_motion.dart';
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/expressive_skeleton.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/remote_track_actions.dart';
import '../../../widgets/sliver_bottom_inset.dart';
import '../../../widgets/source_label.dart';
import '../../../widgets/track_badges.dart';
import '../../../widgets/track_cover.dart';
import '../../../widgets/track_tile.dart';

enum _SearchCategory { all, tracks, artists, albums }

/// Поиск сразу по всем готовым источникам: локальные файлы и, после входа,
/// Я.Музыка. Поддерживает четыре категории: все, треки, артисты и альбомы.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';
  _SearchCategory _category = _SearchCategory.all;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Запрос уходит через 400 мс после последнего нажатия: иначе на каждый
  /// символ летит пакет запросов во все источники.
  void _onChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      if (_query.isNotEmpty) setState(() => _query = '');
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _query = trimmed);
    });
  }

  void _clearQuery() {
    _debounce?.cancel();
    _controller.clear();
    if (_query.isNotEmpty) setState(() => _query = '');
  }

  void _submit(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) {
      if (_query.isNotEmpty) setState(() => _query = '');
      return;
    }
    setState(() => _query = query);
    ref.read(prefsProvider.notifier).rememberSearch(query);
  }

  void _applyQuery(String query) {
    _debounce?.cancel();
    _controller.text = query;
    _controller.selection = TextSelection.collapsed(offset: query.length);
    setState(() => _query = query);
    ref.read(prefsProvider.notifier).rememberSearch(query);
  }

  void _pickCategory(_SearchCategory category) {
    if (_category == category) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _category = category);
  }

  void _retry() {
    if (_query.isEmpty) return;
    ref.invalidate(combinedSearchProvider(_query));
    ref.invalidate(yandexSearchSectionsProvider(_query));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final hits = _query.isEmpty
        ? const AsyncValue<List<SourceSearchHit>>.data([])
        : ref.watch(combinedSearchProvider(_query));
    final sections = _query.isEmpty
        ? const AsyncValue<SearchSections>.data(SearchSections())
        : ref.watch(yandexSearchSectionsProvider(_query));
    final auth =
        ref.watch(yandexAuthStateProvider).value ?? const AuthUnknown();
    final history = ref.watch(prefsProvider.select((p) => p.searchHistory));
    final scheme = Theme.of(context).colorScheme;

    final trackCount = _query.isNotEmpty ? hits.value?.length : null;
    final artistCount = _query.isNotEmpty ? sections.value?.artists.length : null;
    final albumCount = _query.isNotEmpty ? sections.value?.albums.length : null;

    return Scaffold(
      body: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 16, 6),
              child: Row(
                children: [
                  const ExpressiveBackButton(),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _controller,
                      builder: (context, value, _) => SearchBar(
                        controller: _controller,
                        autoFocus: true,
                        textInputAction: TextInputAction.search,
                        hintText: l.searchHint,
                        onChanged: _onChanged,
                        onSubmitted: _submit,
                        elevation: const WidgetStatePropertyAll(0),
                        backgroundColor: WidgetStatePropertyAll(
                          expressiveCardColor(scheme),
                        ),
                        shape: WidgetStatePropertyAll(
                          RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(100),
                          ),
                        ),
                        leading: Icon(
                          Icons.search_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                        trailing: [
                          if (value.text.isNotEmpty)
                            IconButton(
                              tooltip: MaterialLocalizations.of(
                                context,
                              ).deleteButtonTooltip,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: _clearQuery,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _controller,
            builder: (context, value, _) {
              final hasQuery =
                  _query.isNotEmpty || value.text.trim().isNotEmpty;
              return ClipRect(
                child: AnimatedAlign(
                  alignment: Alignment.topCenter,
                  heightFactor: hasQuery ? 1.0 : 0.0,
                  duration: Motion.of(context).micro(220),
                  curve: Curves.easeOutCubic,
                  child: hasQuery
                      ? _CategoryTabs(
                          selected: _category,
                          onSelect: _pickCategory,
                          trackCount: trackCount,
                          artistCount: artistCount,
                          albumCount: albumCount,
                        )
                      : const SizedBox.shrink(),
                ),
              );
            },
          ),
          Expanded(
            child: _query.isEmpty
                ? _EmptyQueryBody(
                    authReady: auth.isReady,
                    history: history,
                    onSignIn: () => showYandexLogin(context, ref),
                    onPickHistory: _applyQuery,
                    onClearHistory: () =>
                        ref.read(prefsProvider.notifier).clearSearchHistory(),
                  )
                : _SearchBody(
                    query: _query,
                    category: _category,
                    authReady: auth.isReady,
                    hits: hits,
                    sections: sections,
                    onSignIn: () => showYandexLogin(context, ref),
                    onSelectCategory: _pickCategory,
                    onRetry: _retry,
                  ),
          ),
        ],
      ),
    );
  }
}

class _CategoryTabs extends StatelessWidget {
  const _CategoryTabs({
    required this.selected,
    required this.onSelect,
    this.trackCount,
    this.artistCount,
    this.albumCount,
  });

  final _SearchCategory selected;
  final ValueChanged<_SearchCategory> onSelect;
  final int? trackCount;
  final int? artistCount;
  final int? albumCount;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final items = [
      (_SearchCategory.all, l.filterAll, null),
      (_SearchCategory.tracks, l.searchTracks, trackCount),
      (_SearchCategory.artists, l.collectionArtists, artistCount),
      (_SearchCategory.albums, l.albumsTitle, albumCount),
    ];

    return SizedBox(
      height: 50,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              _CategoryPill(
                label: items[i].$2,
                count: items[i].$3,
                selected: items[i].$1 == selected,
                onTap: () => onSelect(items[i].$1),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final motion = Motion.of(context);
    final bg = selected ? scheme.primaryContainer : expressiveCardColor(scheme);
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;

    return PressableScale(
      minScale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: motion.micro(180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: fg,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            if (count != null && count! > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? scheme.onPrimaryContainer.withValues(alpha: 0.14)
                      : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text(
                  '$count',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SignInPromptCard extends StatelessWidget {
  const _SignInPromptCard({required this.onSignIn});

  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: expressiveCardColor(scheme),
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExpressiveShapeBadge(
              size: 40,
              lobes: 9,
              depth: 0.08,
              backgroundColor: scheme.primaryContainer,
              child: Icon(
                Icons.person_outline_rounded,
                size: 20,
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l.authNotSignedIn,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: onSignIn,
                    child: Text(l.waveSignIn),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyQueryBody extends StatelessWidget {
  const _EmptyQueryBody({
    required this.authReady,
    required this.history,
    required this.onSignIn,
    required this.onPickHistory,
    required this.onClearHistory,
  });

  final bool authReady;
  final List<String> history;
  final VoidCallback onSignIn;
  final ValueChanged<String> onPickHistory;
  final VoidCallback onClearHistory;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (history.isEmpty) {
      return CustomScrollView(
        slivers: [
          if (!authReady)
            SliverToBoxAdapter(child: _SignInPromptCard(onSignIn: onSignIn)),
          SliverFillRemaining(
            hasScrollBody: false,
            child: _SearchStateMessage(
              icon: Icons.search_rounded,
              text: l.searchEmpty,
            ),
          ),
          const SliverBottomInset(),
        ],
      );
    }

    final outer = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);
    return CustomScrollView(
      slivers: [
        if (!authReady)
          SliverToBoxAdapter(child: _SignInPromptCard(onSignIn: onSignIn)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l.searchHistoryTitle,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onClearHistory,
                  child: Text(l.searchHistoryClear),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          sliver: SliverList.builder(
            itemCount: history.length,
            itemBuilder: (context, index) {
              final item = history[index];
              final radius = BorderRadius.vertical(
                top: Radius.circular(index == 0 ? outer : 10),
                bottom: Radius.circular(index == history.length - 1 ? outer : 10),
              );
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: PressableScale(
                  minScale: 0.985,
                  onTap: () => onPickHistory(item),
                  child: Material(
                    color: expressiveCardColor(scheme),
                    borderRadius: radius,
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          ExpressiveShapeBadge(
                            size: 36,
                            lobes: 8,
                            depth: 0.06,
                            backgroundColor: scheme.surfaceContainerHighest,
                            child: Icon(
                              Icons.history_rounded,
                              size: 18,
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              item,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          Icon(
                            Icons.north_west_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SliverBottomInset(),
      ],
    );
  }
}

class _SearchBody extends StatelessWidget {
  const _SearchBody({
    required this.query,
    required this.category,
    required this.authReady,
    required this.hits,
    required this.sections,
    required this.onSignIn,
    required this.onSelectCategory,
    required this.onRetry,
  });

  final String query;
  final _SearchCategory category;
  final bool authReady;
  final AsyncValue<List<SourceSearchHit>> hits;
  final AsyncValue<SearchSections> sections;
  final VoidCallback onSignIn;
  final ValueChanged<_SearchCategory> onSelectCategory;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tracks = hits.value ?? const <SourceSearchHit>[];
    final artists = sections.value?.artists ?? const <SearchArtistHit>[];
    final albums = sections.value?.albums ?? const <AlbumBrief>[];

    switch (category) {
      case _SearchCategory.tracks:
        if (hits.isLoading && hits.value == null) {
          return const _SearchSkeleton(mode: _SearchCategory.tracks);
        }
        if (hits.hasError && hits.value == null) {
          return _SearchStateMessage(
            icon: Icons.wifi_off_rounded,
            text: l.searchFailed,
            onRetry: onRetry,
          );
        }
        if (tracks.isEmpty) {
          return _buildEmptyWithAuth(
            context,
            icon: Icons.music_off_rounded,
            text: l.searchNoResults,
          );
        }
        return CustomScrollView(
          slivers: [
            if (!authReady)
              SliverToBoxAdapter(child: _SignInPromptCard(onSignIn: onSignIn)),
            SliverToBoxAdapter(
              child: _SearchSectionHeader(title: l.searchResults(tracks.length)),
            ),
            _HitsSliverList(hits: tracks, query: query),
            const SliverBottomInset(),
          ],
        );

      case _SearchCategory.artists:
        if (sections.isLoading && sections.value == null) {
          return const _SearchSkeleton(mode: _SearchCategory.artists);
        }
        if (sections.hasError && sections.value == null) {
          return _SearchStateMessage(
            icon: Icons.wifi_off_rounded,
            text: l.searchFailed,
            onRetry: onRetry,
          );
        }
        if (artists.isEmpty) {
          return _buildEmptyWithAuth(
            context,
            icon: Icons.person_search_rounded,
            text: l.searchNoResults,
          );
        }
        return CustomScrollView(
          slivers: [
            if (!authReady)
              SliverToBoxAdapter(child: _SignInPromptCard(onSignIn: onSignIn)),
            SliverToBoxAdapter(
              child: _SearchSectionHeader(
                title: l.searchResults(artists.length),
              ),
            ),
            SliverLayoutBuilder(
              builder: (context, constraints) {
                const horizontalPadding = 16.0;
                const crossAxisSpacing = 12.0;
                final cardWidth =
                    (constraints.crossAxisExtent -
                        horizontalPadding * 2 -
                        crossAxisSpacing) /
                    2;
                final avatarSize = (cardWidth * 0.58).clamp(72.0, 112.0);
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    horizontalPadding,
                    4,
                    horizontalPadding,
                    12,
                  ),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: crossAxisSpacing,
                      mainAxisExtent: ExpressiveArtistCard.preferredHeight(
                        context,
                        avatarSize: avatarSize,
                        hasSubtitle: true,
                      ),
                    ),
                    delegate: SliverChildBuilderDelegate(
                      childCount: artists.length,
                      (context, index) {
                        final artist = artists[index];
                        return ExpressiveArtistCard(
                          name: artist.name,
                          index: index,
                          coverUrl: artist.coverUrl,
                          width: cardWidth,
                          avatarSize: avatarSize,
                          subtitle: artist.trackCount == null
                              ? null
                              : l.commonTrackCount(artist.trackCount!.toInt()),
                          onTap: () =>
                              context.push(Routes.artistFor(artist.remoteId)),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
            const SliverBottomInset(),
          ],
        );

      case _SearchCategory.albums:
        if (sections.isLoading && sections.value == null) {
          return const _SearchSkeleton(mode: _SearchCategory.albums);
        }
        if (sections.hasError && sections.value == null) {
          return _SearchStateMessage(
            icon: Icons.wifi_off_rounded,
            text: l.searchFailed,
            onRetry: onRetry,
          );
        }
        if (albums.isEmpty) {
          return _buildEmptyWithAuth(
            context,
            icon: Icons.album_outlined,
            text: l.searchNoResults,
          );
        }
        return CustomScrollView(
          slivers: [
            if (!authReady)
              SliverToBoxAdapter(child: _SignInPromptCard(onSignIn: onSignIn)),
            SliverToBoxAdapter(
              child: _SearchSectionHeader(title: l.searchResults(albums.length)),
            ),
            SliverLayoutBuilder(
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
                    4,
                    horizontalPadding,
                    12,
                  ),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: crossAxisSpacing,
                      mainAxisExtent: ExpressiveAlbumCard.preferredHeight(
                        context,
                        cardWidth,
                      ),
                    ),
                    delegate: SliverChildBuilderDelegate(
                      childCount: albums.length,
                      (context, index) {
                        final album = albums[index];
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
            const SliverBottomInset(),
          ],
        );

      case _SearchCategory.all:
        final stillLoading =
            (hits.isLoading && hits.value == null) ||
            (tracks.isEmpty &&
                artists.isEmpty &&
                albums.isEmpty &&
                sections.isLoading);
        if (stillLoading) {
          return const _SearchSkeleton(mode: _SearchCategory.all);
        }
        if (hits.hasError &&
            tracks.isEmpty &&
            artists.isEmpty &&
            albums.isEmpty) {
          return _SearchStateMessage(
            icon: Icons.wifi_off_rounded,
            text: l.searchFailed,
            onRetry: onRetry,
          );
        }
        if (tracks.isEmpty && artists.isEmpty && albums.isEmpty) {
          return _buildEmptyWithAuth(
            context,
            icon: Icons.search_off_rounded,
            text: l.searchNoResults,
          );
        }

        final artistStripHeight = ExpressiveArtistCard.preferredHeight(
          context,
          avatarSize: 80,
          hasSubtitle: true,
        );
        final albumStripHeight = ExpressiveAlbumCard.preferredHeight(
          context,
          152,
        );

        return CustomScrollView(
          slivers: [
            if (!authReady)
              SliverToBoxAdapter(child: _SignInPromptCard(onSignIn: onSignIn)),
            if (artists.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: _SearchSectionHeader(
                  title: l.collectionArtists,
                  actionLabel: artists.length > 4 ? l.filterAll : null,
                  onAction: artists.length > 4
                      ? () => onSelectCategory(_SearchCategory.artists)
                      : null,
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: artistStripHeight,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: artists.length > 8 ? 8 : artists.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, index) {
                      final artist = artists[index];
                      return ExpressiveArtistCard(
                        name: artist.name,
                        index: index,
                        coverUrl: artist.coverUrl,
                        width: 112,
                        avatarSize: 80,
                        subtitle: artist.trackCount == null
                            ? null
                            : l.commonTrackCount(artist.trackCount!.toInt()),
                        onTap: () =>
                            context.push(Routes.artistFor(artist.remoteId)),
                      );
                    },
                  ),
                ),
              ),
            ],
            if (albums.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: _SearchSectionHeader(
                  title: l.albumsTitle,
                  actionLabel: albums.length > 4 ? l.filterAll : null,
                  onAction: albums.length > 4
                      ? () => onSelectCategory(_SearchCategory.albums)
                      : null,
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: albumStripHeight,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: albums.length > 10 ? 10 : albums.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, index) {
                      final album = albums[index];
                      return SizedBox(
                        width: 152,
                        child: ExpressiveAlbumCard(
                          album: album,
                          coverSize: 136,
                          onTap: () =>
                              context.push(Routes.albumFor(album.remoteId)),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
            if (tracks.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: _SearchSectionHeader(
                  title: l.searchTracks,
                  actionLabel: tracks.length > 6 ? l.filterAll : null,
                  onAction: tracks.length > 6
                      ? () => onSelectCategory(_SearchCategory.tracks)
                      : null,
                ),
              ),
              _HitsSliverList(hits: tracks, query: query),
            ],
            const SliverBottomInset(),
          ],
        );
    }
  }

  Widget _buildEmptyWithAuth(
    BuildContext context, {
    required IconData icon,
    required String text,
  }) => CustomScrollView(
    slivers: [
      if (!authReady)
        SliverToBoxAdapter(child: _SignInPromptCard(onSignIn: onSignIn)),
      SliverFillRemaining(
        hasScrollBody: false,
        child: _SearchStateMessage(icon: icon, text: text),
      ),
      const SliverBottomInset(),
    ],
  );
}

class _HitsSliverList extends StatelessWidget {
  const _HitsSliverList({required this.hits, required this.query});

  final List<SourceSearchHit> hits;
  final String query;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      sliver: SliverList.builder(
        itemCount: hits.length,
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: _HitTile(
            hit: hits[index],
            all: hits,
            index: index,
            query: query,
            isFirstInGroup: index == 0,
            isLastInGroup: index == hits.length - 1,
          ),
        ),
      ),
    );
  }
}

class _SearchSectionHeader extends StatelessWidget {
  const _SearchSectionHeader({
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 8),
            ExpressiveActionPill(label: actionLabel!, onTap: onAction!),
          ],
        ],
      ),
    );
  }
}

class _SearchStateMessage extends StatelessWidget {
  const _SearchStateMessage({
    required this.icon,
    required this.text,
    this.onRetry,
  });

  final IconData icon;
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExpressiveShapeBadge(
              size: 76,
              lobes: 9,
              depth: 0.08,
              backgroundColor: scheme.surfaceContainerHigh,
              child: Icon(icon, size: 34, color: scheme.primary),
            ),
            const SizedBox(height: 14),
            Text(
              text,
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

class _HitTile extends ConsumerWidget {
  const _HitTile({
    required this.hit,
    required this.all,
    required this.index,
    required this.query,
    required this.isFirstInGroup,
    required this.isLastInGroup,
  });

  final SourceSearchHit hit;
  final List<SourceSearchHit> all;
  final int index;
  final String query;
  final bool isFirstInGroup;
  final bool isLastInGroup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final track = hit.track;
    final aiReady = ref.watch(aiBadgeReadyProvider).hasValue;
    final isAi = aiReady && AiFilter.instance.isAiTrack(track);
    final isCurrent = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => s.current?.matchesRemote(track.ref) ?? false,
      ),
    );
    final outer = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);
    final coverRadius = (outer - 6).clamp(8.0, 14.0);
    final radius = BorderRadius.vertical(
      top: Radius.circular(isFirstInGroup ? outer : 10),
      bottom: Radius.circular(isLastInGroup ? outer : 10),
    );

    return PressableScale(
      minScale: 0.985,
      onTap: () => _play(context, ref),
      child: Material(
        color: isCurrent
            ? scheme.primaryContainer.withValues(alpha: 0.35)
            : expressiveCardColor(scheme),
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 9, 4, 9),
          child: Row(
            children: [
              PlayingCoverBadge(
                playing: isCurrent,
                child: Hero(
                  tag: coverHeroTag(
                    '${track.ref.source.wire}:${track.ref.remoteId}',
                  ),
                  child: TrackCover(
                    url: track.coverUrl,
                    size: 50,
                    radius: coverRadius,
                  ),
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
                                  : scheme.onSurface,
                              fontWeight: isCurrent
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                            ),
                          ),
                        ),
                        if (track.explicitFlag || isAi) ...[
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 132),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: TrackBadges(
                                explicit: track.explicitFlag,
                                ai: isAi,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.artists.isEmpty
                          ? sourceLabel(l, track.ref.source)
                          : '${track.artists.join(', ')} · ${sourceLabel(l, track.ref.source)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (track.available)
                RemoteTrackActions(track: track)
              else
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Icon(
                    Icons.block_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _play(BuildContext context, WidgetRef ref) async {
    // Клавиатура закрывала мини-плеер и загрузку трека: казалось, что тап
    // ничего не сделал. Убираем её сразу.
    FocusManager.instance.primaryFocus?.unfocus();
    // Роутер берём до await: лист перестраивается во время импорта, и к
    // моменту старта к этому элементу уже нельзя обращаться.
    final router = GoRouter.of(context);
    final services = ref.read(appServicesProvider);
    final prefs = ref.read(prefsProvider.notifier);
    final controller = ref.read(playbackControllerProvider);
    final searchLabel = AppLocalizations.of(context).navSearch;
    await prefs.rememberSearch(query);
    final ids = await services.db.tracksDao.ingestAll([
      for (final hit in all) hit.track,
    ]);
    unawaited(
      controller.playQueue(
        ids,
        startIndex: index,
        sourceHint: {
          'kind': 'search',
          'query': query,
          'title': searchLabel,
        },
      ),
    );
    openPlayerAfterPlay(router);
  }
}

class _SearchSkeleton extends StatelessWidget {
  const _SearchSkeleton({required this.mode});

  final _SearchCategory mode;

  @override
  Widget build(BuildContext context) {
    final prefs = Motion.of(context).prefs;
    final radius = prefs.corner.radius.clamp(12.0, 22.0);
    return SkeletonPulseScope(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 12, bottom: 24),
        child: switch (mode) {
          _SearchCategory.tracks => const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: SkeletonLine(width: 132, height: 18, tint: true),
              ),
              SkeletonTrackList(count: 7),
            ],
          ),
          _SearchCategory.artists => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: SkeletonLine(width: 120, height: 18, tint: true),
                ),
                for (var i = 0; i < 6; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        SkeletonCircle(size: 54, tint: i == 0),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SkeletonLine(width: i.isEven ? 150 : 120, height: 15),
                              const SizedBox(height: 6),
                              const SkeletonLine(width: 72, height: 11),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          _SearchCategory.albums => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: SkeletonLine(width: 126, height: 18, tint: true),
                ),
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
          _SearchCategory.all => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: SkeletonLine(width: 96, height: 18, tint: true),
              ),
              SizedBox(
                height: 108,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: 4,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, index) => Column(
                    children: [
                      SkeletonCircle(size: 76, tint: index == 0),
                      const SizedBox(height: 8),
                      const SkeletonLine(width: 64, height: 11),
                    ],
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: SkeletonLine(width: 104, height: 18, tint: true),
              ),
              SizedBox(
                height: 168,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: 3,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, index) => SizedBox(
                    width: 124,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(
                          width: 124,
                          height: 124,
                          radius: radius,
                          tint: index == 0,
                        ),
                        const SizedBox(height: 8),
                        const SkeletonLine(width: 96, height: 13),
                        const SizedBox(height: 5),
                        const SkeletonLine(width: 68, height: 10),
                      ],
                    ),
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: SkeletonLine(width: 82, height: 18, tint: true),
              ),
              const SkeletonTrackList(count: 5),
            ],
          ),
        },
      ),
    );
  }
}

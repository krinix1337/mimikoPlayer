import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../app_providers.dart';
import '../core/db/daos/library_dao.dart';
import '../core/links/yandex_playlist_link.dart';
import '../core/logging/log_screen.dart';
import '../core/prefs/prefs.dart';
import '../features/catalog/ui/catalog_screens.dart';
import '../features/discover/ui/discover_screen.dart';
import '../features/home/ui/home_screen.dart';
import '../features/karaoke/ui/karaoke_screen.dart';
import '../features/library/ui/collection_detail.dart';
import '../features/library/ui/collection_screen.dart';
import '../features/player/ui/mini_player.dart';
import '../features/player/ui/player_screen.dart';
import '../features/search/ui/search_screen.dart';
import '../features/settings/ui/settings_screen.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_motion.dart';
import '../theme/blur_settings.dart';
import '../theme/keyboard_theme.dart';
import '../theme/scroll_activity.dart';
import '../theme/surface.dart';
import 'routes.dart';
import 'slide_up_route.dart';

final _rootKey = GlobalKey<NavigatorState>();

/// Вложенный навигатор оболочки: на нём лежат страницы настроек.
final _shellKey = GlobalKey<NavigatorState>();

/// Вкладки: маршрут и иконка. Подписи локализуются в сборке навигации.
const _tabs = <({String path, IconData icon})>[
  (path: Routes.home, icon: Icons.auto_awesome_rounded),
  (path: Routes.discover, icon: Icons.explore_rounded),
  (path: Routes.library, icon: Icons.library_music_rounded),
  (path: Routes.settings, icon: Icons.tune_rounded),
];

/// Все четыре вкладки — одна и та же страница навигатора (общий ключ):
/// переход между ними не пересоздаёт экраны, а только переключает индекс.
/// Раньше каждая смена вкладки строила экран с нуля — запросы к базе,
/// декодирование обложек — и это давало заметные рывки.
const _tabsPageKey = ValueKey<String>('tabs');

Page<void> _tabsPage(int index) => NoTransitionPage<void>(
  key: _tabsPageKey,
  child: _TabsHost(index: index),
);

/// Держит построенные вкладки живыми: прокрутка, загруженные данные и
/// обложки сохраняются. Вкладка строится при первом заходе, не раньше.
class _TabsHost extends StatefulWidget {
  const _TabsHost({required this.index});

  final int index;

  @override
  State<_TabsHost> createState() => _TabsHostState();
}

class _TabsHostState extends State<_TabsHost>
    with SingleTickerProviderStateMixin {
  final Set<int> _built = {};

  /// Вкладка, которая уходит, пока идёт переход; null — перехода нет.
  int? _leaving;

  /// Штатный переход M3 «fade forwards», как у остальных страниц.
  late final AnimationController _switch =
      AnimationController(vsync: this, duration: m3TransitionDuration, value: 1)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed && _leaving != null) {
            setState(() => _leaving = null);
          }
        });

  static const _screens = <Widget>[
    HomeScreen(),
    DiscoverScreen(),
    CollectionScreen(),
    SettingsScreen(),
  ];

  @override
  void didUpdateWidget(_TabsHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (!currentMotion.enabled) {
      _leaving = null;
      return;
    }
    _leaving = oldWidget.index;
    _switch
      ..duration = m3TransitionDuration
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _switch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _built.add(widget.index);
    final leaving = _leaving;
    // Все вкладки всегда обёрнуты одним и тем же переходом — меняются только
    // анимации. Так дерево стабильно, и состояние вкладок не теряется.
    // Открываемая вкладка всегда рисуется последней, то есть сверху: иначе
    // при переходе назад (4 → 3) уходящая страница вместе с фоном перехода
    // закрывала новую, и был виден чёрный экран. Ключи сохраняют состояние
    // вкладок, когда порядок слоёв меняется.
    final order = [
      for (var i = 0; i < _screens.length; i++)
        if (i != widget.index) i,
      widget.index,
    ];
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final i in order)
          Offstage(
            key: ValueKey<int>(i),
            offstage: i != widget.index && i != leaving,
            child: TickerMode(
              enabled: i == widget.index || i == leaving,
              child: m3TabTransition(
                context,
                i == widget.index ? _switch : kAlwaysCompleteAnimation,
                i == leaving ? _switch : kAlwaysDismissedAnimation,
                _built.contains(i) ? _screens[i] : const SizedBox(),
              ),
            ),
          ),
      ],
    );
  }
}

/// Индекс последней вкладки: на `/player` и в разделах коллекции подсветка
/// навигации должна оставаться там, откуда пользователь пришёл.
class ShellTabController extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) => state = index;
}

final shellTabProvider = NotifierProvider<ShellTabController, int>(
  ShellTabController.new,
);

final appRouterProvider = GoRouter(
  navigatorKey: _rootKey,
  initialLocation: Routes.home,
  // Внешняя ссылка music.yandex.* приходит как platform default location
  // (или route information при горячем старте). Переводим её в наш маршрут
  // плейлиста; остальные внешние адреса не показываем как ошибку.
  redirect: (context, state) {
    final link =
        YandexPlaylistLink.fromUri(state.uri) ??
        YandexPlaylistLink.tryParse(state.uri.toString());
    if (link != null) {
      return Routes.playlist('yandex:${link.remotePlaylistId}');
    }
    return state.uri.hasScheme ? Routes.home : null;
  },
  routes: [
    ShellRoute(
      navigatorKey: _shellKey,
      builder: (context, state, child) => AppShell(child: child),
      routes: [
        GoRoute(
          path: Routes.home,
          pageBuilder: (context, state) => _tabsPage(0),
        ),
        GoRoute(
          path: Routes.discover,
          pageBuilder: (context, state) => _tabsPage(1),
        ),
        GoRoute(
          path: Routes.library,
          pageBuilder: (context, state) => _tabsPage(2),
          routes: [
            GoRoute(
              path: 'liked',
              pageBuilder: (context, state) => slideUpPage(
                state,
                const CollectionKindScreen(kind: CollectionKind.liked),
              ),
            ),
            GoRoute(
              path: 'disliked',
              pageBuilder: (context, state) => slideUpPage(
                state,
                const CollectionKindScreen(kind: CollectionKind.disliked),
              ),
            ),
            GoRoute(
              path: 'files',
              pageBuilder: (context, state) => slideUpPage(
                state,
                const CollectionKindScreen(kind: CollectionKind.files),
              ),
            ),
            GoRoute(
              path: 'recent',
              pageBuilder: (context, state) => slideUpPage(
                state,
                const CollectionKindScreen(kind: CollectionKind.recent),
              ),
            ),
            GoRoute(
              path: 'downloaded',
              pageBuilder: (context, state) => slideUpPage(
                state,
                const CollectionKindScreen(kind: CollectionKind.downloaded),
              ),
            ),
            GoRoute(
              path: 'playlists',
              pageBuilder: (context, state) =>
                  slideUpPage(state, const PlaylistsScreen()),
              routes: [
                GoRoute(
                  path: ':id',
                  pageBuilder: (context, state) => slideUpPage(
                    state,
                    PlaylistScreen(
                      playlistId: Uri.decodeComponent(
                        state.pathParameters['id']!,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            GoRoute(
              path: 'albums',
              pageBuilder: (context, state) =>
                  slideUpPage(state, const AlbumsScreen()),
            ),
          ],
        ),
        GoRoute(
          path: Routes.settings,
          pageBuilder: (context, state) => _tabsPage(3),
        ),
        GoRoute(
          path: Routes.chart,
          pageBuilder: (context, state) =>
              slideUpPage(state, const ChartScreen()),
        ),
        GoRoute(
          path: Routes.artist,
          pageBuilder: (context, state) => slideUpPage(
            state,
            ArtistScreen(artistId: state.uri.queryParameters['id'] ?? ''),
          ),
        ),
        GoRoute(
          path: Routes.artistTracks,
          pageBuilder: (context, state) => slideUpPage(
            state,
            ArtistTracksScreen(artistId: state.uri.queryParameters['id'] ?? ''),
          ),
        ),
        GoRoute(
          path: Routes.artistAlbums,
          pageBuilder: (context, state) => slideUpPage(
            state,
            ArtistAlbumsScreen(artistId: state.uri.queryParameters['id'] ?? ''),
          ),
        ),
        GoRoute(
          path: Routes.album,
          pageBuilder: (context, state) => slideUpPage(
            state,
            AlbumScreen(albumId: state.uri.queryParameters['id'] ?? ''),
          ),
        ),
        // Поиск и новинки — внутри оболочки: исполнитель или альбом,
        // открытые отсюда, ложатся в тот же стек, и «назад» возвращает
        // к поиску. Поверх вкладок стрелка на карточке не срабатывала.
        GoRoute(
          path: Routes.search,
          pageBuilder: (context, state) =>
              slideUpPage(state, const SearchScreen()),
        ),
        GoRoute(
          path: Routes.newReleases,
          pageBuilder: (context, state) =>
              slideUpPage(state, const NewReleasesScreen()),
        ),
      ],
    ),
    // Плеер и караоке — корневые маршруты, открываются через push():
    // оболочка остаётся внизу стека, поэтому панель исчезает, а свайп
    // «назад» возвращает к списку, а не закрывает приложение.
    GoRoute(
      path: Routes.player,
      parentNavigatorKey: _rootKey,
      pageBuilder: (context, state) =>
          playerSheetPage(state, const PlayerScreen()),
    ),
    GoRoute(
      path: Routes.karaoke,
      parentNavigatorKey: _rootKey,
      pageBuilder: (context, state) => slideUpPage(
        state,
        KaraokeScreen(trackId: state.uri.queryParameters['track'] ?? ''),
      ),
    ),
    GoRoute(
      path: Routes.logs,
      parentNavigatorKey: _rootKey,
      pageBuilder: (context, state) => slideUpPage(state, const LogScreen()),
    ),
  ],
);

/// Последний адрес внутри оболочки (см. [AppShell.build]).
String _shellLocation = Routes.home;

bool _coversShell(String location) =>
    location == Routes.player ||
    location == Routes.karaoke ||
    location == Routes.logs;

/// Нижняя навигация + всегда видимый мини-плеер над ней.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    // Состояние самой оболочки после push() остаётся первым экраном стека:
    // открытый поверх волны альбом считался главной, и мини-плеер прятался.
    // Берём верхний маршрут роутера.
    // GoRouterState.of — только чтобы оболочка пересобиралась на переходах.
    GoRouterState.of(context);
    final top = GoRouter.of(context).state.matchedLocation;
    // Плеер, караоке и журнал лежат поверх оболочки, а не внутри неё: пока
    // они открыты, оболочка остаётся на прежнем экране. Раньше под плеером
    // она считала, что волна закрыта, и показывала мини-плеер — после
    // возврата он прятался, и весь экран волны съезжал вверх и обратно.
    if (!_coversShell(top)) _shellLocation = top;
    final location = _shellLocation;
    final matched = _tabs.indexWhere(
      (t) => t.path != Routes.home && location.startsWith(t.path),
    );
    final index = matched >= 0
        ? matched
        : location == Routes.home
        ? 0
        : ref.watch(shellTabProvider);

    final labels = [l.navWave, l.navDiscover, l.navCollection, l.navSettings];
    final prefs = ref.watch(prefsProvider);
    // Компактная панель — то же, что просил владелец: «чуть меньше».
    final compact = prefs.compactUi;
    final withLabels = prefs.showNavLabels;
    final barHeight = withLabels
        ? (compact ? 62.0 : 72.0)
        : (compact ? 54.0 : 62.0);
    // На волне обложка, название и пауза уже на самом экране, поэтому
    // мини-плеер там всегда лишний — независимо от того, откуда играет трек.
    final isHome = location == Routes.home;

    // Жест «назад» всегда обрабатывает Flutter, а не система: без этого на
    // Android 16 свайп на вложенной странице (импорт, обновления) мог закрыть
    // всё приложение. Есть что закрыть внутри оболочки — закрываем, иначе выход.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nested = _shellKey.currentState;
        if (nested != null && nested.canPop()) {
          nested.pop();
        } else {
          SystemNavigator.pop();
        }
      },
      child: _shell(
        context,
        ref,
        l,
        prefs,
        compact,
        withLabels,
        barHeight,
        isHome,
        index,
        labels,
      ),
    );
  }

  Widget _shell(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l,
    Prefs prefs,
    bool compact,
    bool withLabels,
    double barHeight,
    bool isHome,
    int index,
    List<String> labels,
  ) {
    return Scaffold(
      // На волне фон должен уходить под плавающую навигацию. На остальных
      // вкладках тело заканчивается ровно у мини-плеера (или панели, если
      // плеера нет) — без пустого хвоста под списком.
      extendBody: true,
      backgroundColor: isHome
          ? Colors.transparent
          : Theme.of(context).scaffoldBackgroundColor,
      // Верх не съедаем SafeArea: фон главной должен уходить под статус-бар,
      // а каждая страница сама разбирается со своим отступом сверху.
      body: SafeArea(
        top: false,
        bottom: false,
        // Экраны вкладок — отдельные Scaffold под плавающей навигацией:
        // их уведомления вставали у нижнего края и прятались под мини-плеер.
        // Поднимаем их на высоту панели (её Scaffold отдаёт в padding).
        child: Builder(
          builder: (bodyContext) => ShellMiniPlayerScope(
            child: liftSnackBars(
              bodyContext,
              MediaQuery.paddingOf(bodyContext).bottom,
              ScrollActivityTracker(child: child),
            ),
          ),
        ),
      ),
      // SafeArea снаружи, а внутренний нижний отступ навбара убираем:
      // иначе он добавлял пустоту под подписями и пилюля выглядела
      // «тяжёлой снизу».
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: EdgeInsets.only(bottom: compact ? 6 : 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (prefs.showMiniPlayer) MiniPlayer(hidden: isHome),
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 16 : 12,
                4,
                compact ? 16 : 12,
                0,
              ),
              child: AppSurface(
                radius: kKeyboardTestTheme
                    ? 28
                    : currentMotion.prefs.corner.radius,
                border: Border.all(
                  color: Theme.of(
                    context,
                  ).colorScheme.outlineVariant.withValues(alpha: 0.38),
                  width: 1,
                ),
                color: kKeyboardTestTheme
                    ? Theme.of(context).colorScheme.surfaceContainerHigh
                    : Color.alphaBlend(
                        Theme.of(
                          context,
                        ).colorScheme.surfaceContainer.withValues(alpha: 0.65),
                        Theme.of(context).colorScheme.surfaceContainerHigh,
                      ).withValues(alpha: currentBlur.hasBottom ? 0.78 : 0.98),
                shadow: false,
                child: _PillNavBar(
                  height: barHeight,
                  selected: index,
                  showLabels: withLabels,
                  onSelected: (i) {
                    // Страница вкладок общая, поэтому открытое поверх неё
                    // (подстраницы настроек, артист) закрываем явно — иначе
                    // оно осталось бы висеть над другой вкладкой.
                    _shellKey.currentState?.popUntil((route) => route.isFirst);
                    ref.read(shellTabProvider.notifier).select(i);
                    context.go(_tabs[i].path);
                  },
                  destinations: [
                    for (var i = 0; i < _tabs.length; i++)
                      (icon: _tabs[i].icon, label: labels[i]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Панель навигации с точной геометрией: индикатор 56×32 по центру, подпись
/// под ним. Стандартный NavigationBar на компактной высоте прижимал контент
/// вниз и оставлял пустоту сверху.
class _PillNavBar extends StatelessWidget {
  const _PillNavBar({
    required this.height,
    required this.selected,
    required this.onSelected,
    required this.destinations,
    this.showLabels = true,
  });

  final double height;
  final int selected;
  final ValueChanged<int> onSelected;
  final List<({IconData icon, String label})> destinations;
  final bool showLabels;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final motion = currentMotion;
    final selectedIconColor = scheme.onPrimaryContainer;
    final selectedLabelColor = kKeyboardTestTheme
        ? scheme.onSurface
        : scheme.onSurface;

    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final itemWidth = constraints.maxWidth / destinations.length;
          final indicatorWidth = showLabels
              ? 64.0
              : (itemWidth - 18).clamp(56.0, 74.0);
          final indicatorHeight = showLabels ? 32.0 : 38.0;
          final contentHeight = indicatorHeight + (showLabels ? 16.0 : 0.0);
          final top = ((height - contentHeight) / 2).clamp(0.0, height);

          return Stack(
            children: [
              // Индикатор переезжает мягко, без пружинного дрожания, и по
              // дороге чуть вытягивается — движение M3 Expressive, но спокойное.
              TweenAnimationBuilder<double>(
                tween: Tween(end: selected.toDouble()),
                duration: motion.micro(380),
                curve: Curves.easeOutCubic,
                builder: (context, pos, child) {
                  final travel = (pos - pos.roundToDouble()).abs();
                  final stretch = (travel * itemWidth * 0.35).clamp(
                    0.0,
                    itemWidth * 0.2,
                  );
                  final width = indicatorWidth + stretch;
                  return Positioned(
                    left: itemWidth * pos + (itemWidth - width) / 2,
                    top: top,
                    width: width,
                    height: indicatorHeight,
                    child: child!,
                  );
                },
                child: const _GlassIndicator(),
              ),
              Positioned.fill(
                child: Row(
                  children: [
                    for (var i = 0; i < destinations.length; i++)
                      Expanded(
                        child: Tooltip(
                          message: destinations[i].label,
                          child: InkWell(
                            onTap: () => onSelected(i),
                            splashFactory: NoSplash.splashFactory,
                            highlightColor: Colors.transparent,
                            hoverColor: Colors.transparent,
                            focusColor: Colors.transparent,
                            overlayColor: const WidgetStatePropertyAll(
                              Colors.transparent,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: indicatorWidth,
                                  height: indicatorHeight,
                                  child: Center(
                                    child: AnimatedScale(
                                      scale: i == selected ? 1.08 : 1.0,
                                      duration: motion.micro(260),
                                      curve: Curves.easeOutCubic,
                                      child: Icon(
                                        destinations[i].icon,
                                        size: showLabels ? 22 : 24,
                                        color: i == selected
                                            ? selectedIconColor
                                            : scheme.onSurfaceVariant
                                                  .withValues(alpha: 0.85),
                                      ),
                                    ),
                                  ),
                                ),
                                if (showLabels) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    destinations[i].label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      height: 1.1,
                                      fontWeight: i == selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: i == selected
                                          ? selectedLabelColor
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Активная тональная пилюля M3 Expressive, плавно скользящая между вкладками.
class _GlassIndicator extends StatelessWidget {
  const _GlassIndicator();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (kKeyboardTestTheme) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(18),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          scheme.primary.withValues(alpha: 0.14),
          scheme.primaryContainer,
        ),
        border: Border.all(
          color: scheme.primary.withValues(alpha: 0.22),
          width: 1,
        ),
        borderRadius: BorderRadius.circular(100),
      ),
    );
  }
}

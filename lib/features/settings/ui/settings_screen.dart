import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart' show CancelToken, DioException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../widgets/expressive_loader.dart';

import 'package:phoneyandex/widgets/sliver_bottom_inset.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app_providers.dart';
import '../../../core/db/daos/library_dao.dart';
import '../../../core/platform/mimiko_platform.dart';
import '../../../core/prefs/prefs.dart';
import '../../../core/sources/source_dto.dart';
import '../../../core/sources/source_id.dart';
import '../../../features/auth/ui/yandex_login.dart';
import '../../../features/downloads/download_service.dart';
import '../../../features/import/track_list_importer.dart';
import '../../../features/import/track_list_sheet.dart';
import '../../../sources/soundcloud/soundcloud_source.dart';
import '../../../features/karaoke/ui/karaoke_screen.dart'
    show KaraokeLivePreview, LyricsOffsetRow;
import '../../../features/player/equalizer_presets.dart';
import '../../../features/updates/github_updater.dart';
import '../../../features/updates/release_notes.dart';
import '../../../l10n/app_localizations.dart';
import '../../../router/routes.dart';
import '../../../router/slide_up_route.dart';
import '../../../theme/app_motion.dart';
import '../../../theme/keyboard_theme.dart';
import '../../../widgets/connected_button_group.dart';
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/expressive_shapes.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/select_pill.dart';
import '../../../widgets/track_cover.dart';
import 'settings_widgets.dart';
import 'stats_page.dart';
import '../../../widgets/wavy_slider.dart';

/// Настройки по разделам: хаб с категориями, каждая категория — отдельный
/// экран. Категории собраны в четыре группы, у каждой иконки своя фигура
/// из набора M3 Expressive; набор перетасовывается при каждом заходе.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

/// Фигуры для иконок: печенья с разным числом лепестков, клевер и цветок.
const _kCookieShapes = <(int, double)>[
  (4, 0.22),
  (4, 0.08),
  (5, 0.12),
  (6, 0.09),
  (7, 0.10),
  (8, 0.14),
  (9, 0.08),
  (12, 0.07),
  (16, 0.04),
];

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with SingleTickerProviderStateMixin {
  late final List<(int, double)> _shapes = [..._kCookieShapes]
    ..shuffle(math.Random());
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  );

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final prefs = ref.watch(prefsProvider);
    final spin = prefs.spinCookies && !MediaQuery.disableAnimationsOf(context);
    if (spin && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!spin && _spin.isAnimating) {
      _spin.stop();
    }

    String appearanceSummary() {
      final theme = switch (prefs.themeMode) {
        ThemeMode.system => l.themeSystem,
        ThemeMode.light => l.themeLight,
        ThemeMode.dark => l.themeDark,
      };
      final language = prefs.localeCode == null
          ? l.languageSystem
          : prefs.localeCode!.toUpperCase();
      final accent = kKeyboardTestTheme
          ? 'MD3 Expressive'
          : prefs.palette == AppPalette.dynamic
          ? l.paletteDynamic
          : prefs.accent.label(l);
      return '$theme · $accent · $language';
    }

    var next = 0;
    Widget tile({
      required IconData icon,
      required String title,
      required String subtitle,
      required Widget page,
      String? badge,
    }) {
      final index = next++;
      return _CategoryTile(
        badge: badge,
        index: index,
        icon: icon,
        title: title,
        subtitle: subtitle,
        page: page,
        shape: _shapes[index % _shapes.length],
        spin: _spin,
      );
    }

    // Список режется по низ статус-бара: при прокрутке крупный заголовок
    // заезжал на часы и значки.
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.only(
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
              child: Text(
                l.settingsTitle,
                style: Theme.of(context).textTheme.displaySmall,
              ),
            ),
            SettingsSection(
              title: l.settingsGroupAppearance,
              children: [
                tile(
                  icon: Icons.palette_outlined,
                  title: l.settingsSectionAppearance,
                  subtitle: appearanceSummary(),
                  page: const _AppearancePage(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SettingsSection(
              title: l.settingsGroupMusic,
              children: [
                tile(
                  icon: Icons.graphic_eq_rounded,
                  title: l.settingsSectionSound,
                  subtitle: '${l.settingsQuality}: ${prefs.qualityLabel(l)}',
                  page: const _SoundPage(),
                ),
                tile(
                  icon: Icons.lyrics_rounded,
                  title: l.settingsSectionKaraoke,
                  subtitle: l.settingsLyricsSource,
                  page: const _KaraokeSettingsPage(),
                ),
                tile(
                  icon: Icons.bar_chart_rounded,
                  title: l.statsTitle,
                  subtitle: l.statsTileSubtitle,
                  page: const StatsPage(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SettingsSection(
              title: l.settingsGroupData,
              children: [
                tile(
                  icon: Icons.sd_storage_rounded,
                  title: l.settingsSectionStorage,
                  subtitle: l.settingsStorageSubtitle,
                  page: const _StoragePage(),
                ),
                tile(
                  icon: Icons.move_to_inbox_rounded,
                  title: l.importTitle,
                  subtitle: l.importTileSubtitle,
                  page: const _ImportPage(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SettingsSection(
              title: l.settingsGroupAccount,
              children: [
                tile(
                  icon: Icons.account_circle_outlined,
                  title: l.settingsSectionAccount,
                  subtitle: switch (ref.watch(yandexAuthStateProvider).value) {
                    AuthReady(:final login) when login.isNotEmpty => login,
                    _ => l.settingsAccount,
                  },
                  page: const _AccountPage(),
                ),
                FutureBuilder<String>(
                  future: _version,
                  builder: (context, snapshot) {
                    final version = snapshot.data;
                    final fresh = ref.watch(updateAvailableProvider).value;
                    return tile(
                      icon: Icons.system_update_rounded,
                      title: l.updatesTitle,
                      subtitle: fresh != null
                          ? l.updatesAvailable(fresh)
                          : version == null || version.isEmpty
                          ? l.updatesTileSubtitle
                          : l.settingsVersion(version),
                      badge: fresh,
                      page: const _UpdatesPage(),
                    );
                  },
                ),
                tile(
                  icon: Icons.info_outline_rounded,
                  title: l.settingsSectionAbout,
                  subtitle: l.appTitle,
                  page: const _AboutPage(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  late final Future<String> _version = MimikoPlatform.appVersion();
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.page,
    required this.index,
    required this.shape,
    required this.spin,
    this.badge,
  });

  /// Пилюля перед стрелкой, например номер новой версии.
  final String? badge;
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget page;
  final int index;
  final (int, double) shape;
  final Animation<double> spin;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (kKeyboardTestTheme) {
      final (background, foreground) = switch (index % 3) {
        0 => (scheme.primaryContainer, scheme.onPrimaryContainer),
        1 => (scheme.secondaryContainer, scheme.onSecondaryContainer),
        _ => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      };
      return SettingsGroupItem(
        onTap: () => Navigator.of(context).push(slideUpRoute(page)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: background,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: foreground, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      );
    }
    final (lobes, depth) = shape;
    // Соседние фигуры крутятся в разные стороны — так набор живее.
    final direction = index.isEven ? 1.0 : -1.0;
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(14, 6, 16, 6),
      leading: SizedBox.square(
        dimension: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedBuilder(
              animation: spin,
              builder: (context, child) => Transform.rotate(
                angle: direction * spin.value * 2 * math.pi,
                child: child,
              ),
              child: RepaintBoundary(
                child: ClipPath(
                  clipper: CookieClipper(lobes: lobes, depth: depth),
                  child: ColoredBox(
                    color: scheme.primaryContainer,
                    child: const SizedBox.square(dimension: 44),
                  ),
                ),
              ),
            ),
            Icon(icon, size: 22, color: scheme.onPrimaryContainer),
          ],
        ),
      ),
      title: Text(title),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (badge != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                badge!,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
        ],
      ),
      onTap: () => Navigator.of(context).push(slideUpRoute(page)),
    );
  }
}

class _AppearancePage extends ConsumerWidget {
  const _AppearancePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final prefs = ref.watch(prefsProvider);
    final controller = ref.read(prefsProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = prefs.corner.radius.clamp(16.0, 24.0);

    return _Page(
      title: l.settingsSectionAppearance,
      children: [
        SettingsInnerSection(
          icon: Icons.palette_outlined,
          title: l.appearanceThemeLanguage,
          children: [
            if (kKeyboardTestTheme)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: Text(
                  Localizations.localeOf(context).languageCode == 'en'
                      ? 'Test build: MD3 palette, accent and corner radius are fixed.'
                      : 'Тестовая сборка: палитра, акцент и радиусы зафиксированы.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            Padding(
              padding: kSettingsRowPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.brightness_medium_rounded,
                        size: 18,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l.settingsTheme,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ConnectedButtonGroup<ThemeMode>(
                    options: [
                      ConnectedOption(
                        value: ThemeMode.system,
                        label: l.themeSystem,
                        icon: Icons.brightness_auto_rounded,
                      ),
                      ConnectedOption(
                        value: ThemeMode.light,
                        label: l.themeLight,
                        icon: Icons.light_mode_rounded,
                      ),
                      ConnectedOption(
                        value: ThemeMode.dark,
                        label: l.themeDark,
                        icon: Icons.dark_mode_rounded,
                      ),
                    ],
                    selected: prefs.themeMode,
                    onPick: controller.setThemeMode,
                  ),
                ],
              ),
            ),
            ChoiceRow<String>(
              icon: Icons.translate_rounded,
              label: l.settingsLanguage,
              values: const ['system', 'ru', 'en'],
              current: prefs.localeCode ?? 'system',
              columns: 3,
              labelOf: (value) => switch (value) {
                'ru' => 'Русский',
                'en' => 'English',
                _ => l.languageSystem,
              },
              onPick: (value) =>
                  controller.setLocaleCode(value == 'system' ? null : value),
            ),
            if (!kKeyboardTestTheme) ...[
              _PalettePickerRow(
                current: prefs.palette,
                onPick: controller.setPalette,
              ),
              if (prefs.palette != AppPalette.dynamic) ...[
                AccentRow(
                  label: l.settingsAccent,
                  current: prefs.accent,
                  labelOf: (accent) => accent.label(l),
                  onPick: controller.setAccent,
                ),
                ChoiceRow<Contrast>(
                  icon: Icons.contrast_rounded,
                  label: l.settingsContrast,
                  values: Contrast.values,
                  current: prefs.contrast,
                  columns: 2,
                  labelOf: (value) => value == Contrast.normal
                      ? l.contrastNormal
                      : l.contrastHigh,
                  onPick: controller.setContrast,
                ),
              ],
            ],
          ],
        ),
        SettingsInnerSection(
          icon: Icons.auto_awesome_mosaic_outlined,
          title: l.appearanceShapeMotion,
          children: [
            if (!kKeyboardTestTheme)
              ChoiceRow<CornerRadius>(
                icon: Icons.rounded_corner_rounded,
                label: l.settingsCorners,
                values: CornerRadius.values,
                current: prefs.corner,
                columns: 3,
                labelOf: (value) => switch (value) {
                  CornerRadius.soft => l.cornerSoft,
                  CornerRadius.round => l.cornerRound,
                  CornerRadius.pill => l.cornerPill,
                },
                onPick: controller.setCorner,
              ),
            ChoiceRow<ArtworkShape>(
              icon: Icons.interests_rounded,
              label: l.artworkShape,
              values: ArtworkShape.values,
              current: prefs.artworkShape,
              columns: 3,
              labelOf: (value) => switch (value) {
                ArtworkShape.rounded => l.artworkRounded,
                ArtworkShape.soft => l.artworkSoft,
                ArtworkShape.circle => l.artworkCircle,
              },
              onPick: controller.setArtworkShape,
            ),
            ChoiceRow<AnimationsSpeed>(
              icon: Icons.animation_rounded,
              label: l.settingsMotion,
              values: AnimationsSpeed.values,
              current: prefs.animations,
              columns: kKeyboardTestTheme ? 2 : 4,
              labelOf: (value) => switch (value) {
                AnimationsSpeed.off => l.motionOff,
                AnimationsSpeed.fast => l.motionFast,
                AnimationsSpeed.normal => l.motionNormal,
                AnimationsSpeed.slow => l.motionSlow,
              },
              onPick: controller.setMotion,
            ),
          ],
        ),
        SettingsInnerSection(
          icon: Icons.tune_rounded,
          title: l.uiSection,
          children: [
            SwitchRow(
              icon: Icons.view_compact_alt_outlined,
              label: l.compactUi,
              value: prefs.compactUi,
              note: l.compactUiNote,
              onChanged: controller.setCompactUi,
            ),
            SwitchRow(
              icon: Icons.picture_in_picture_alt_rounded,
              label: l.showMiniPlayer,
              value: prefs.showMiniPlayer,
              note: l.showMiniPlayerNote,
              onChanged: controller.setShowMiniPlayer,
            ),
            SwitchRow(
              icon: Icons.linear_scale_rounded,
              label: l.miniPlayerProgress,
              value: prefs.miniPlayerProgress,
              note: l.miniPlayerProgressNote,
              onChanged: controller.setMiniPlayerProgress,
            ),
            SwitchRow(
              icon: Icons.label_outline_rounded,
              label: l.showNavLabels,
              value: prefs.showNavLabels,
              note: l.showNavLabelsNote,
              onChanged: controller.setShowNavLabels,
            ),
            SwitchRow(
              icon: Icons.rotate_right_rounded,
              label: l.spinCookies,
              value: prefs.spinCookies,
              note: l.spinCookiesNote,
              onChanged: controller.setSpinCookies,
            ),
            SwitchRow(
              icon: Icons.auto_awesome_rounded,
              label: l.hideAi,
              value: prefs.hideAiTracks,
              note: l.hideAiNote,
              onChanged: controller.setHideAiTracks,
            ),
            ChoiceRow<HomeBackground>(
              icon: Icons.wallpaper_rounded,
              label: l.homeBackground,
              values: HomeBackground.values,
              current: prefs.homeBackground,
              columns: 3,
              labelOf: (value) => switch (value) {
                HomeBackground.cover => l.bgCover,
                HomeBackground.blobs => l.bgBlobs,
                HomeBackground.both => l.bgBoth,
              },
              onPick: controller.setHomeBackground,
            ),
            ChoiceRow<HomeCoverTone>(
              icon: Icons.tonality_rounded,
              label: l.homeCoverTone,
              values: HomeCoverTone.values,
              current: prefs.homeCoverTone,
              columns: 3,
              labelOf: (value) => switch (value) {
                HomeCoverTone.darker => l.homeCoverDarker,
                HomeCoverTone.normal => l.homeCoverNormal,
                HomeCoverTone.lighter => l.homeCoverLighter,
              },
              onPick: controller.setHomeCoverTone,
            ),
          ],
        ),
        SettingsInnerSection(
          icon: Icons.blur_on_rounded,
          title: l.settingsBlur,
          children: [
            SwitchRow(
              icon: Icons.bolt_rounded,
              label: l.reducedEffects,
              value: prefs.reducedEffects,
              note: l.reducedEffectsNote,
              onChanged: controller.setReducedEffects,
            ),
            Padding(
              padding: kSettingsRowPadding,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular((outer - 6).clamp(10, 18)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.speed_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l.blurPerformanceNote,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _BlurChoice(
              label: l.blurBottom,
              note: l.blurBottomNote,
              current: prefs.blurBottom,
              onPick: controller.setBlurBottom,
            ),
            _BlurChoice(
              label: l.blurTop,
              note: l.blurTopNote,
              current: prefs.blurTop,
              onPick: controller.setBlurTop,
            ),
            _BlurChoice(
              label: l.blurCovers,
              note: l.blurCoversNote,
              current: prefs.blurCover,
              onPick: controller.setBlurCover,
            ),
          ],
        ),
        SettingsInnerSection(
          icon: Icons.apps_rounded,
          title: l.settingsLauncherIcon,
          children: const [LauncherIconRow()],
        ),
      ],
    );
  }
}

class _PalettePickerRow extends StatelessWidget {
  const _PalettePickerRow({required this.current, required this.onPick});

  final AppPalette current;
  final ValueChanged<AppPalette> onPick;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final note = switch (current) {
      AppPalette.dynamic => l.paletteDynamicNote,
      AppPalette.amoled => l.paletteAmoledNote,
      _ => null,
    };

    (String label, List<Color> dots) meta(AppPalette p) => switch (p) {
      AppPalette.brand => (
        l.paletteBrand,
        [const Color(0xFF141816), const Color(0xFFA2D399), const Color(0xFF81C784)],
      ),
      AppPalette.dynamic => (
        l.paletteDynamic,
        [scheme.surfaceContainerHighest, scheme.primary, scheme.tertiary],
      ),
      AppPalette.mono => (
        l.paletteMono,
        [const Color(0xFF1B1B1B), const Color(0xFFD0D0D0), const Color(0xFF7A7A7A)],
      ),
      AppPalette.amoled => (
        l.paletteAmoled,
        [Colors.black, scheme.primary, const Color(0xFF222222)],
      ),
    };

    return Padding(
      padding: kSettingsRowPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.style_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l.settingsPalette,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 8.0;
              final tileWidth = (constraints.maxWidth - gap) / 2;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final palette in AppPalette.values)
                    SizedBox(
                      width: tileWidth,
                      child: () {
                        final selected = palette == current;
                        final (label, dots) = meta(palette);
                        return PressableScale(
                          minScale: 0.96,
                          onTap: () => onPick(palette),
                          child: AnimatedContainer(
                            duration: Motion.of(context).micro(180),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? scheme.primaryContainer
                                  : scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: selected
                                    ? scheme.primary
                                    : Colors.transparent,
                                width: 1.5,
                              ),
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 24,
                                  height: 16,
                                  child: Stack(
                                    children: [
                                      for (var i = 0; i < dots.length; i++)
                                        Positioned(
                                          left: i * 5.0,
                                          child: Container(
                                            width: 14,
                                            height: 14,
                                            decoration: BoxDecoration(
                                              color: dots[i],
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: selected
                                                    ? scheme.primaryContainer
                                                    : scheme.surface,
                                                width: 1.2,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: selected
                                          ? scheme.onPrimaryContainer
                                          : scheme.onSurface,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }(),
                    ),
                ],
              );
            },
          ),
          if (note != null) ...[
            const SizedBox(height: 8),
            Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SoundPage extends ConsumerWidget {
  const _SoundPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final prefs = ref.watch(prefsProvider);
    final controller = ref.read(prefsProvider.notifier);

    return _Page(
      title: l.settingsSectionSound,
      children: [
        SettingsInnerSection(
          icon: Icons.play_circle_outline_rounded,
          title: l.settingsPlayback,
          children: [
            DiscreteSliderRow<String>(
              icon: Icons.high_quality_rounded,
              label: l.settingsQuality,
              values: const ['auto', 'low', 'normal', 'high', 'lossless'],
              current: prefs.quality,
              labelOf: (value) => switch (value) {
                'auto' => l.qualityAuto,
                'low' => l.qualityLow,
                'normal' => l.qualityNormal,
                'high' => l.qualityHigh,
                _ => l.qualityLossless,
              },
              onPick: controller.setQuality,
            ),
            SwitchRow(
              icon: Icons.linear_scale_rounded,
              label: l.settingsFade,
              value: prefs.fade,
              note: l.settingsFadeNote,
              onChanged: controller.setFade,
            ),
            DiscreteSliderRow<int>(
              icon: Icons.blur_linear_rounded,
              label: l.settingsCrossfade,
              note: l.settingsCrossfadeNote,
              values: const [0, 3, 6, 9, 12],
              current: prefs.crossfadeSeconds,
              labelOf: (value) =>
                  value == 0 ? l.crossfadeOff : l.crossfadeSecondsValue(value),
              onPick: controller.setCrossfadeSeconds,
            ),
            SwitchRow(
              icon: Icons.explicit_rounded,
              label: l.censorBypass,
              value: prefs.censorBypass,
              note: l.censorBypassNote,
              onChanged: controller.setCensorBypass,
            ),
            SwitchRow(
              icon: Icons.open_in_full_rounded,
              label: l.settingsOpenPlayer,
              value: prefs.openPlayerOnPlay,
              note: l.settingsOpenPlayerNote,
              onChanged: controller.setOpenPlayerOnPlay,
            ),
            const PriorityTile(),
            const BlockedArtistsTile(),
          ],
        ),
        const _EqualizerSection(),
      ],
    );
  }
}

class _MiniStatusChip extends StatelessWidget {
  const _MiniStatusChip({
    required this.icon,
    required this.label,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: highlighted
            ? scheme.primaryContainer
            : scheme.surface.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 14,
            color: highlighted
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: highlighted
                    ? scheme.onPrimaryContainer
                    : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EqualizerSection extends ConsumerWidget {
  const _EqualizerSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final prefs = ref.watch(prefsProvider);
    final controller = ref.read(prefsProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final presetLabel = prefs.eqPreset == equalizerCustomId
        ? l.equalizerCustom
        : _presetLabel(l, prefs.eqPreset);

    return SettingsInnerSection(
      icon: Icons.equalizer_rounded,
      title: l.settingsEqualizer,
      children: [
        SwitchRow(
          icon: Icons.equalizer_rounded,
          label: l.equalizerEnabled,
          value: prefs.eqEnabled,
          note: l.equalizerNote,
          onChanged: controller.setEqEnabled,
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          leading: ExpressiveShapeBadge(
            size: 38,
            lobes: 12,
            depth: 0.05,
            backgroundColor: prefs.eqEnabled
                ? scheme.primaryContainer
                : scheme.surfaceContainerHighest,
            child: Icon(
              Icons.tune_rounded,
              size: 19,
              color: prefs.eqEnabled
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
          title: Text(
            l.equalizerTune,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(presetLabel),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => showModalBottomSheet<void>(
            context: context,
            useRootNavigator: true,
            showDragHandle: true,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => const _EqualizerSheet(),
          ),
        ),
      ],
    );
  }
}

class _EqualizerSheet extends ConsumerStatefulWidget {
  const _EqualizerSheet();

  @override
  ConsumerState<_EqualizerSheet> createState() => _EqualizerSheetState();
}

class _EqualizerSheetState extends ConsumerState<_EqualizerSheet> {
  late String _preset;
  late List<double> _gains;
  late double _level;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(prefsProvider);
    _preset = prefs.eqPreset;
    if (_preset == equalizerCustomId) {
      _gains = List.of(prefs.eqCustomGains);
      _level = prefs.eqCustomLevel;
    } else {
      final preset = equalizerPresetById(_preset);
      _gains = List.of(preset.gainsDb);
      _level = preset.preampDb;
    }
  }

  /// Первое движение любого слайдера превращает пресет в свою настройку:
  /// дальше полосы живут отдельно от выбранного пресета.
  void _touch() {
    if (_preset != equalizerCustomId) _preset = equalizerCustomId;
  }

  Future<void> _commitCustom() async {
    if (_preset != equalizerCustomId) return;
    await ref.read(prefsProvider.notifier).setEqCustom(List.of(_gains), _level);
  }

  void _pickPreset(String? id) {
    if (id == null) return;
    final prefs = ref.read(prefsProvider);
    final controller = ref.read(prefsProvider.notifier);
    if (id == equalizerCustomId) {
      setState(() {
        _preset = id;
        _gains = List.of(prefs.eqCustomGains);
        _level = prefs.eqCustomLevel;
      });
    } else {
      final preset = equalizerPresetById(id);
      setState(() {
        _preset = id;
        _gains = List.of(preset.gainsDb);
        _level = preset.preampDb;
      });
    }
    controller.setEqPreset(id);
  }

  Future<void> _openPresetPicker() async {
    final l = AppLocalizations.of(context);
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                l.equalizerPreset,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final id in [
                    equalizerCustomId,
                    for (final preset in equalizerPresets) preset.id,
                  ])
                    ListTile(
                      title: Text(
                        id == equalizerCustomId
                            ? l.equalizerCustom
                            : _presetLabel(l, id),
                      ),
                      trailing: id == _preset
                          ? Icon(
                              Icons.check_rounded,
                              color: Theme.of(context).colorScheme.primary,
                            )
                          : null,
                      onTap: () => Navigator.of(sheetContext).pop(id),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted || picked == null) return;
    _pickPreset(picked);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final prefs = ref.watch(prefsProvider);
    final controller = ref.read(prefsProvider.notifier);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        24 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              ExpressiveShapeBadge(
                size: 40,
                lobes: 9,
                depth: 0.08,
                backgroundColor: prefs.eqEnabled
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.equalizer_rounded,
                  size: 20,
                  color: prefs.eqEnabled
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l.settingsEqualizer,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Switch(
                value: prefs.eqEnabled,
                onChanged: controller.setEqEnabled,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 248,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            decoration: BoxDecoration(
              color: expressiveCardColor(scheme),
              borderRadius: BorderRadius.circular(20),
            ),
            child: _EqualizerSliders(
              gains: _gains,
              level: _level,
              onGain: (index, value) {
                _touch();
                setState(() => _gains[index] = value);
              },
              onLevel: (value) {
                _touch();
                setState(() => _level = value);
              },
              onCommit: _commitCustom,
            ),
          ),
          const SizedBox(height: 12),
          Material(
            color: expressiveCardColor(scheme),
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _openPresetPicker,
              child: SizedBox(
                height: 56,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Icon(Icons.tune_rounded, size: 18, color: scheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _preset == equalizerCustomId
                              ? l.equalizerCustom
                              : _presetLabel(l, _preset),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Icon(Icons.expand_more_rounded),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Слайдеры: уровень слева и десять полос; значение сверху, частота снизу.
class _EqualizerSliders extends StatelessWidget {
  const _EqualizerSliders({
    required this.gains,
    required this.level,
    required this.onGain,
    required this.onLevel,
    required this.onCommit,
  });

  final List<double> gains;
  final double level;
  final void Function(int index, double value) onGain;
  final ValueChanged<double> onLevel;
  final VoidCallback onCommit;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _VerticalBand(
          label: l.equalizerLevel,
          value: level,
          onChanged: onLevel,
          onCommit: onCommit,
        ),
        for (var i = 0; i < gains.length; i++)
          _VerticalBand(
            label: _hzLabel(equalizerBandHz[i]),
            value: gains[i],
            onChanged: (value) => onGain(i, value),
            onCommit: onCommit,
          ),
      ],
    );
  }
}

class _VerticalBand extends StatelessWidget {
  const _VerticalBand({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.onCommit,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final VoidCallback onCommit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final clamped = value.clamp(-12.0, 12.0).toDouble();
    return Expanded(
      child: Column(
        children: [
          SizedBox(
            height: 18,
            child: Text(
              _dbLabel(clamped),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: RotatedBox(
              quarterTurns: 3,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                  showValueIndicator: ShowValueIndicator.never,
                ),
                child: Slider(
                  value: clamped,
                  min: -12,
                  max: 12,
                  divisions: 48,
                  onChanged: onChanged,
                  onChangeEnd: (_) => onCommit(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 16,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _dbLabel(double value) {
  if (value.abs() < 0.05) return '0';
  final rounded = value.round();
  return rounded > 0 ? '+$rounded' : '$rounded';
}

String _hzLabel(double hz) {
  if (hz >= 1000) {
    final k = hz / 1000;
    return '${k % 1 == 0 ? k.toInt() : k.toStringAsFixed(1)}k';
  }
  return hz.toInt().toString();
}

String _presetLabel(AppLocalizations l, String id) => switch (id) {
  'bass' => l.eqPresetBass,
  'treble' => l.eqPresetTreble,
  'rock' => l.eqPresetRock,
  'electronic' => l.eqPresetElectronic,
  'pop' => l.eqPresetPop,
  'vocal' => l.eqPresetVocal,
  'acoustic' => l.eqPresetAcoustic,
  _ => l.eqPresetFlat,
};

class _KaraokeSettingsPage extends ConsumerWidget {
  const _KaraokeSettingsPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final prefs = ref.watch(prefsProvider);
    final controller = ref.read(prefsProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return _Page(
      title: l.settingsSectionKaraoke,
      children: [
        KaraokeLivePreview(prefs: prefs),
        SettingsInnerSection(
          icon: Icons.tune_rounded,
          title: l.settingsSectionKaraoke,
          children: [
            ChoiceRow<LyricsSize>(
              icon: Icons.format_size_rounded,
              label: l.lyricsSize,
              values: LyricsSize.values,
              current: prefs.lyricsSize,
              labelOf: (value) => switch (value) {
                LyricsSize.small => l.lyricsSizeSmall,
                LyricsSize.normal => l.lyricsSizeNormal,
                LyricsSize.large => l.lyricsSizeLarge,
              },
              onPick: controller.setLyricsSize,
            ),
            ChoiceRow<LyricsAlign>(
              icon: Icons.format_align_center_rounded,
              label: l.lyricsAlign,
              values: LyricsAlign.values,
              current: prefs.lyricsAlign,
              columns: 2,
              labelOf: (value) => value == LyricsAlign.start
                  ? l.lyricsAlignStart
                  : l.lyricsAlignCenter,
              onPick: controller.setLyricsAlign,
            ),
            ChoiceRow<LyricsFillStyle>(
              icon: Icons.auto_fix_high_rounded,
              label: l.lyricsFillStyle,
              values: LyricsFillStyle.values,
              current: prefs.lyricsFillStyle,
              labelOf: (value) => switch (value) {
                LyricsFillStyle.sweep => l.lyricsFillSweep,
                LyricsFillStyle.glow => l.lyricsFillGlow,
                LyricsFillStyle.highlight => l.lyricsFillHighlight,
              },
              onPick: controller.setLyricsFillStyle,
            ),
            ChoiceRow<LyricsSpacing>(
              icon: Icons.format_line_spacing_rounded,
              label: l.lyricsSpacing,
              values: LyricsSpacing.values,
              current: prefs.lyricsSpacing,
              labelOf: (value) => switch (value) {
                LyricsSpacing.compact => l.lyricsSpacingCompact,
                LyricsSpacing.normal => l.lyricsSpacingNormal,
                LyricsSpacing.relaxed => l.lyricsSpacingRelaxed,
              },
              onPick: controller.setLyricsSpacing,
            ),
            SwitchRow(
              icon: Icons.opacity_rounded,
              label: l.lyricsDim,
              value: prefs.lyricsDimOthers,
              onChanged: controller.setLyricsDim,
            ),
            SwitchRow(
              icon: Icons.blur_on_rounded,
              label: l.lyricsBlurBg,
              note: l.lyricsBlurBgNote,
              value: prefs.lyricsBlurBackground,
              onChanged: controller.setLyricsBlurBackground,
            ),
            const LyricsOffsetRow(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 8,
                depth: 0.07,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.library_music_outlined,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.settingsLyricsSource,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.settingsLyricsSourceNote),
            ),
          ],
        ),
      ],
    );
  }
}

class _StoragePage extends ConsumerWidget {
  const _StoragePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final prefs = ref.watch(prefsProvider);
    final controller = ref.read(prefsProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final limitGb = prefs.downloadLimitBytes == null
        ? 0
        : (prefs.downloadLimitBytes! / (1024 * 1024 * 1024)).round();

    return _Page(
      title: l.settingsSectionStorage,
      children: [
        SettingsInnerSection(
          icon: Icons.cached_rounded,
          title: l.settingsStorage,
          children: const [CacheTile()],
        ),
        SettingsInnerSection(
          icon: Icons.download_rounded,
          title: l.settingsDownloads,
          children: [
            const DownloadsTile(),
            SwitchRow(
              icon: Icons.offline_pin_rounded,
              label: l.downloadsAutoLikes,
              value: prefs.autoDownloadLikes,
              note: l.downloadsAutoLikesNote,
              onChanged: (value) async {
                await controller.setAutoDownloadLikes(value);
                if (!context.mounted) return;
                final downloads = ref.read(downloadControllerProvider.notifier);
                if (value) {
                  unawaited(downloads.kickAutoDownloads());
                } else {
                  unawaited(downloads.cancelAutoQueue());
                }
              },
            ),
            if (prefs.autoDownloadLikes && !prefs.autoDownloadAllApproved)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                leading: ExpressiveShapeBadge(
                  size: 38,
                  lobes: 8,
                  depth: 0.07,
                  backgroundColor: scheme.primaryContainer,
                  child: Icon(
                    Icons.playlist_add_check_rounded,
                    size: 19,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                title: Text(
                  l.downloadsDownloadAll,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(l.downloadsDownloadAllNote),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  await controller.setAutoDownloadAllApproved(true);
                  if (!context.mounted) return;
                  unawaited(
                    ref
                        .read(downloadControllerProvider.notifier)
                        .kickAutoDownloads(),
                  );
                },
              ),
            SwitchRow(
              icon: Icons.wifi_rounded,
              label: l.downloadsWifiOnly,
              value: prefs.autoDownloadWifiOnly,
              note: l.downloadsWifiOnlyNote,
              onChanged: (value) async {
                await controller.setAutoDownloadWifiOnly(value);
                if (!context.mounted) return;
                await ref
                    .read(downloadControllerProvider.notifier)
                    .rescheduleAutoDownloads();
              },
            ),
            DiscreteSliderRow<int>(
              icon: Icons.folder_zip_rounded,
              label: l.downloadsLimit,
              // «Без лимита» — правый край шкалы: больше места, чем 20 ГБ.
              values: const [2, 5, 10, 20, 0],
              current: limitGb,
              labelOf: (gb) =>
                  gb == 0 ? l.downloadsUnlimited : l.downloadsGb(gb),
              note: l.downloadsLimitNote,
              onPick: (gb) => controller.setDownloadLimitBytes(
                gb == 0 ? null : gb * 1024 * 1024 * 1024,
              ),
            ),
            ChoiceRow<String>(
              icon: Icons.high_quality_rounded,
              label: l.downloadsQuality,
              values: const ['low', 'normal', 'high'],
              current: prefs.autoDownloadQuality,
              columns: 3,
              labelOf: (quality) => switch (quality) {
                'low' => l.qualityLow,
                'high' => l.qualityHigh,
                _ => l.qualityNormal,
              },
              note: l.downloadsQualityNote,
              onPick: controller.setAutoDownloadQuality,
            ),
            const DeleteDownloadsTile(),
          ],
        ),
        SettingsInnerSection(
          icon: Icons.dns_rounded,
          title: l.settingsData,
          children: [
            const DatabaseTile(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 8,
                depth: 0.07,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.terminal_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.settingsLogs,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push(Routes.logs),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 8,
                depth: 0.07,
                backgroundColor: scheme.errorContainer,
                child: Icon(
                  Icons.restart_alt_rounded,
                  size: 19,
                  color: scheme.onErrorContainer,
                ),
              ),
              title: Text(
                l.settingsReset,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () => _confirmReset(context, ref),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _confirmReset(BuildContext context, WidgetRef ref) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showExpressiveConfirmDialog(
      context,
      icon: Icons.restart_alt_rounded,
      title: l.settingsReset,
      message: l.settingsResetQuestion,
      cancelLabel: l.commonCancel,
      confirmLabel: l.settingsReset,
    );
    if (!confirmed) return;
    await ref.read(prefsProvider.notifier).reset();
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l.settingsResetDone)));
    }
  }
}

class _ImportPage extends ConsumerStatefulWidget {
  const _ImportPage();

  @override
  ConsumerState<_ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<_ImportPage> {
  final TextEditingController _linkController = TextEditingController();
  bool _busyLink = false;
  bool _syncingYandex = false;
  bool _disposed = false;
  int _done = 0;
  int _total = 0;
  String? _linkError;

  @override
  void dispose() {
    _disposed = true;
    _linkController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _linkController.text = text;
    _linkController.selection = TextSelection.collapsed(offset: text.length);
    setState(() => _linkError = null);
  }

  Future<void> _runLinkImport() async {
    if (_busyLink) return;
    final l = AppLocalizations.of(context);
    final rawLink = _linkController.text.trim();
    if (rawLink.isEmpty) {
      setState(() => _linkError = l.importLinkEmpty);
      return;
    }
    FocusScope.of(context).unfocus();
    final messenger = ScaffoldMessenger.of(context);
    final services = ref.read(appServicesProvider);
    final yandex = ref.read(yandexSourceProvider);
    final rawSc = services.registry.byId(SourceId.soundcloud);
    final soundCloud = rawSc is SoundCloudSource ? rawSc : null;
    final yandexReady = yandex != null && yandex.auth.isReady;
    final importer = TrackListImporter(
      yandex: yandexReady ? yandex : null,
      soundCloud: soundCloud,
      db: services.db,
    );

    setState(() {
      _busyLink = true;
      _linkError = null;
      _done = 0;
      _total = 0;
    });
    try {
      final outcome = await importer.importLink(
        rawLink,
        isCancelled: () => _disposed || !mounted,
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
      );
      if (!mounted) return;
      switch (outcome) {
        case LinkImportInvalid():
          setState(() {
            _busyLink = false;
            _linkError = l.importLinkFailed;
          });
        case LinkImportNoSources():
          setState(() {
            _busyLink = false;
            _linkError = l.importYandexRequired;
          });
        case LinkImportOpenYandex(:final playlistId):
          setState(() => _busyLink = false);
          context.push(Routes.playlist(playlistId));
        case LinkImportCompleted(:final result):
          setState(() => _busyLink = false);
          ref.invalidate(playlistsProvider);
          messenger.showSnackBar(
            SnackBar(
              content: Text(l.importDone(result.matched, result.skipped, 1)),
            ),
          );
          if (result.playlistId != null) {
            _linkController.clear();
            context.push(Routes.playlist(result.playlistId!));
          }
      }
    } on Object {
      if (mounted) {
        setState(() {
          _busyLink = false;
          _linkError = l.importFailed;
        });
      }
    }
  }

  Future<void> _openListImport() async {
    final result = await showTrackListImportSheet(context, byLink: false);
    if (!mounted) return;
    ref.invalidate(playlistsProvider);
    if (result?.playlistId != null) {
      context.push(Routes.playlist(result!.playlistId!));
    }
  }

  Future<void> _syncYandexAccount() async {
    final auth = ref.read(yandexAuthStateProvider).value;
    if (auth is! AuthReady) {
      await showYandexLogin(context, ref);
      return;
    }
    if (_syncingYandex) return;
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _syncingYandex = true);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l.collectionImporting)));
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
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(l.collectionImportedPlaylists(lists))),
        );
    } on Object catch (error) {
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(l.collectionImportFailed('$error'))),
        );
    } finally {
      if (mounted) setState(() => _syncingYandex = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final auth = ref.watch(yandexAuthStateProvider).value;
    final yandexReady = auth is AuthReady;
    final playlistsAsync = ref.watch(playlistsProvider);
    final recentLocal = (playlistsAsync.asData?.value ?? const [])
        .where(
          (p) =>
              p.effectiveKind == 'local' ||
              p.id.startsWith('list:') ||
              p.id.startsWith('pl_list_'),
        )
        .take(5)
        .toList(growable: false);
    final cornerRadius = ref.watch(prefsProvider.select((p) => p.corner.radius));

    return _Page(
      title: l.importTitle,
      children: [
        SettingsInnerSection(
          icon: Icons.link_rounded,
          title: l.importLinkTitle,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _linkController,
                    enabled: !_busyLink,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.go,
                    onChanged: (_) => setState(() => _linkError = null),
                    onSubmitted: (_) => _runLinkImport(),
                    decoration: InputDecoration(
                      hintText: 'https://open.spotify.com/playlist/...',
                      filled: true,
                      fillColor: scheme.surfaceContainerHighest.withValues(
                        alpha: 0.72,
                      ),
                      prefixIcon: const Icon(Icons.link_rounded),
                      suffixIcon: _linkController.text.isEmpty
                          ? TextButton.icon(
                              onPressed: _busyLink
                                  ? null
                                  : _pasteFromClipboard,
                              icon: const Icon(
                                Icons.content_paste_rounded,
                                size: 17,
                              ),
                              label: Text(l.importPaste),
                            )
                          : IconButton(
                              onPressed: _busyLink
                                  ? null
                                  : () {
                                      _linkController.clear();
                                      setState(() => _linkError = null);
                                    },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                          cornerRadius.clamp(14.0, 22.0),
                        ),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SelectPillStrip(
                    padding: EdgeInsets.zero,
                    spacing: 6,
                    pills: [
                      _ImportPlatformBadge(
                        icon: Icons.graphic_eq_rounded,
                        label: 'Spotify',
                      ),
                      _ImportPlatformBadge(
                        icon: Icons.cloud_rounded,
                        label: l.waveModeSoundCloud,
                      ),
                      _ImportPlatformBadge(
                        icon: Icons.music_note_rounded,
                        label: l.sourceYandex,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l.importLinkNote,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (_busyLink) ...[
                    const SizedBox(height: 12),
                    WavyProgress(
                      value: _total == 0 ? 0 : _done / _total,
                      playing: true,
                      height: 12,
                      stroke: 4,
                      amplitude: 2.5,
                    ),
                    if (_total > 0) ...[
                      const SizedBox(height: 6),
                      Text(
                        l.importMatched(_done, (_total - _done).clamp(0, _total)),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ],
                  if (_linkError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _linkError!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _busyLink ? null : _runLinkImport,
                    icon: const Icon(Icons.playlist_add_check_rounded),
                    label: Text(l.importListAction),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsInnerSection(
          icon: Icons.swap_horiz_rounded,
          title: l.importOtherMethods,
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              leading: ExpressiveShapeBadge(
                size: 40,
                lobes: 8,
                depth: 0.09,
                backgroundColor: scheme.primaryContainer,
                child: Icon(
                  Icons.format_list_bulleted_rounded,
                  size: 20,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              title: Text(
                l.importList,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.importListFormat),
              trailing: Icon(
                Icons.chevron_right_rounded,
                color: scheme.onSurfaceVariant,
              ),
              onTap: _openListImport,
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              leading: ExpressiveShapeBadge(
                size: 40,
                lobes: 10,
                depth: 0.08,
                backgroundColor: scheme.secondaryContainer,
                child: Icon(
                  Icons.cloud_download_outlined,
                  size: 20,
                  color: scheme.onSecondaryContainer,
                ),
              ),
              title: Text(
                l.collectionImportPlaylists,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                yandexReady ? l.importSyncYandexHint : l.importYandexRequired,
              ),
              trailing: _syncingYandex
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      Icons.chevron_right_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
              onTap: _syncingYandex ? null : _syncYandexAccount,
            ),
          ],
        ),
        if (recentLocal.isNotEmpty)
          SettingsInnerSection(
            icon: Icons.queue_music_rounded,
            title: l.importRecentPlaylists,
            children: [
              for (final playlist in recentLocal)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 2,
                  ),
                  leading: playlist.coverUrl != null &&
                          playlist.coverUrl!.isNotEmpty
                      ? TrackCover(
                          url: playlist.coverUrl,
                          size: 42,
                          radius: (cornerRadius * 0.45).clamp(8.0, 14.0),
                        )
                      : ExpressiveShapeBadge(
                          size: 42,
                          lobes: 8,
                          depth: 0.08,
                          backgroundColor: scheme.surfaceContainerHighest,
                          child: Icon(
                            Icons.queue_music_rounded,
                            size: 20,
                            color: scheme.primary,
                          ),
                        ),
                  title: Text(
                    playlist.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(l.commonTrackCount(playlist.trackCount)),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                  onTap: () => context.push(Routes.playlist(playlist.id)),
                ),
            ],
          ),
      ],
    );
  }
}

class _ImportPlatformBadge extends StatelessWidget {
  const _ImportPlatformBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.primary),
          const SizedBox(width: 5),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountPage extends ConsumerWidget {
  const _AccountPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final auth =
        ref.watch(yandexAuthStateProvider).value ?? const AuthUnknown();
    final account = auth is AuthReady ? auth : null;
    final ready = account != null;
    final liked = ref.watch(collectionProvider(CollectionKind.liked)).value;
    final disliked = ref
        .watch(collectionProvider(CollectionKind.disliked))
        .value;
    final playlists = ref.watch(playlistsProvider).value;
    final services = ref.read(appServicesProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = kKeyboardTestTheme
        ? 26.0
        : Motion.of(context).prefs.corner.radius.clamp(16.0, 26.0);
    final stats = [
      (label: l.collectionLiked, value: '${liked?.length ?? 0}'),
      (label: l.collectionDisliked, value: '${disliked?.length ?? 0}'),
      (label: l.collectionPlaylists, value: '${playlists?.length ?? 0}'),
    ];

    return _Page(
      title: l.settingsSectionAccount,
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 2),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: expressiveCardColor(scheme),
            borderRadius: BorderRadius.circular(outer),
            border: Border.all(
              color: ready
                  ? scheme.primary.withValues(alpha: 0.25)
                  : scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _YandexAvatar(url: account?.avatarUrl),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          account?.login ?? l.sourceYandex,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 5),
                        _MiniStatusChip(
                          icon: ready
                              ? Icons.check_circle_rounded
                              : Icons.info_outline_rounded,
                          label: account == null
                              ? l.authNotSignedIn
                              : (account.hasPlus ? l.accountPlus : l.accountFree),
                          highlighted: ready,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (ready)
                    OutlinedButton.icon(
                      onPressed: () async {
                        await services.yandexAuth?.logout();
                        if (!context.mounted) return;
                        ref.invalidate(collectionProvider);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(l.settingsSignedOut)),
                        );
                      },
                      style: _heroButtonStyle(context),
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: Text(l.accountSignOut),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: () => showYandexLogin(context, ref),
                      style: _heroButtonStyle(context),
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: Text(l.accountSignIn),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (var i = 0; i < stats.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: 0.72,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              stats[i].value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              stats[i].label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        SettingsInnerSection(
          icon: Icons.hub_outlined,
          title: l.accountServices,
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 9,
                depth: 0.08,
                backgroundColor: ready
                    ? scheme.primaryContainer
                    : scheme.errorContainer,
                child: Icon(
                  Icons.music_note_rounded,
                  size: 19,
                  color: ready
                      ? scheme.onPrimaryContainer
                      : scheme.onErrorContainer,
                ),
              ),
              title: Text(
                l.sourceYandex,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(ready ? l.accountConnected : l.authNotSignedIn),
              trailing: Icon(
                ready
                    ? Icons.check_circle_rounded
                    : Icons.error_outline_rounded,
                color: ready ? scheme.primary : scheme.error,
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 8,
                depth: 0.07,
                backgroundColor: scheme.primaryContainer,
                child: Icon(
                  Icons.cloud_rounded,
                  size: 19,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              title: Text(
                l.waveModeSoundCloud,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.accountSoundCloudNote),
              trailing: Icon(Icons.check_circle_rounded, color: scheme.primary),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 12,
                depth: 0.05,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.lyrics_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.settingsLyricsSource,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.settingsLyricsSourceNote),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 6,
                depth: 0.09,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.settingsAiFilter,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.settingsAiFilterSource),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 4,
                depth: 0.14,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.explicit_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.settingsCensorSource,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.censorBypassNote),
            ),
          ],
        ),
      ],
    );
  }
}

class _YandexAvatar extends StatelessWidget {
  const _YandexAvatar({this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fallback = RepaintBoundary(
      child: ClipPath(
        clipper: const CookieClipper(),
        child: Container(
          width: 62,
          height: 62,
          color: scheme.primary.withValues(alpha: 0.22),
          child: Icon(Icons.person_rounded, size: 34, color: scheme.primary),
        ),
      ),
    );
    final source = url;
    if (source == null || source.isEmpty) return fallback;
    return RepaintBoundary(
      child: ClipPath(
        clipper: const CookieClipper(),
        child: Image.network(
          source,
          width: 62,
          height: 62,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback,
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : fallback,
        ),
      ),
    );
  }
}

/// Компактный стиль M3-кнопки (40 dp) для карточек-шапок в настройках:
/// тема задаёт крупный размер 52 dp, и рядом с заголовком кнопка перетягивает ряд.
ButtonStyle _heroButtonStyle(BuildContext context) => ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  textStyle: WidgetStatePropertyAll(
    Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
  ),
);

class _AboutPage extends ConsumerStatefulWidget {
  const _AboutPage();

  @override
  ConsumerState<_AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends ConsumerState<_AboutPage> {
  late final Future<String> _version = MimikoPlatform.appVersion();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final prefs = ref.watch(prefsProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = kKeyboardTestTheme
        ? 26.0
        : prefs.corner.radius.clamp(16.0, 26.0);
    final check = Icon(Icons.check_circle_rounded, color: scheme.primary);

    return _Page(
      title: l.settingsSectionAbout,
      children: [
        FutureBuilder<String>(
          future: _version,
          builder: (context, snapshot) {
            final version = snapshot.data;
            final versionText = version == null || version.isEmpty
                ? '…'
                : l.settingsVersion(version);
            return Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
              decoration: BoxDecoration(
                color: expressiveCardColor(scheme),
                borderRadius: BorderRadius.circular(outer),
              ),
              child: Column(
                children: [
                  SizedBox.square(
                    dimension: 84,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        ExpressiveShapeBadge(
                          size: 84,
                          lobes: 9,
                          depth: 0.08,
                          backgroundColor: scheme.primaryContainer.withValues(
                            alpha: 0.55,
                          ),
                          child: const SizedBox.shrink(),
                        ),
                        ClipOval(
                          child: Image.asset(
                            prefs.launcherIcon.asset,
                            width: 60,
                            height: 60,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    l.appTitle,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: SelectPillStrip(
                      padding: EdgeInsets.zero,
                      spacing: 6,
                      pills: [
                        _MiniStatusChip(
                          icon: Icons.verified_rounded,
                          label: versionText,
                          highlighted: true,
                        ),
                        const _MiniStatusChip(
                          icon: Icons.phone_android_rounded,
                          label: 'MD3 Expressive',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l.settingsAboutNote,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () => launchUrl(
                            Uri.parse('https://github.com/krinix1337'),
                            mode: LaunchMode.externalApplication,
                          ),
                          style: _heroButtonStyle(context),
                          icon: const Icon(Icons.code_rounded, size: 17),
                          label: const Text(
                            'GitHub',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => launchUrl(
                            Uri.parse(
                              'https://github.com/${GithubUpdater.repository}',
                            ),
                            mode: LaunchMode.externalApplication,
                          ),
                          style: _heroButtonStyle(context),
                          icon: const Icon(Icons.source_rounded, size: 17),
                          label: Text(
                            l.aboutRepository,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        SettingsInnerSection(
          icon: Icons.hub_outlined,
          title: l.aboutSources,
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 8,
                depth: 0.07,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.music_note_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.sourceYandex,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.aboutYandexNote),
              trailing: ref.watch(yandexReadyProvider) ? check : null,
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 9,
                depth: 0.07,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.cloud_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.waveModeSoundCloud,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.accountSoundCloudNote),
              trailing: check,
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 6,
                depth: 0.09,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.folder_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.collectionFiles,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.collectionLocalTag),
              trailing: check,
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 12,
                depth: 0.05,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.lyrics_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.settingsLyricsSource,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(l.settingsLyricsSourceNote),
              trailing: check,
            ),
          ],
        ),
        SettingsInnerSection(
          icon: Icons.filter_alt_outlined,
          title: l.settingsData,
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 9,
                depth: 0.08,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.auto_awesome_outlined,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.settingsAiFilter,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: const Text('github.com/alexeyfv/slopless · GPL-3.0'),
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => launchUrl(
                Uri.parse('https://github.com/alexeyfv/slopless'),
                mode: LaunchMode.externalApplication,
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: ExpressiveShapeBadge(
                size: 38,
                lobes: 4,
                depth: 0.14,
                backgroundColor: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.explicit_outlined,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              title: Text(
                l.settingsCensorSource,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: const Text('github.com/Hazzz895/FckCensorData'),
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => launchUrl(
                Uri.parse('https://github.com/Hazzz895/FckCensorData'),
                mode: LaunchMode.externalApplication,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _UpdatesPage extends ConsumerStatefulWidget {
  const _UpdatesPage();

  @override
  ConsumerState<_UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends ConsumerState<_UpdatesPage> {
  final GithubUpdater _updater = GithubUpdater();
  CancelToken? _cancelToken;
  String _version = '';
  bool _checking = false;
  bool _downloading = false;
  bool _upToDate = false;
  double _progress = 0;
  UpdateRelease? _latest;
  UpdateRelease? _release;
  UpdateFailure? _failure;
  String? _downloadedPath;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    final version = await MimikoPlatform.appVersion();
    if (!mounted) return;
    setState(() => _version = version);
    await _check(silent: true);
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _updater.dispose();
    super.dispose();
  }

  Future<void> _openExternalHttps(String? raw) async {
    if (raw == null) return;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _show(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  String? _failureText(AppLocalizations l) => switch (_failure) {
    null => null,
    UpdateFailure.unauthorized => l.updatesErrorUnauthorized,
    UpdateFailure.notFound => l.updatesErrorNotFound,
    UpdateFailure.noAsset => l.updatesErrorNoAsset,
    UpdateFailure.noDigest => l.updatesErrorNoDigest,
    UpdateFailure.checksum => l.updatesErrorChecksum,
    UpdateFailure.network => l.updatesErrorNetwork,
    UpdateFailure.unknown => l.updatesErrorUnknown,
  };

  Future<void> _check({bool silent = false}) async {
    if (_checking || _downloading) return;
    final l = AppLocalizations.of(context);
    setState(() {
      _checking = true;
      _failure = null;
      _latest = null;
      _release = null;
      _upToDate = false;
      _downloadedPath = null;
    });
    try {
      var version = _version;
      if (version.isEmpty) {
        version = await MimikoPlatform.appVersion();
        if (mounted) setState(() => _version = version);
      }
      if (version.isEmpty) {
        throw const UpdateException(UpdateFailure.unknown);
      }
      final latest = await _updater.latest();
      if (!mounted) return;
      final release = latest != null && latest.isNewerThan(version)
          ? latest
          : null;
      final cached = release != null
          ? await GithubUpdater.findDownloaded(release)
          : null;
      if (!mounted) return;
      setState(() {
        _latest = latest;
        _release = release;
        _upToDate = release == null;
        _downloadedPath = cached?.path;
      });
    } on UpdateException catch (error) {
      if (!mounted) return;
      final kind = error.kind;
      setState(() => _failure = kind);
      if (!silent) _show(_failureText(l) ?? l.updatesErrorUnknown);
    } catch (_) {
      if (!mounted) return;
      setState(() => _failure = UpdateFailure.unknown);
      if (!silent) _show(l.updatesErrorUnknown);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// Переустановка текущей версии: тот же APK из последнего релиза
  /// скачивается заново после подтверждения. Данные приложения остаются.
  Future<void> _reinstall(UpdateRelease latest) async {
    final l = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.restart_alt_rounded),
        title: Text(l.updatesReinstallTitle(latest.version)),
        content: Text(l.updatesReinstallConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l.updatesReinstall),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _downloadAndInstall(target: latest, reuseCached: false);
  }

  Future<void> _downloadAndInstall({
    UpdateRelease? target,
    bool reuseCached = true,
  }) async {
    final release = target ?? _release;
    if (release == null) return;
    final l = AppLocalizations.of(context);
    setState(() {
      _downloading = true;
      _progress = 0;
      _failure = null;
      _downloadedPath = null;
    });
    final cancel = CancelToken();
    _cancelToken = cancel;
    try {
      final file = await _updater.download(
        release: release,
        cancelToken: cancel,
        reuseCached: reuseCached,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _progress = total > 0 ? received / total : 0;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _downloadedPath = file.path;
      });
      await _install();
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        if (mounted) {
          setState(() {
            _downloading = false;
            _progress = 0;
          });
        }
      } else {
        _fail(UpdateFailure.network, l);
      }
    } on UpdateException catch (error) {
      _fail(error.kind, l);
    } catch (_) {
      _fail(UpdateFailure.unknown, l);
    } finally {
      if (mounted && _downloading) {
        setState(() {
          _downloading = false;
          _progress = 0;
        });
      }
      _cancelToken = null;
    }
  }

  Future<void> _install() async {
    final path = _downloadedPath;
    if (path == null) return;
    final started = await MimikoPlatform.installApk(path);
    if (!mounted) return;
    if (!started) {
      _show(AppLocalizations.of(context).updatesInstallPermission);
    }
  }

  void _cancelDownload() {
    _cancelToken?.cancel();
  }

  void _fail(UpdateFailure kind, AppLocalizations l) {
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _progress = 0;
      _failure = kind;
    });
    _show(_failureText(l) ?? l.updatesErrorUnknown);
  }

  Future<void> _showNotes(UpdateRelease release) async {
    final notes = release.notes;
    if (notes == null || notes.isEmpty) return;
    // Заголовок шторки уже говорит «Что нового»; первый такой же заголовок
    // из тела релиза убираем, чтобы не дублировать.
    final body = notes.replaceFirst(
      RegExp(r"^\s*##\s+(Что нового|What's new)\s*\n+", caseSensitive: false),
      '',
    );
    await Navigator.of(context, rootNavigator: true).push(
      slideUpRoute(_ReleaseNotesPage(version: release.version, body: body)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = kKeyboardTestTheme
        ? 26.0
        : Motion.of(context).prefs.corner.radius.clamp(16.0, 26.0);
    final failure = _failureText(l);
    final release = _release;
    final action = _downloadedPath != null
        ? _install
        : () => _downloadAndInstall();
    final actionLabel = _downloading
        ? l.updatesDownloading((_progress * 100).round())
        : _downloadedPath != null
        ? l.updatesInstall
        : l.updatesDownload;
    final latest = _latest;
    final versionLabel = _version.isEmpty ? '…' : l.settingsVersion(_version);
    final heroStatus = _checking
        ? l.updatesChecking
        : release != null
        ? l.updatesAvailable(release.version)
        : _upToDate
        ? l.updatesUpToDate
        : failure ?? l.updatesNotChecked;
    final hasError = failure != null && release == null && !_upToDate;
    final badgeBg = hasError
        ? scheme.errorContainer
        : release != null
        ? scheme.primaryContainer
        : _upToDate
        ? scheme.secondaryContainer
        : scheme.surfaceContainerHighest;
    final badgeFg = hasError
        ? scheme.onErrorContainer
        : release != null
        ? scheme.onPrimaryContainer
        : _upToDate
        ? scheme.onSecondaryContainer
        : scheme.primary;
    final heroIcon = hasError
        ? Icons.error_outline_rounded
        : release != null
        ? Icons.system_update_rounded
        : _upToDate
        ? Icons.verified_rounded
        : Icons.update_rounded;

    return _Page(
      title: l.updatesTitle,
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: release != null
                ? Color.lerp(
                    scheme.primaryContainer,
                    expressiveCardColor(scheme),
                    0.68,
                  )
                : expressiveCardColor(scheme),
            borderRadius: BorderRadius.circular(outer),
            border: release != null
                ? Border.all(
                    color: scheme.primary.withValues(alpha: 0.35),
                  )
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ExpressiveShapeBadge(
                    size: 58,
                    lobes: 9,
                    depth: 0.08,
                    backgroundColor: badgeBg,
                    child: _checking
                        ? ExpressiveLoader(size: 26, color: badgeFg)
                        : Icon(heroIcon, size: 28, color: badgeFg),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          heroStatus,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: hasError
                                ? scheme.error
                                : scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 6),
                        _MiniStatusChip(
                          icon: Icons.tag_rounded,
                          label: versionLabel,
                          highlighted: _upToDate || release != null,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _checking || _downloading
                          ? null
                          : () => _check(),
                      style: _heroButtonStyle(context),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(l.updatesCheckShort),
                    ),
                  ),
                  if (release != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _downloading ? null : action,
                        style: _heroButtonStyle(context),
                        icon: Icon(
                          _downloading
                              ? Icons.downloading_rounded
                              : _downloadedPath != null
                              ? Icons.system_update_alt_rounded
                              : Icons.download_rounded,
                          size: 18,
                        ),
                        label: Text(
                          actionLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (_downloading && release != null) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: WavyProgress(
                        value: _progress,
                        playing: true,
                        height: 12,
                        stroke: 4,
                        amplitude: 2.5,
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _cancelDownload,
                      child: Text(l.updatesCancel),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (failure != null ||
            release != null ||
            latest != null ||
            (!_checking && !_upToDate))
          SettingsInnerSection(
            icon: Icons.system_update_rounded,
            title: l.updatesReleases,
          children: [
            if (failure != null)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                leading: ExpressiveShapeBadge(
                  size: 38,
                  lobes: 8,
                  depth: 0.08,
                  backgroundColor: scheme.errorContainer,
                  child: Icon(
                    Icons.error_outline_rounded,
                    size: 19,
                    color: scheme.onErrorContainer,
                  ),
                ),
                title: Text(
                  failure,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (release != null) ...[
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                leading: ExpressiveShapeBadge(
                  size: 38,
                  lobes: 12,
                  depth: 0.05,
                  backgroundColor: scheme.primaryContainer,
                  child: Icon(
                    Icons.new_releases_outlined,
                    size: 19,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                title: Text(
                  l.updatesAvailable(release.version),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  '${release.assetName} · '
                  '${l.updatesSize(GithubUpdater.formatMb(release.size))}',
                ),
              ),
              if (release.notes != null && release.notes!.isNotEmpty)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  leading: ExpressiveShapeBadge(
                    size: 38,
                    lobes: 9,
                    depth: 0.07,
                    backgroundColor: scheme.surfaceContainerHighest,
                    child: Icon(
                      Icons.article_outlined,
                      size: 19,
                      color: scheme.primary,
                    ),
                  ),
                  title: Text(
                    l.updatesWhatsNew(release.version),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: () => _showNotes(release),
                ),
              if (release.webUrl != null)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  leading: ExpressiveShapeBadge(
                    size: 38,
                    lobes: 6,
                    depth: 0.09,
                    backgroundColor: scheme.surfaceContainerHighest,
                    child: Icon(
                      Icons.open_in_new_rounded,
                      size: 19,
                      color: scheme.primary,
                    ),
                  ),
                  title: Text(
                    l.updatesOpenGithub,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () => _openExternalHttps(release.webUrl),
                ),
              if (_downloadedPath != null && !_downloading)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  leading: ExpressiveShapeBadge(
                    size: 38,
                    lobes: 8,
                    depth: 0.07,
                    backgroundColor: scheme.primaryContainer,
                    child: Icon(
                      Icons.verified_rounded,
                      size: 19,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  title: Text(
                    l.updatesReady,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ] else if (latest != null) ...[
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                leading: ExpressiveShapeBadge(
                  size: 38,
                  lobes: 9,
                  depth: 0.08,
                  backgroundColor: scheme.primaryContainer,
                  child: Icon(
                    Icons.history_rounded,
                    size: 19,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                title: Text(
                  l.updatesLatestRelease(latest.version),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  '${latest.assetName} · '
                  '${l.updatesSize(GithubUpdater.formatMb(latest.size))}',
                ),
              ),
              if (_upToDate)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      leading: ExpressiveShapeBadge(
                        size: 38,
                        lobes: 8,
                        depth: 0.07,
                        backgroundColor: scheme.surfaceContainerHighest,
                        child: Icon(
                          Icons.restart_alt_rounded,
                          size: 19,
                          color: scheme.primary,
                        ),
                      ),
                      title: Text(
                        _downloading
                            ? l.updatesDownloading((_progress * 100).round())
                            : l.updatesReinstallTitle(latest.version),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(l.updatesReinstallNote),
                      trailing: _downloading
                          ? TextButton(
                              onPressed: _cancelDownload,
                              child: Text(l.updatesCancel),
                            )
                          : const Icon(Icons.chevron_right_rounded, size: 18),
                      onTap: _downloading || _checking
                          ? null
                          : _downloadedPath != null
                          ? _install
                          : () => _reinstall(latest),
                    ),
                    if (_downloading)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                        child: WavyProgress(
                          value: _progress,
                          playing: true,
                          height: 12,
                          stroke: 4,
                          amplitude: 2.5,
                        ),
                      ),
                  ],
                ),
              if (latest.notes != null && latest.notes!.isNotEmpty)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  leading: ExpressiveShapeBadge(
                    size: 38,
                    lobes: 12,
                    depth: 0.05,
                    backgroundColor: scheme.surfaceContainerHighest,
                    child: Icon(
                      Icons.article_outlined,
                      size: 19,
                      color: scheme.primary,
                    ),
                  ),
                  title: Text(
                    l.updatesWhatsNew(latest.version),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: () => _showNotes(latest),
                ),
              if (latest.webUrl != null)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  leading: ExpressiveShapeBadge(
                    size: 38,
                    lobes: 6,
                    depth: 0.09,
                    backgroundColor: scheme.surfaceContainerHighest,
                    child: Icon(
                      Icons.open_in_new_rounded,
                      size: 19,
                      color: scheme.primary,
                    ),
                  ),
                  title: Text(
                    l.updatesOpenGithub,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () => _openExternalHttps(latest.webUrl),
                ),
            ] else if (!_checking && failure == null && !_upToDate)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                leading: ExpressiveShapeBadge(
                  size: 38,
                  lobes: 8,
                  depth: 0.07,
                  backgroundColor: scheme.surfaceContainerHighest,
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 19,
                    color: scheme.primary,
                  ),
                ),
                title: Text(
                  l.updatesNotChecked,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ReleaseNotesPage extends StatelessWidget {
  const _ReleaseNotesPage({required this.version, required this.body});

  final String version;
  final String body;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = kKeyboardTestTheme
        ? 26.0
        : Motion.of(context).prefs.corner.radius.clamp(16.0, 26.0);

    return _Page(
      title: l.updatesWhatsNew(version),
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              scheme.primaryContainer.withValues(alpha: 0.42),
              expressiveCardColor(scheme),
            ),
            borderRadius: BorderRadius.circular(outer),
            border: Border.all(
              color: scheme.primary.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            children: [
              ExpressiveShapeBadge(
                size: 52,
                lobes: 10,
                depth: 0.08,
                backgroundColor: scheme.primaryContainer,
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 26,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'mimikoPlayer',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l.settingsVersion(version),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  version,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: ReleaseNotes(body),
        ),
      ],
    );
  }
}

/// Общая оболочка страницы раздела: плавающая шапка M3 Expressive без жёсткого
/// обрезания контента при прокрутке и тональная кнопка «Назад».
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = kKeyboardTestTheme ? scheme.surfaceContainer : scheme.surface;
    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    IconButton.filledTonal(
                      tooltip: AppLocalizations.of(context).playerBack,
                      style: IconButton.styleFrom(
                        backgroundColor: scheme.surfaceContainerHigh,
                        foregroundColor: scheme.onSurface,
                      ),
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          title,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.only(top: 4),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate([
                            ...children,
                            const SizedBox(height: 16),
                          ]),
                        ),
                      ),
                      const SliverBottomInset(),
                    ],
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 10,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [bg, bg.withValues(alpha: 0)],
                          ),
                        ),
                      ),
                    ),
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

extension on AccentColor {
  String label(AppLocalizations l) => switch (this) {
    AccentColor.acid => l.accentAcid,
    AccentColor.violet => l.accentViolet,
    AccentColor.coral => l.accentCoral,
    AccentColor.teal => l.accentTeal,
    AccentColor.amber => l.accentAmber,
    AccentColor.ice => l.accentIce,
    AccentColor.sky => l.accentSky,
    AccentColor.rose => l.accentRose,
    AccentColor.leaf => l.accentLeaf,
    AccentColor.orchid => l.accentOrchid,
  };
}

extension on Prefs {
  String qualityLabel(AppLocalizations l) => switch (quality) {
    'auto' => l.qualityAuto,
    'low' => l.qualityLow,
    'normal' => l.qualityNormal,
    'high' => l.qualityHigh,
    _ => l.qualityLossless,
  };
}

class _BlurChoice extends StatelessWidget {
  const _BlurChoice({
    required this.label,
    required this.note,
    required this.current,
    required this.onPick,
  });

  final String label;
  final String note;
  final double current;
  final ValueChanged<double> onPick;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ChoiceRow<double>(
      label: label,
      note: note,
      values: const [0, 16, 24, 36],
      current: current,
      columns: 4,
      labelOf: (value) => value == 0
          ? l.blurOff
          : value <= 16
          ? l.blurSoft
          : value <= 24
          ? l.blurMedium
          : l.blurStrong,
      onPick: onPick,
    );
  }
}

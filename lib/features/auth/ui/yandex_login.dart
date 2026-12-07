import 'package:flutter/material.dart';

import '../../../widgets/expressive_loader.dart';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app_providers.dart';
import '../../../core/sources/source_dto.dart';
import '../../../l10n/app_localizations.dart';
import '../../../sources/yandex/yandex_auth.dart';
import '../../../sources/yandex/yandex_source.dart';
import '../../../theme/app_motion.dart';
import '../../../widgets/expressive_cards.dart';

/// Вход по OAuth device flow: показываем код, пользователь подтверждает его на
/// странице Яндекса, приложение только опрашивает выдачу токена.
Future<void> showYandexLogin(BuildContext context, WidgetRef ref) =>
    showModalBottomSheet<void>(
      useRootNavigator: true,
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      builder: (context) => const _YandexLoginSheet(),
    );

class _YandexLoginSheet extends ConsumerStatefulWidget {
  const _YandexLoginSheet();

  @override
  ConsumerState<_YandexLoginSheet> createState() => _YandexLoginSheetState();
}

class _YandexLoginSheetState extends ConsumerState<_YandexLoginSheet> {
  DeviceLogin? _login;
  String? _error;
  bool _busy = true;
  int _attempt = 0;
  YandexSource? _source;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _start();
    });
  }

  @override
  void dispose() {
    _attempt++;
    _source?.cancelDeviceLogin();
    super.dispose();
  }

  Future<void> _start() async {
    final attempt = ++_attempt;
    _source?.cancelDeviceLogin();

    final source = ref.read(yandexSourceProvider);
    _source = source;
    if (source == null) {
      setState(() {
        _busy = false;
        _error = AppLocalizations.of(context).authNotBuilt;
      });
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _login = null;
    });
    try {
      final login = await source.requestDeviceLogin();
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _login = login;
      });

      final ok = await source.completeDeviceLogin(login);
      if (!mounted || attempt != _attempt) return;
      setState(() => _busy = false);
      if (ok) {
        Navigator.of(context).pop();
      } else {
        setState(() => _error = AppLocalizations.of(context).authNotConfirmed);
      }
    } on YandexAuthException catch (e) {
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } on Object {
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _busy = false;
        _error = AppLocalizations.of(context).issueUnknown;
      });
    }
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context).authCodeCopied(code)),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _openVerification(DeviceLogin login) async {
    final opened = await launchUrl(
      login.verificationUri,
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      setState(
        () =>
            _error = AppLocalizations.of(context)
                .authBrowserFailed('${login.verificationUri}'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth =
        ref.watch(yandexAuthStateProvider).value ?? const AuthUnknown();
    final l = AppLocalizations.of(context);
    final login = _login;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ExpressiveShapeBadge(
                  size: 42,
                  lobes: 9,
                  depth: 0.08,
                  spin: false,
                  backgroundColor: scheme.primaryContainer,
                  child: Icon(
                    Icons.verified_user_rounded,
                    size: 20,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l.authTitle,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (auth is AuthReady)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(radius),
                ),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l.authDone(auth.login),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onPrimaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else if (_busy && login == null)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: expressiveSheetCardColor(scheme),
                  borderRadius: BorderRadius.circular(radius),
                ),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: ExpressiveLoader(),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        l.authRequestingCode,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              )
            else if (login != null) ...[
              Text(
                l.authCodeIntro,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              _CodeTile(
                code: login.userCode,
                radius: radius,
                onCopy: () => _copyCode(login.userCode),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _openVerification(login),
                icon: const Icon(Icons.open_in_new_rounded),
                label: Text(l.authOpenPage),
              ),
              const SizedBox(height: 8),
              Text(
                login.verificationUri.toString(),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l.authWaitingCode,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.errorContainer.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(radius),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: scheme.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                FilledButton.tonalIcon(
                  onPressed: (_busy && login == null) ? null : _start,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l.authRetry),
                ),
                const Spacer(),
                if (auth is AuthReady)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await ref.read(yandexSourceProvider)?.signOut();
                      if (context.mounted) Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.logout_rounded, size: 18),
                    label: Text(l.authSignOut),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Код крупно и по тапу копируется — с телефона его иначе не перенести.
class _CodeTile extends StatelessWidget {
  const _CodeTile({
    required this.code,
    required this.radius,
    required this.onCopy,
  });

  final String code;
  final double radius;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: expressiveSheetCardColor(scheme),
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onCopy,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: scheme.primary.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  code,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    letterSpacing: 6,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.copy_rounded,
                  size: 18,
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

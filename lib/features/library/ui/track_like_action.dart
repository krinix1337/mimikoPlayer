import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../features/downloads/download_service.dart';
import '../../../features/player/player_snapshot.dart';
import '../../../l10n/app_localizations.dart';
import '../library_actions.dart';

/// Переключает лайк текущего трека в локальной БД, синхронизирует с Яндексом
/// и показывает подтверждающий SnackBar. Используется в волне и мини-плеере.
Future<void> toggleCurrentTrackLike(
  BuildContext context,
  WidgetRef ref,
  NowPlaying current,
  bool liked,
) async {
  final l = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final services = ref.read(appServicesProvider);
  final actions = LibraryActions(services);
  final downloader = ref.read(downloadControllerProvider.notifier);
  final controller = ref.read(playbackControllerProvider);
  final next = liked ? 0 : 1;

  final previous = await actions.setFeedbackLocal(current.localTrackId, next);
  if (next == 1) {
    unawaited(downloader.trackLiked(current.localTrackId));
  }
  await controller.refreshLikedState();
  if (!ref.context.mounted) return;
  ref.invalidate(collectionProvider);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(next == 1 ? l.waveLikeAdded : l.waveLikeRemoved),
      ),
    );
  unawaited(
    actions.syncFeedbackRemote(
      current.localTrackId,
      next,
      previous: previous,
    ),
  );
}

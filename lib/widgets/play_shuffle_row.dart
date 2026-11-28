import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// Пара кнопок «Слушать всё» и «Вперемешку», устойчивая к узким экранам `360 dp`.
class PlayShuffleRow extends StatelessWidget {
  const PlayShuffleRow({
    super.key,
    required this.onPlay,
    required this.onShuffle,
  });

  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Row(
      children: [
        Flexible(
          child: FilledButton.icon(
            onPressed: onPlay,
            icon: const Icon(Icons.play_arrow_rounded),
            label: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(l.collectionPlayAll, maxLines: 1),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: OutlinedButton.icon(
            onPressed: onShuffle,
            icon: const Icon(Icons.shuffle_rounded),
            label: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(l.collectionShuffleAll, maxLines: 1),
            ),
          ),
        ),
      ],
    );
  }
}

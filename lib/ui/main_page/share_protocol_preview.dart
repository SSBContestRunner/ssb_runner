import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

/// In-memory inbox for a newly received read-only share preview.
///
/// The token is never persisted and receiving a preview never arms a challenge.
final shareProtocolPreviewProvider =
    NotifierProvider<ShareProtocolPreviewInbox, ShareProtocolResult?>(
      ShareProtocolPreviewInbox.new,
    );

class ShareProtocolPreviewInbox extends Notifier<ShareProtocolResult?> {
  @override
  ShareProtocolResult? build() => null;

  ShareProtocolResult? get preview => state;

  set preview(ShareProtocolResult result) => state = result;

  void clear(ShareProtocolResult result) {
    if (identical(state, result)) state = null;
  }
}

/// Read-only presentation of a new-protocol or legacy share message.
class ShareProtocolReadonlyPreview extends StatelessWidget {
  const new({super.key, required this.result});

  final ShareProtocolResult result;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final display = result.display;
    final rows = <(String, String)>[
      ('Summary', result.summary),
      ('Validity', result.validity),
      ('Support', result.support),
      ('Forwardable', result.canForward ? 'yes' : 'no'),
      if (display['operatorCallsign'] is String)
        ('Operator', display['operatorCallsign']! as String),
      if (display['targetScore'] is int)
        ('Target', '${display['targetScore']}'),
      if (display['qso'] is int) ('QSO', '${display['qso']}'),
      if (display['mode'] is String) ('Mode', display['mode']! as String),
      if (display['difficultyId'] is String)
        ('Difficulty', display['difficultyId']! as String),
      if (display['effectCount'] is int)
        ('Effects', '${display['effectCount']}'),
      if (display['requiresCapability'] is String)
        ('Requires', display['requiresCapability']! as String),
    ];
    return Container(
      key: const Key('shareProtocolReadonlyPreview'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Read-only share preview',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '${row.$1}: ${row.$2}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (result.diagnostics.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (var i = 0; i < result.diagnostics.length; i++)
              Text(
                '${result.diagnostics[i].path}: ${result.diagnostics[i].reason}'
                ' (${result.diagnostics[i].affectedOperations.join(', ')})',
                key: Key('shareProtocolDiagnostic-$i'),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.error),
              ),
          ],
        ],
      ),
    );
  }
}

/// Dialog used when a message arrives from boot or another browser tab.
class ShareProtocolPreviewDialog extends StatelessWidget {
  const new({super.key, required this.result});

  final ShareProtocolResult result;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('shareProtocolPreviewDialog'),
      title: const Text('Share preview'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: ShareProtocolReadonlyPreview(result: result),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

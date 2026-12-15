import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/ui/share/share_actions_pane.dart';
import 'package:ssb_runner/ui/share/share_preview_pane.dart';
import 'package:ssb_runner/ui/share/share_session_types.dart';

/// Stacks the preview above the actions below 660px, side by side above it.
class ResponsiveShareBody extends StatelessWidget {
  const new({super.key, required this.preview, required this.actions});

  final SharePreviewProps preview;
  final ShareActionsProps actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final previewPane = SingleChildScrollView(
      child: SharePreviewPane(props: preview),
    );
    final actionsPane = SingleChildScrollView(
      child: ShareActionsPane(props: actions),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 660) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SharePreviewPane(props: preview),
                const SizedBox(height: 16),
                Divider(height: 1, color: scheme.outlineVariant),
                const SizedBox(height: 16),
                ShareActionsPane(props: actions),
              ],
            ),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 340, child: previewPane),
            const SizedBox(width: 20),
            VerticalDivider(width: 1, color: scheme.outlineVariant),
            const SizedBox(width: 20),
            Expanded(child: actionsPane),
          ],
        );
      },
    );
  }
}

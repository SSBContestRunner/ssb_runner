import 'package:material_ui/material_ui.dart';

/// Desktop builds submit through their native transport and do not require
/// browser bot verification.
bool get crashVerificationRequired => false;

/// No-op placeholder on non-web platforms.
class CrashVerificationWidget extends StatelessWidget {
  const CrashVerificationWidget({
    required this.onTokenChanged,
    super.key,
  });

  final ValueChanged<String?> onTokenChanged;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

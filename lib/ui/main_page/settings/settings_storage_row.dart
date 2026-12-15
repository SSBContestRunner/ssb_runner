import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/database/database_status_port.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';

/// Storage status row of the system page; tapping it starts a backup.
class SettingsStorageRow extends StatelessWidget {
  const new({super.key, required this.status, required this.onTap});

  final DatabaseStorageStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return SettingsListRow(
      content: (
        icon: Icons.storage_outlined,
        title: l10n.storageStatusTitle,
        subtitle: _statusText(l10n),
      ),
      onTap: onTap,
    );
  }

  String _statusText(AppLocalizations l10n) {
    final base = status.persistent
        ? l10n.storagePersistent
        : l10n.storageNotPersistent;
    final quota = status.quota;
    final usage = status.usage;
    if (quota == null || usage == null || quota <= 0) {
      return base;
    }

    return '$base · '
        '${l10n.storageUsage(_formatBytes(usage), _formatBytes(quota))}';
  }

  static String _formatBytes(int bytes) {
    const units = <String>['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }

    final decimals = unit == 0 || value >= 100 ? 0 : 1;
    return '${value.toStringAsFixed(decimals)} ${units[unit]}';
  }
}

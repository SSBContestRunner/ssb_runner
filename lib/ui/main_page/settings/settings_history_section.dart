import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/db/history_backup.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/database/database_status_port.dart';
import 'package:ssb_runner/platform/export/export_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/listening_review/listening_review_restore.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_arming.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_storage_row.dart';
import 'package:toastification/toastification.dart';

/// Test-only override of [readDatabaseStorageStatus] so VM widget tests can
/// verify the browser persistence row without conditional imports.
@visibleForTesting
Future<DatabaseStorageStatus> Function()? debugReadDatabaseStorageStatus;

/// History backup/restore rows plus the storage status of the local database.
class SettingsHistorySection extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SettingsHistorySection> createState() =>
      _SettingsHistorySectionState();
}

class _SettingsHistorySectionState
    extends ConsumerState<SettingsHistorySection> {
  DatabaseStorageStatus? _storageStatus;

  @override
  void initState() {
    super.initState();
    unawaited(_loadStorageStatus());
  }

  Future<void> _loadStorageStatus() async {
    final status =
        await (debugReadDatabaseStorageStatus ?? readDatabaseStorageStatus)();
    if (!mounted) {
      return;
    }
    setState(() => _storageStatus = status);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isRunning = isSettingsLockedByRun(ref);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Divider(color: scheme.outlineVariant),
        const SizedBox(height: 8),
        if (_storageStatus case final status? when status.applicable) ...[
          SettingsStorageRow(status: status, onTap: _backupHistory),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _backupHistory,
                icon: const Icon(Icons.backup_outlined, size: 18),
                label: Text(l10n.backupHistory),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: isRunning ? null : _restoreHistory,
                icon: const Icon(Icons.settings_backup_restore, size: 18),
                label: Text(l10n.restoreHistory),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Exports the QSO/event rows plus the session list as one zip.
  Future<void> _backupHistory() async {
    final l10n = AppLocalizations.of(context);
    final database = ref.read(appDatabaseProvider);

    try {
      final backup = await createHistoryBackup(
        database,
        appVersion: AppInfo.version ?? '',
        buildNumber: AppInfo.buildNumber ?? '',
      );
      final result = await saveBytes(
        suggestedName: backup.fileName,
        bytes: backup.bytes,
        fileTypeLabel: l10n.zipArchive,
      );
      if (result == null || !mounted) {
        return;
      }

      _showToast(
        l10n.historyBackupCreated(backup.qsoCount),
        ToastificationType.success,
      );
      unawaited(_loadStorageStatus());
    } on Object catch (error, stackTrace) {
      log.error(
        'history backup failed',
        tag: 'history',
        error: CaughtError(error, stackTrace),
      );
      if (!mounted) return;
      _showToast(l10n.historyBackupFailed, ToastificationType.warning);
    }
  }

  /// Validates the picked file, asks for confirmation, then replaces history.
  Future<void> _restoreHistory() async {
    final l10n = AppLocalizations.of(context);

    try {
      final backup = await _pickAndConfirm(l10n);
      if (backup == null) return;

      // A takeover must not close the database while the restore writes to it.
      await _applyHistoryRestore(backup);
      if (!mounted) return;

      _showToast(
        l10n.historyRestored(backup.qsoCount),
        ToastificationType.success,
      );
      unawaited(_loadStorageStatus());
    } on HistoryBackupException catch (error) {
      log.warn(
        'history backup rejected',
        tag: 'history',
        fields: <String, Object?>{
          'reason': error.message,
          'newer_version': error.createdByNewerVersion,
        },
      );
      if (!mounted) return;
      _showToast(
        error.createdByNewerVersion
            ? l10n.historyBackupNewer
            : l10n.historyBackupInvalid,
        ToastificationType.warning,
      );
    } on Object catch (error, stackTrace) {
      log.error(
        'history restore failed',
        tag: 'history',
        error: CaughtError(error, stackTrace),
      );
      if (!mounted) return;
      _showToast(l10n.historyRestoreFailed, ToastificationType.warning);
    }
  }

  /// Picks a backup file and asks for confirmation; null when the operator
  /// cancels at either step.
  Future<HistoryBackup?> _pickAndConfirm(AppLocalizations l10n) async {
    final picked = await pickFile(
      fileTypeLabel: l10n.historyBackupFileType,
      extensions: const <String>['zip', 'json'],
    );
    if (picked == null || !mounted) return null;

    // Parsing throws before anything is written, so an invalid file cannot
    // leave a half-restored history behind.
    final backup = parseHistoryBackup(picked.bytes);
    if (!mounted) return null;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _RestoreConfirmDialog(backup: backup, l10n: l10n),
    );
    if (confirmed != true || !mounted) return null;
    return backup;
  }

  /// Writes [backup] into the database while a takeover is blocked.
  ///
  /// The page is idle during a restore, so without this marker a second tab
  /// could take the instance over and close the database mid-write
  /// (docs/design/web_single_instance_design.md §2).
  Future<void> _applyHistoryRestore(HistoryBackup backup) async {
    final singleInstance = ref.read(singleInstanceStateTrackerProvider)
      ..markImporting();
    final settings = ref.read(appSettingsProvider);
    try {
      await restoreHistoryBackup(
        ref.read(appDatabaseProvider),
        backup,
        replaceSessionHistory: settings.replaceSessionHistory,
      );
      refreshListeningReviewAfterRestore(ref, settings);
    } finally {
      singleInstance.markImportFinished();
    }
  }

  void _showToast(String message, ToastificationType type) {
    toastification.show(
      title: Text(message),
      autoCloseDuration: const Duration(seconds: 4),
      type: type,
      style: ToastificationStyle.fillColored,
    );
  }
}

class _RestoreConfirmDialog extends StatelessWidget {
  const new({required this.backup, required this.l10n});

  final HistoryBackup backup;
  final AppLocalizations l10n;

  String _formatTime(BuildContext context, DateTime utc) {
    final local = utc.toLocal();
    final localizations = MaterialLocalizations.of(context);
    return '${localizations.formatCompactDate(local)} '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  String get _versionLabel {
    if (backup.appVersion.isEmpty) {
      return '—';
    }
    if (backup.buildNumber.isEmpty) {
      return 'v${backup.appVersion}';
    }
    return 'v${backup.appVersion}·${backup.buildNumber}';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(l10n.historyRestoreTitle),
      content: Text(
        l10n.historyRestoreBody(
          _formatTime(context, backup.exportedAt),
          _versionLabel,
          backup.qsoCount,
          backup.eventCount,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.historyRestoreConfirm),
        ),
      ],
    );
  }
}

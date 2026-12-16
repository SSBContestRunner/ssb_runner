import 'dart:convert';

import 'package:ssb_runner/update/update_proof.dart';
import 'package:ssb_runner/update/update_records.dart';

/// Check scheduling and failure state of one channel.
class ChannelSchedule {
  const new({this.lastCheckAt = 0, this.failures = 0, this.lastFailureAt = 0});

  factory fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return const ChannelSchedule();
    }
    final check = raw['lastCheckAt'];
    final failures = raw['failures'];
    final failureAt = raw['lastFailureAt'];
    return ChannelSchedule(
      lastCheckAt: check is int && check >= 0 ? check : 0,
      failures: failures is int && failures >= 0 ? failures : 0,
      lastFailureAt: failureAt is int && failureAt >= 0 ? failureAt : 0,
    );
  }

  final int lastCheckAt;
  final int failures;
  final int lastFailureAt;

  Map<String, Object?> toJson() => {
    'lastCheckAt': lastCheckAt,
    'failures': failures,
    'lastFailureAt': lastFailureAt,
  };
}

/// Per-channel verified build ledger plus its cached signed candidate.
class ChannelCheckpoint {
  const new({this.verified, this.schedule = const ChannelSchedule()});

  factory fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return const ChannelCheckpoint();
    }
    final schedule = ChannelSchedule.fromJson(raw);
    final verified = VerifiedChannelState.fromJson(raw['verified']);
    return ChannelCheckpoint(verified: verified, schedule: schedule);
  }

  final VerifiedChannelState? verified;
  final ChannelSchedule schedule;

  ChannelCheckpoint withSchedule(ChannelSchedule next) =>
      ChannelCheckpoint(verified: verified, schedule: next);

  ChannelCheckpoint withVerified(VerifiedChannelState next) =>
      ChannelCheckpoint(verified: next, schedule: schedule);

  Map<String, Object?> toJson() => {
    ...schedule.toJson(),
    if (verified != null) 'verified': verified!.toJson(),
  };
}

/// Complete runtime state persisted in `update/state.json`.
class UpdateRuntimeState {
  const new({this.channels = const {}, this.downloaded, this.pendingInstall});

  factory fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return const UpdateRuntimeState();
    }
    final channels = <String, ChannelCheckpoint>{};
    final rawChannels = raw['channels'];
    if (rawChannels is Map<String, Object?>) {
      for (final entry in rawChannels.entries) {
        channels[entry.key] = ChannelCheckpoint.fromJson(entry.value);
      }
    }
    return UpdateRuntimeState(
      channels: channels,
      downloaded: DownloadedRecord.fromJson(raw['downloaded']),
      pendingInstall: PendingInstallRecord.fromJson(raw['pendingInstall']),
    );
  }

  /// Decodes persisted text, falling back to an empty state when corrupt.
  factory decode(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const UpdateRuntimeState();
    }
    try {
      return UpdateRuntimeState.fromJson(jsonDecode(raw));
    } on Object {
      return const UpdateRuntimeState();
    }
  }

  final Map<String, ChannelCheckpoint> channels;
  final DownloadedRecord? downloaded;
  final PendingInstallRecord? pendingInstall;

  ChannelCheckpoint checkpoint(String channelId) =>
      channels[channelId] ?? const ChannelCheckpoint();

  UpdateRuntimeState withCheckpoint(
    String channelId,
    ChannelCheckpoint checkpoint,
  ) {
    return UpdateRuntimeState(
      channels: {...channels, channelId: checkpoint},
      downloaded: downloaded,
      pendingInstall: pendingInstall,
    );
  }

  UpdateRuntimeState withDownloaded(DownloadedRecord? record) {
    return UpdateRuntimeState(
      channels: channels,
      downloaded: record,
      pendingInstall: pendingInstall,
    );
  }

  UpdateRuntimeState withPendingInstall(PendingInstallRecord? record) {
    return UpdateRuntimeState(
      channels: channels,
      downloaded: downloaded,
      pendingInstall: record,
    );
  }

  Map<String, Object?> toJson() => {
    'channels': {
      for (final entry in channels.entries) entry.key: entry.value.toJson(),
    },
    if (downloaded != null) 'downloaded': downloaded!.toJson(),
    if (pendingInstall != null) 'pendingInstall': pendingInstall!.toJson(),
  };

  String encode() => jsonEncode(toJson());
}

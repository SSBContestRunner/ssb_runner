import 'package:leaderboard_core/src/constants.dart';
import 'package:leaderboard_core/src/events.dart';
import 'package:leaderboard_core/src/hashes.dart';

/// Canonical submission payload (Protocol v1 §2.2).
///
/// The payload hash covers raw client strings (`callsign`/`exchange`), the
/// schema version, ticket/run ids, pack hash, logical end and all served and
/// answered events in their original order.
class SubmissionPayload {
  const new({
    required this.ticketId,
    required this.runId,
    required this.packHash,
    required this.finishedAtMs,
    required this.served,
    required this.answers,
    this.schemaVersion = kPayloadSchemaVersion,
  });

  final int schemaVersion;
  final String ticketId;
  final String runId;
  final String packHash;
  final int finishedAtMs;
  final List<ServedEvent> served;
  final List<AnswerEvent> answers;

  Map<String, Object?> toPayloadMap() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'ticketId': ticketId,
    'runId': runId,
    'packHash': packHash,
    'finishedAtMs': finishedAtMs,
    'served': <Object?>[for (final event in served) event.toJson()],
    'answers': <Object?>[for (final event in answers) event.toJson()],
  };

  /// `hex(sha256("lb:v1:submit\n" || LBC1(payloadMap)))`.
  String get sha256 => payloadSha256(this);
}

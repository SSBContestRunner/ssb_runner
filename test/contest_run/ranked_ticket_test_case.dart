import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';

Map<String, Object?> _ticketJson({Map<String, Object?> overrides = const {}}) =>
    <String, Object?>{
      'ticketId': 'tkt_0123456789abcdef0123456789abcdef',
      'runId': 'run_0123456789abcdef0123456789abcdef',
      'contestId': 'CQ-WPX',
      'modeId': 'run',
      'difficultyId': 'standard',
      'accentId': 'auto',
      'durationSeconds': 1800,
      'stationCallsign': 'BI1QJQ',
      'stationContinent': 'AS',
      'questionSeed': 123456,
      'audioSeed': 654321,
      'variantNonce': '5f2c9a7d41b8e6039c4d7a1e8b2f6c05',
      'packHash':
          'd5e358ecc5e1fe72f388399e7b37894212bc941e321caf7c04bb55115c3035c3',
      'packLength': 512,
      'maxScore': 460800,
      'manifestVersion': 1,
      'rulesetVersion': 1,
      'generatorVersion': 1,
      'contentVersion': '2026-12-15.v1',
      'seedPoolVersion': 1,
      'startGraceSeconds': 60,
      'submitGraceSeconds': 30,
      'issuedAt': 1767225600000,
      'expiresAt': 1767227490000,
      ...overrides,
    };

void main() {
  test('parses an issue ticket and round-trips without read-only fields', () {
    final ticket = RankedTicket.fromJson(_ticketJson());
    final json = ticket.toJson();

    expect(ticket.ticketId, 'tkt_0123456789abcdef0123456789abcdef');
    expect(ticket.stationContinent, 'AS');
    expect(ticket.packLength, 512);
    expect(ticket.maxScore, 460800);
    expect(ticket.isStarted, isFalse);
    expect(ticket.isOpen, isTrue);
    expect(json.containsKey('status'), isFalse);
    expect(json.containsKey('startedAt'), isFalse);
    expect(RankedTicket.fromJson(json).packHash, ticket.packHash);
  });

  test('parses the /me currentTicket status and server start anchor', () {
    final ticket = RankedTicket.fromJson(
      _ticketJson(overrides: {'status': 'open', 'startedAt': 1767225612000}),
    );

    expect(ticket.isStarted, isTrue);
    expect(ticket.startedAt, 1767225612000);
    expect(ticket.isOpen, isTrue);
    expect(ticket.toJson()['status'], 'open');
    expect(ticket.toJson()['startedAt'], 1767225612000);

    final closed = RankedTicket.fromJson(
      _ticketJson(overrides: {'status': 'consumed'}),
    );
    expect(closed.isOpen, isFalse);
  });

  test('accepts decimal-string seeds for web-safe integer transport', () {
    final ticket = RankedTicket.fromJson(
      _ticketJson(overrides: {'questionSeed': '9007199254740991'}),
    );

    expect(ticket.questionSeed, 9007199254740991);
    expect(ticket.audioSeed, 654321);
    expect(
      () => RankedTicket.fromJson(_ticketJson(overrides: {'audioSeed': 'x'})),
      throwsFormatException,
    );
  });

  test('rejects unknown, missing and wrong-typed fields', () {
    expect(
      () => RankedTicket.fromJson(_ticketJson(overrides: {'extra': 1})),
      throwsFormatException,
    );
    expect(
      () => RankedTicket.fromJson(_ticketJson()..remove('packHash')),
      throwsFormatException,
    );
    expect(
      () =>
          RankedTicket.fromJson(_ticketJson(overrides: {'packLength': '512'})),
      throwsFormatException,
    );
    expect(
      () => RankedTicket.fromJson(_ticketJson(overrides: {'status': 1})),
      throwsFormatException,
    );
    expect(
      () => RankedTicket.fromJson(_ticketJson(overrides: {'startedAt': '1'})),
      throwsFormatException,
    );
    expect(
      () => RankedTicket.fromJson(_ticketJson(overrides: {'ticketId': ''})),
      throwsFormatException,
    );
  });
}

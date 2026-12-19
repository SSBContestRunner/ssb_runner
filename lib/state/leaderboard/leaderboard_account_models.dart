import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_json_reader.dart';

/// `POST /players/challenge` response.
class LeaderboardChallenge {
  const new({
    required this.challenge,
    required this.expiresAt,
    required this.difficultyBits,
  });

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _challengeKeys, 'challenge');
    return LeaderboardChallenge(
      challenge: LeaderboardJson.nonEmptyString(json['challenge'], 'challenge'),
      expiresAt: LeaderboardJson.integer(json['expiresAt'], 'expiresAt'),
      difficultyBits: LeaderboardJson.integer(
        json['difficultyBits'],
        'difficultyBits',
      ),
    );
  }

  final String challenge;
  final int expiresAt;
  final int difficultyBits;

  Map<String, Object> toJson() => <String, Object>{
    'challenge': challenge,
    'expiresAt': expiresAt,
    'difficultyBits': difficultyBits,
  };
}

/// Response of `POST /players` or `POST /me/token/recover`.
///
/// [token] is present only on desktop bearer hosts; Web hosts deliver the
/// session through an HttpOnly cookie and omit the field.
class LeaderboardAuthResult {
  const new({
    required this.playerId,
    required this.publicId,
    required this.recoveryCode,
    this.token,
  });

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _authKeys, 'auth result');
    return LeaderboardAuthResult(
      playerId: LeaderboardJson.nonEmptyString(json['playerId'], 'playerId'),
      publicId: LeaderboardJson.nonEmptyString(json['publicId'], 'publicId'),
      recoveryCode: LeaderboardJson.nonEmptyString(
        json['recoveryCode'],
        'recoveryCode',
      ),
      token: LeaderboardJson.optionalText(json, 'token'),
    );
  }

  final String playerId;
  final String publicId;
  final String recoveryCode;
  final String? token;

  Map<String, Object> toJson() => <String, Object>{
    'playerId': playerId,
    'publicId': publicId,
    'recoveryCode': recoveryCode,
    'token': ?token,
  };
}

/// Optional fields of a registration request.
class LeaderboardRegisterOptions {
  const new({this.purpose = 'standard', this.turnstileToken});

  final String purpose;
  final String? turnstileToken;
}

/// Input of `POST /players`.
class LeaderboardRegisterRequest {
  const new({
    required this.callsign,
    required this.challenge,
    required this.powNonce,
    this.options = const LeaderboardRegisterOptions(),
  });

  final String callsign;
  final String challenge;
  final String powNonce;
  final LeaderboardRegisterOptions options;
}

/// `POST /me/consent` response.
class LeaderboardConsent {
  const new({required this.consentVersion, required this.consentedAt});

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _consentKeys, 'consent');
    return LeaderboardConsent(
      consentVersion: LeaderboardJson.nonEmptyString(
        json['consentVersion'],
        'consentVersion',
      ),
      consentedAt: LeaderboardJson.integer(json['consentedAt'], 'consentedAt'),
    );
  }

  final String consentVersion;
  final int consentedAt;

  Map<String, Object> toJson() => <String, Object>{
    'consentVersion': consentVersion,
    'consentedAt': consentedAt,
  };
}

/// Daily ticket quota summary returned by `GET /me`.
class LeaderboardQuota {
  const new({
    required this.limit,
    required this.used,
    required this.remaining,
    required this.resetsAt,
  });

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _quotaKeys, 'quota');
    return LeaderboardQuota(
      limit: LeaderboardJson.integer(json['limit'], 'quota.limit'),
      used: LeaderboardJson.integer(json['used'], 'quota.used'),
      remaining: LeaderboardJson.integer(json['remaining'], 'quota.remaining'),
      resetsAt: LeaderboardJson.integer(json['resetsAt'], 'quota.resetsAt'),
    );
  }

  final int limit;
  final int used;
  final int remaining;
  final int resetsAt;

  Map<String, Object> toJson() => <String, Object>{
    'limit': limit,
    'used': used,
    'remaining': remaining,
    'resetsAt': resetsAt,
  };
}

/// `GET /me` and `POST /me/callsign` response.
class LeaderboardMe {
  new _(Map<String, Object?> json)
    : publicId = LeaderboardJson.nonEmptyString(json['publicId'], 'publicId'),
      displayName = LeaderboardJson.optionalText(json, 'displayName'),
      stationCallsign = LeaderboardJson.optionalText(json, 'stationCallsign'),
      stationContinent = LeaderboardJson.optionalText(json, 'stationContinent'),
      callsignVerified = LeaderboardJson.boolean(
        json['callsignVerified'],
        'callsignVerified',
      ),
      hideCallsign = LeaderboardJson.boolean(
        json['hideCallsign'],
        'hideCallsign',
      ),
      consentVersion = LeaderboardJson.optionalText(json, 'consentVersion'),
      consentedAt = LeaderboardJson.optionalInt(json, 'consentedAt'),
      tokenExpiresAt = LeaderboardJson.optionalInt(json, 'tokenExpiresAt'),
      quota = LeaderboardQuota.fromJson(
        LeaderboardJson.map(json['quota'], 'quota'),
      ),
      currentTicket = _ticket(json['currentTicket']);

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _meKeys, 'me');
    return LeaderboardMe._(json);
  }

  final String publicId;
  final String? displayName;
  final String? stationCallsign;
  final String? stationContinent;
  final bool callsignVerified;
  final bool hideCallsign;
  final String? consentVersion;
  final int? consentedAt;
  final int? tokenExpiresAt;
  final LeaderboardQuota quota;
  final RankedTicket? currentTicket;

  /// Returns a copy with accepted [consent] applied.
  LeaderboardMe withConsent(LeaderboardConsent consent) =>
      LeaderboardMe.fromJson(<String, Object?>{
        ...toJson(),
        'consentVersion': consent.consentVersion,
        'consentedAt': consent.consentedAt,
      });

  /// Returns a copy carrying the new privacy flag.
  LeaderboardMe withHideCallsign({required bool hideCallsign}) =>
      LeaderboardMe.fromJson(<String, Object?>{
        ...toJson(),
        'hideCallsign': hideCallsign,
      });

  /// Returns a copy carrying the refreshed token expiry.
  LeaderboardMe withTokenExpiresAt(int expiresAt) => LeaderboardMe.fromJson(
    <String, Object?>{...toJson(), 'tokenExpiresAt': expiresAt},
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'publicId': publicId,
    'displayName': displayName,
    'stationCallsign': stationCallsign,
    'stationContinent': stationContinent,
    'callsignVerified': callsignVerified,
    'hideCallsign': hideCallsign,
    'consentVersion': consentVersion,
    'consentedAt': consentedAt,
    'tokenExpiresAt': tokenExpiresAt,
    'quota': quota.toJson(),
    'currentTicket': currentTicket?.toJson(),
  };
}

RankedTicket? _ticket(Object? value) {
  if (value == null) {
    return null;
  }
  return RankedTicket.fromJson(LeaderboardJson.map(value, 'currentTicket'));
}

const Set<String> _challengeKeys = {'challenge', 'expiresAt', 'difficultyBits'};
const Set<String> _authKeys = {'playerId', 'publicId', 'recoveryCode', 'token'};
const Set<String> _consentKeys = {'consentVersion', 'consentedAt'};
const Set<String> _quotaKeys = {'limit', 'used', 'remaining', 'resetsAt'};
const Set<String> _meKeys = {
  'publicId',
  'displayName',
  'stationCallsign',
  'stationContinent',
  'callsignVerified',
  'hideCallsign',
  'consentVersion',
  'consentedAt',
  'tokenExpiresAt',
  'quota',
  'currentTicket',
};

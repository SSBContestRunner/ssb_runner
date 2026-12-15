part of 'contest_definition.dart';

class IaruHfDefinition extends NumericContestDefinition {
  const new();
  @override
  String get id => 'IARU-HF';
  @override
  String get name => 'IARU HF';
  @override
  String get exchangeLabel => '59 ITU Zone';
  @override
  int get exchangeAudioDigits => 2;
  @override
  ReceivedExchange get receivedExchange => receivedItuZone;
  @override
  String get scoringNotice =>
      'Single-band training score; country and zone multipliers.';
  @override
  String get rulesSummary =>
      'You send: 59 + ITU zone\n'
      'They send: callsign + ITU zone\n'
      'Log: callsign + ITU zone';

  @override
  MyExchangePlan myExchangePlan({
    required String stationCallsign,
    required DxccManager dxccManager,
  }) => MyExchangePlan(
    fields: [
      StationExchangeField(
        id: 'ituZone',
        text: const StationExchangeText('ITU Zone'),
        value: const StationExchangeValue(min: 1, max: 90, audioDigits: 2),
        callbacks: StationExchangeCallbacks(
          derive: (stationCallsign, dxccManager) =>
              dxccManager.findCallsignItuZone(stationCallsign)?.toString(),
        ),
      ),
    ],
    sendsSerial: false,
  );

  @override
  int pointsFor(QsoTableData qso, DxccManager dxcc, String station) =>
      dxcc.findCallSignContinent(qso.callsign) ==
          dxcc.findCallSignContinent(station)
      ? 1
      : 3;
}

class JidxSsbDefinition extends NumericContestDefinition {
  const new();
  @override
  String get id => 'JIDX-SSB';
  @override
  String get name => 'JIDX';
  @override
  String get exchangeLabel => '59 Prefecture / CQ Zone';
  @override
  int get exchangeAudioDigits => 2;
  @override
  ReceivedExchange get receivedExchange => receivedJidx;
  @override
  String get scoringNotice =>
      'Training profile; Japanese-prefecture exchange practice. '
      'Official JIDX rules define no log-check penalty, so a busted callsign '
      'is charged the same 2x QSO-point penalty here for training consistency.';
  @override
  String get rulesSummary =>
      'You send: JA - 59 + prefecture number; non-JA - 59 + CQ zone\n'
      'They send: matching their own role\n'
      'Log: callsign + prefecture or CQ zone';

  @override
  MyExchangePlan myExchangePlan({
    required String stationCallsign,
    required DxccManager dxccManager,
  }) {
    // JA stations send a prefecture number (01-50); everyone else sends the
    // station's CQ zone. JIDX has no serial exchange (design 13.2).
    if (isJapanDxcc(dxccManager.findCallsignDxccId(stationCallsign))) {
      // Constrain the prefecture to the station's own JA call area.
      final allowed = jidxPrefecturesFor(stationCallsign);
      return MyExchangePlan(
        fields: [
          StationExchangeField(
            id: 'prefecture',
            text: const StationExchangeText(
              'Prefecture',
              helperText: 'Prefecture number for your call area',
            ),
            value: StationExchangeValue(
              min: allowed.reduce((a, b) => a < b ? a : b),
              max: allowed.reduce((a, b) => a > b ? a : b),
              audioDigits: 2,
            ),
          ),
        ],
        sendsSerial: false,
      );
    }
    return MyExchangePlan(fields: [cqZoneField()], sendsSerial: false);
  }

  @override
  int pointsFor(QsoTableData qso, DxccManager dxcc, String station) => 1;
}

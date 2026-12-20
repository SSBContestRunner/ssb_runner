part of 'contest_definition.dart';

class CqWpxDefinition extends ContestDefinition {
  const new();
  @override
  String get id => 'CQ-WPX';
  @override
  String get name => 'CQ WPX';
  @override
  String get exchangeLabel => '59 #';
  @override
  String get scoringNotice => 'Single-band training score; prefix multipliers.';
  @override
  String get rulesSummary =>
      'You send: 59 + serial number\n'
      'They send: callsign + serial number\n'
      'Log: callsign + serial number; both must be correct to score';

  @override
  MyExchangePlan myExchangePlan({
    required String stationCallsign,
    required DxccManager dxccManager,
  }) => const MyExchangePlan(fields: [], sendsSerial: true);

  @override
  String formatReceivedExchangeForAudio(String exchange) =>
      formatExchangeForAudioDigits(exchange, 3);

  @override
  ContestType create({
    required String stationCallsign,
    required DxccManager dxccManager,
    required StationExchangeConfig stationExchange,
  }) => CqWpxContestType(
    stationCallsign: stationCallsign,
    dxccManager: dxccManager,
    stationExchange: stationExchange,
  );
}

class CqWwSsbDefinition extends NumericContestDefinition {
  const new();
  @override
  String get id => 'CQ-WW-SSB';
  @override
  String get name => 'CQ WW';
  @override
  String get exchangeLabel => '59 Zone';
  @override
  int get exchangeAudioDigits => 2;
  @override
  ReceivedExchange get receivedExchange => receivedCqZone;
  @override
  String get scoringNotice =>
      'Single-band training score; DXCC and zone multipliers.';
  @override
  String get rulesSummary =>
      'You send: 59 + CQ zone\n'
      'They send: callsign + CQ zone\n'
      'Log: callsign + CQ zone';

  @override
  MyExchangePlan myExchangePlan({
    required String stationCallsign,
    required DxccManager dxccManager,
  }) => MyExchangePlan(fields: [cqZoneField()], sendsSerial: false);

  @override
  int pointsFor(QsoTableData qso, DxccManager dxcc, String station) {
    if (dxcc.findCallsignDxccId(qso.callsign) ==
        dxcc.findCallsignDxccId(station)) {
      return 0;
    }
    return dxcc.findCallSignContinent(qso.callsign) ==
            dxcc.findCallSignContinent(station)
        ? 1
        : 3;
  }
}

class ArrlDxDefinition extends NumericContestDefinition {
  const new();
  @override
  String get id => 'ARRL-DX';
  @override
  String get name => 'ARRL DX';
  @override
  String get exchangeLabel => '59 State/Province (W/VE) / 59 Power (DX)';
  @override
  int get exchangeAudioDigits => 0;
  @override
  ReceivedExchange get receivedExchange => receivedArrlDx;
  @override
  RegExp get allowExchangeRegex => RegExp('[0-9A-Za-z]');
  @override
  String get scoringNotice =>
      'Training profile; validate station category before official scoring.';
  @override
  String get rulesSummary =>
      'You send: W/VE - 59 + state/province; DX - 59 + power in watts\n'
      'They send: matching their own role\n'
      'Log: callsign + state/province or power';

  @override
  MyExchangePlan myExchangePlan({
    required String stationCallsign,
    required DxccManager dxccManager,
  }) {
    // W/VE operators send a state/province; DX operators send power. The
    // configured (or derived) value is what gets transmitted, and RUN refuses
    // to start until the field for this role is filled in.
    if (isWveDxcc(dxccManager.findCallsignDxccId(stationCallsign))) {
      return const MyExchangePlan(
        fields: [
          StationExchangeField(
            id: 'stateProvince',
            text: StationExchangeText(
              'State/Province',
              helperText: 'Two-letter state or province code',
            ),
            value: StationExchangeValue(numeric: false),
            callbacks: StationExchangeCallbacks(
              validator: isValidArrlStateProvince,
            ),
          ),
        ],
        sendsSerial: false,
      );
    }
    return const MyExchangePlan(
      fields: [
        StationExchangeField(
          id: 'power',
          text: StationExchangeText(
            'Power',
            helperText: 'Transmitter output in watts',
          ),
          value: StationExchangeValue(min: 1, max: 1500),
        ),
      ],
      sendsSerial: false,
    );
  }

  @override
  int pointsFor(QsoTableData qso, DxccManager dxcc, String station) => 3;
}

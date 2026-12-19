/// Which pieces of a QSO a replay speaks.
enum ReplayContent {
  both('both'),
  callOnly('call'),
  exchangeOnly('exchange');

  new(this.id);

  final String id;

  static ReplayContent fromId(String? id) => ReplayContent.values.firstWhere(
    (value) => value.id == id,
    orElse: () => ReplayContent.both,
  );
}

import 'package:ssb_runner/dxcc/prefix_row.dart';
import 'package:xml/xml.dart';

/// Parses the `cty.xml` document into prefix rows.
///
/// Used by `tool/generate_prefix_data.dart` to build the bundled TSV; the app
/// itself no longer parses XML at startup.
List<PrefixRow> parseDxccXml(String xmlString) {
  final document = XmlDocument.parse(xmlString);
  final root = document.rootElement;

  final prefixes = root.getElement('prefixes');
  final entities = root.getElement('entities');
  if (prefixes == null || entities == null) {
    return [];
  }

  final deletedIds = _deletedEntityIds(entities);
  final rows = <PrefixRow>[];
  for (final element in prefixes.childElements) {
    if (_hasEndMarker(element) || _isDeleted(element, deletedIds)) {
      continue;
    }
    rows.add(_rowFromElement(element));
  }
  return rows;
}

Set<String> _deletedEntityIds(XmlElement entities) {
  final ids = <String>{};
  for (final element in entities.childElements) {
    if (!_isDeletedElement(element)) {
      continue;
    }
    final id = element.getElement('adif')?.value ?? '';
    if (id.isNotEmpty) {
      ids.add(id);
    }
  }
  return ids;
}

bool _isDeletedElement(XmlElement element) => element.childElements.any(
  (child) => child.name.local == 'deleted' && child.value == 'true',
);

bool _hasEndMarker(XmlElement element) =>
    element.childElements.any((child) => child.name.local == 'end');

bool _isDeleted(XmlElement element, Set<String> deletedIds) {
  final dxccId = element.getElement('adif')?.innerText;
  return dxccId != null && deletedIds.contains(dxccId);
}

PrefixRow _rowFromElement(XmlElement element) => PrefixRow(
  call: element.getElement('call')?.innerText ?? '',
  dxccId: int.tryParse(element.getElement('adif')?.innerText ?? '') ?? 0,
  continent: element.getElement('cont')?.innerText ?? '',
  zones: (
    cqz: int.tryParse(element.getElement('cqz')?.innerText ?? ''),
    ituz: int.tryParse(element.getElement('ituz')?.innerText ?? ''),
  ),
);

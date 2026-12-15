import 'package:ssb_runner/contest_type/station_exchange.dart';

/// Structured validation result so the UI can format the message in the
/// active language instead of this domain layer carrying English text.
sealed class StationExchangeValidationError {
  const new(this.field);

  final StationExchangeField field;
}

final class StationExchangeMissing extends StationExchangeValidationError {
  const new(super.field);
}

final class StationExchangeInvalid extends StationExchangeValidationError {
  const new(super.field);
}

final class StationExchangeOutOfRange extends StationExchangeValidationError {
  const new(super.field, {required this.min, required this.max});

  final int min;
  final int max;
}

/// Returns the first problem with a required plan field, or null when valid.
StationExchangeValidationError? validateStationExchange({
  required MyExchangePlan plan,
  required StationExchangeContext context,
}) {
  final errors = validateStationExchangeAll(plan: plan, context: context);
  return errors.isEmpty ? null : errors.first;
}

/// Returns every problem with a required plan field, so the settings UI can
/// show all incomplete items at once instead of one per start attempt.
List<StationExchangeValidationError> validateStationExchangeAll({
  required MyExchangePlan plan,
  required StationExchangeContext context,
}) {
  if (plan.sendsSerial) return const [];
  final errors = <StationExchangeValidationError>[];
  for (final field in plan.fields) {
    final error = _validateField(field, context);
    if (error != null) errors.add(error);
  }
  return errors;
}

StationExchangeValidationError? _validateField(
  StationExchangeField field,
  StationExchangeContext context,
) {
  final value = context.valueOf(field);
  if (value == null || value.isEmpty) return StationExchangeMissing(field);
  if (field.numeric) return _validateNumericField(field, value);
  if (field.validator != null && !field.validator!(value)) {
    return StationExchangeInvalid(field);
  }
  return null;
}

StationExchangeValidationError? _validateNumericField(
  StationExchangeField field,
  String value,
) {
  final parsed = int.tryParse(value);
  if (parsed == null) return StationExchangeInvalid(field);
  final min = field.min;
  final max = field.max;
  if (min != null && parsed < min) {
    return StationExchangeOutOfRange(field, min: min, max: max!);
  }
  if (max != null && parsed > max) {
    return StationExchangeOutOfRange(field, min: min!, max: max);
  }
  return null;
}

/// Platform-neutral snapshot of a crash report.
///
/// `lib/ui/` must not import `catcher_2`, so the report mode converts the
/// third-party `Report` into this model before the page opens.
class CrashReportModel {
  const new({this.error, this.errorDetailsException});

  /// Primary error carried by the report.
  final Object? error;

  /// Exception attached to the error details, used when [error] is null.
  final Object? errorDetailsException;

  /// Error text shown on the page.
  Object? get displayError => error ?? errorDetailsException;
}

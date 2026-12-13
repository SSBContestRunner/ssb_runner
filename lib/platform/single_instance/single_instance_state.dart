import 'dart:async';

/// Releases the running page so another tab can take over.
typedef SingleInstanceShutdown = Future<void> Function();

/// Arms a challenge another tab forwarded to the running page.
///
/// [rawPayload] is the raw `?challenge=` value of the other tab. Returns
/// whether the running page accepted it.
typedef SingleInstanceChallengeHandler = bool Function(String rawPayload);

/// Hands the running page's callbacks to the browser coordinator.
///
/// The default implementation talks to `web/index.html`; tests pass a fake to
/// observe what the page registers.
typedef SingleInstanceInstaller = void Function({
  required SingleInstanceShutdown shutdown,
  required SingleInstanceChallengeHandler offerChallenge,
});

/// What the running page is doing, as seen by a tab waiting for it.
///
/// The names are the wire format of the hand-written coordinator in
/// `web/index.html`; renaming a value breaks the handshake.
enum SingleInstanceState {
  /// The page holds the lock but the app is not interactive yet.
  starting,

  /// Nothing is running and no write is pending, so a takeover is safe.
  idle,

  /// A timed run is in progress.
  training,

  /// A run is paused, or the resume countdown is on screen.
  paused,

  /// The run ended and its events and review are still being written.
  saving,

  /// A history backup is being restored over the database.
  importing,

  /// Startup failed; the page keeps the lock so retrying is an explicit act.
  failed;

  /// Whether the waiting tab may take over in this state.
  bool get allowsTakeover => this == SingleInstanceState.idle;
}

/// Publishes the running page state and owns the "still saving" window.
///
/// `ContestManager` reports a stop as soon as the run leaves the session phase,
/// but its event log and review are written asynchronously afterwards. Sending
/// `idle` there would let a takeover close the database mid-write, so a stop is
/// reported as [SingleInstanceState.saving] until the review event arrives or
/// the grace period expires.
class SingleInstanceStateTracker {
  new({required this.publish, this.savingGrace = const Duration(seconds: 3)});

  /// Receives every state change.
  final void Function(SingleInstanceState state) publish;

  /// How long a finished run is reported as saving without a review event.
  final Duration savingGrace;

  Timer? _savingTimer;
  SingleInstanceState _state = SingleInstanceState.starting;

  /// Depth of a foreground import, so nested or overlapping callers restore
  /// the state exactly once.
  int _importDepth = 0;

  SingleInstanceState get state => _state;

  void markStarting() => _set(SingleInstanceState.starting);

  void markFailed() => _set(SingleInstanceState.failed);

  void markIdle() => _set(SingleInstanceState.idle);

  void markTraining() => _set(SingleInstanceState.training);

  void markPaused() => _set(SingleInstanceState.paused);

  /// The session phase went back to idle: results are still being persisted.
  void markRunEnded() {
    _savingTimer?.cancel();
    _set(SingleInstanceState.saving);
    _savingTimer = Timer(savingGrace, () {
      _savingTimer = null;
      _set(SingleInstanceState.idle);
    });
  }

  /// The review event means the run is fully saved; fall back to idle early.
  void markReviewSaved() {
    if (_state != SingleInstanceState.saving) {
      return;
    }
    _savingTimer?.cancel();
    _savingTimer = null;
    _set(SingleInstanceState.idle);
  }

  /// A history backup is about to be written over the database.
  ///
  /// Only meaningful while the page is idle: a restore cannot start during a
  /// run, and a run that starts anyway keeps [SingleInstanceState.training]
  /// because [markImportFinished] never overwrites a state it did not set.
  void markImporting() {
    _importDepth++;
    if (_importDepth > 1) {
      return;
    }
    _savingTimer?.cancel();
    _savingTimer = null;
    _set(SingleInstanceState.importing);
  }

  /// The import finished; hand the page back to the state it had before.
  void markImportFinished() {
    if (_importDepth == 0) {
      return;
    }
    _importDepth--;
    if (_importDepth > 0) {
      return;
    }
    if (_state != SingleInstanceState.importing) {
      return;
    }
    _set(SingleInstanceState.idle);
  }

  void dispose() {
    _savingTimer?.cancel();
    _savingTimer = null;
  }

  void _set(SingleInstanceState next) {
    if (_state == next) {
      return;
    }
    _state = next;
    publish(next);
  }
}

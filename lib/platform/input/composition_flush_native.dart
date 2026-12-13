/// Native platforms report a collapsed composing range once the input method
/// commits, so the framework already re-runs the formatter chain.
void installWebCompositionFlush() {}

import '../models/scrobble_track.dart';

/// What a service did with one report.
enum ScrobbleOutcome {
  /// Accepted.
  ok,

  /// Reached the service, which threw the listen away itself — too short, a
  /// duplicate, or filtered out by the listener's own rules.
  ignored,

  /// Worth another attempt later: a dropped connection or a service hiccup.
  retry,

  /// The stored credentials are no longer valid, so retrying cannot help.
  unauthorized,
}

class ScrobbleResult {
  const ScrobbleResult(this.outcome, {this.message});

  const ScrobbleResult.ok() : this(ScrobbleOutcome.ok);

  final ScrobbleOutcome outcome;

  /// Service wording, kept for the settings screen's status line.
  final String? message;

  /// True when the listen needs no further attempt, whatever the service said
  /// about it.
  bool get isSettled =>
      outcome == ScrobbleOutcome.ok || outcome == ScrobbleOutcome.ignored;
}

/// A listening-history service. Two implementations exist: Last.fm and
/// ListenBrainz. Both take the same [ScrobbleTrack] so the queue in front of
/// them does not have to know which one will accept it.
abstract class Scrobbler {
  /// Shown in Settings, e.g. `Last.fm`.
  String get name;

  /// False while the listener has not connected an account yet.
  bool get isConfigured;

  /// Reports the track that just started, for the service's "now playing"
  /// display. Never retried: by the time a retry succeeded the track would
  /// already be over.
  Future<ScrobbleResult> nowPlaying(ScrobbleTrack track);

  /// Reports finished listens. Sent as one request so a backlog drains in a
  /// single round trip.
  Future<ScrobbleResult> scrobble(List<ScrobbleTrack> tracks);
}

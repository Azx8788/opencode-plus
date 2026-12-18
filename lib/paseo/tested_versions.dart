/// The one definition of which Paseo daemon versions this app has been
/// qualified against. Behavior that was once keyed to a single exact version
/// string (bounded history frames, browser launch, permission handling, GenUI,
/// certification) asks here instead.
///
/// Add a version only with runtime evidence for it. The previous daemon stays
/// listed so a phone that has not updated yet keeps working.
const Set<String> paseoTestedVersions = {'0.9.2', '0.11.2'};

/// Whether [version] (the number the daemon reported) is a tested release.
bool paseoSupports(String? version) =>
    version != null && paseoTestedVersions.contains(version);

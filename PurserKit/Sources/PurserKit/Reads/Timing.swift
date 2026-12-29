import os

/// Marks how long the app takes, for Instruments and for `scripts/bench`: names, times and counts,
/// never what a row says. A mark costs next to nothing while nobody records.
public enum Timing {
    public static let subsystem = "io.github.mlamoure.Purser"
    public static let category = "Performance"
    public static let posts = OSSignposter(subsystem: subsystem, category: category)
}

import Foundation

/// Where a series is in its publication, whichever service said so. Installed
/// sources send a number, MangaBaka and AniList a word; every page shows the
/// same label for the same status.
///
/// This is about the series, never about the person: what they are reading,
/// finished or paused is `TrackingStatusTone`.
public enum PublicationStatus: String, CaseIterable, Sendable {
    case ongoing, completed, publishingFinished, hiatus, cancelled, upcoming, licensed, unknown

    /// The status an extension reports (`SManga.status`). Zero, and any number
    /// extensions don't define, is unknown.
    public init(sourceCode: Int) {
        switch sourceCode {
        case 1: self = .ongoing
        case 2: self = .completed
        case 3: self = .licensed
        case 4: self = .publishingFinished
        case 5: self = .cancelled
        case 6: self = .hiatus
        default: self = .unknown
        }
    }

    /// The status a catalog names, in any of the spellings in use.
    public init(name: String?) {
        let words = (name ?? "").lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        switch words {
        case "releasing", "ongoing", "publishing", "airing": self = .ongoing
        case "completed", "complete", "finished", "ended": self = .completed
        case "publishing finished": self = .publishingFinished
        case "hiatus", "on hiatus", "paused": self = .hiatus
        case "cancelled", "canceled", "discontinued": self = .cancelled
        case "upcoming", "not yet released", "announced": self = .upcoming
        case "licensed": self = .licensed
        default: self = .unknown
        }
    }

    public var label: String {
        switch self {
        case .ongoing: return L("Ongoing")
        case .completed: return L("Completed")
        case .publishingFinished: return L("Finished")
        case .hiatus: return L("On hiatus")
        case .cancelled: return L("Cancelled")
        case .upcoming: return L("Upcoming")
        case .licensed: return L("Licensed")
        case .unknown: return L("Unknown")
        }
    }
    public var isKnown: Bool { self != .unknown }
}

extension SourceManga {
    public var publicationStatus: PublicationStatus { PublicationStatus(sourceCode: status) }
}

extension MangaBakaSeries {
    public var publicationStatus: PublicationStatus { PublicationStatus(name: status) }
}

extension Anime {
    /// Where an anime is in its broadcast. Unknown when AniList sent no status.
    public var releaseStatusLabel: String {
        if isCurrentlyAiring { return L("Airing now") }
        switch status {
        case "RELEASING": return L("Airing now")
        case "FINISHED": return L("Finished")
        case "NOT_YET_RELEASED": return L("Upcoming")
        case "HIATUS": return L("On hiatus")
        case "CANCELLED": return L("Cancelled")
        default: return L("Unknown")
        }
    }
}

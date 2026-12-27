import SwiftUI
import AnimeCore

/// Display branding is separate from persistence, bundle IDs and URL schemes so
/// this release updates existing installations without losing their saved data.
enum AniNextBrand {
    /// Behind the launch artwork. The same as in CinematicLaunchScreen and scripts/build-launch-artwork.py.
    static let background = Color(uiColor: Theme.uiColor(ThemeRGB(hex: "121215")!))
}

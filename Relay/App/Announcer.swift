import SwiftUI

/// The one way Relay speaks to VoiceOver. Announcements wait their turn behind whatever is being read.
enum Announcer {
    static func say(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

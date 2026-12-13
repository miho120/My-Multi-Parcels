import UIKit
import ParcelKit

/// Potwierdzamy rezultat także po użyciu akcji VoiceOver z wiersza lub z menu.
/// Treść schowka może zawierać kod odbioru albo dane kontaktowe.
@MainActor
enum AppClipboard {
    static func copy(_ text: String) {
        UIPasteboard.general.string = text
        UIAccessibility.post(notification: .announcement, argument: L("Skopiowano"))
    }
}

import DAWUI
import Foundation

/// Arrange posts `.soriOpenPianoRoll` (object: store, userInfo: region ID);
/// the dock listens for `DockView.openPianoRoll` (object: region ID). Forward one to the other.
enum PianoRollBridge {
    static func forward(_ note: Notification) {
        guard let regionID = note.userInfo?[SoriNotificationKey.regionID] as? UUID else { return }
        NotificationCenter.default.post(name: DockView.openPianoRoll, object: regionID)
    }
}

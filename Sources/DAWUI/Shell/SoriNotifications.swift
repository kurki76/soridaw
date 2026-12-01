import Foundation

public extension Notification.Name {
    /// Posted when the user double-clicks a region in the arrange view.
    /// `object` is the `ProjectStore`; `userInfo[SoriNotificationKey.regionID]` is the region `UUID`.
    /// The dock (editors-ui) should switch to its piano-roll tab and show that region.
    static let soriOpenPianoRoll = Notification.Name("SoriDAW.openPianoRoll")
}

public enum SoriNotificationKey {
    public static let regionID = "regionID"
}

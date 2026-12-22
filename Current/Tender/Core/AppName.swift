import Foundation

/// The name people see. Change it in one place: APP_DISPLAY_NAME in AppName.xcconfig.
/// The app reads that value back from its own Info.plist, so text and icon always match.
public enum AppName {
    public static let text = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "This app"
}

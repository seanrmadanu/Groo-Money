import Foundation

/// Logins handed to friends for trying the app. They sign in like anyone else,
/// but their banks come from the test bank server and hold made-up money.
/// ".example" is reserved, so nobody can own one of these addresses.
public enum TestLogin {
    public static let domain = "friends.groomoney.example"
    public static func matches(_ email: String) -> Bool { email.lowercased().hasSuffix("@" + domain) }
}

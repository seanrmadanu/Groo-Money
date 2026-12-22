import Foundation

/// Turns an account-service failure into something a person can act on.
public struct SignInProblem: LocalizedError, Equatable, Sendable {
    public var code: String
    public var message: String
    /// The saved sign-in can never work again, so the person has to sign in.
    public var endsSession: Bool
    public var errorDescription: String? { message }

    public init(code raw: String) {
        // Firebase sends codes such as "WEAK_PASSWORD : Password should be at least 6 characters".
        code = raw.split(whereSeparator: { $0 == " " || $0 == ":" }).first.map(String.init) ?? ""
        endsSession = ["TOKEN_EXPIRED", "INVALID_REFRESH_TOKEN", "INVALID_ID_TOKEN", "USER_NOT_FOUND", "USER_DISABLED", "CREDENTIAL_TOO_OLD_LOGIN_AGAIN"].contains(code)
        message = switch code {
        case "INVALID_LOGIN_CREDENTIALS", "INVALID_PASSWORD", "EMAIL_NOT_FOUND": "That email and password don’t match. Check both, or reset your password."
        case "INVALID_EMAIL", "MISSING_EMAIL": "Enter a complete email address, such as name@example.com."
        case "MISSING_PASSWORD": "Enter your password."
        case "EMAIL_EXISTS": "An account already uses this email. Choose Sign In instead."
        case "WEAK_PASSWORD", "PASSWORD_DOES_NOT_MEET_REQUIREMENTS": "Choose a stronger password, then try again."
        case "TOO_MANY_ATTEMPTS_TRY_LATER": "Too many attempts. Wait a few minutes, then try again."
        case "USER_DISABLED": "This account has been turned off."
        case "TOKEN_EXPIRED", "INVALID_REFRESH_TOKEN", "INVALID_ID_TOKEN", "USER_NOT_FOUND", "CREDENTIAL_TOO_OLD_LOGIN_AGAIN": "Your sign-in has expired. Sign in again to continue."
        case "OPERATION_NOT_ALLOWED", "CONFIGURATION_NOT_FOUND", "PASSWORD_LOGIN_DISABLED": "This way of signing in isn’t turned on yet."
        case "NEEDS_CONFIRMATION": "This email already has a password. Choose Continue with email and sign in with it."
        default: raw.contains("API_KEY") || raw.contains("PROJECT") ? "Sign-in isn’t set up correctly in this version of the app." : "Sign-in couldn’t be completed. Try again."
        }
    }

    public static func text(for error: Error) -> String {
        guard let error = error as? URLError else { return error.localizedDescription }
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return "You’re offline. Connect to the internet, then try again."
        default: return "The sign-in service didn’t answer. Try again in a moment."
        }
    }
}

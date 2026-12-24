import SwiftUI
import UserNotifications

/// Account entry point. Never unlock a personal ledger from a provider button.
/// Authentication and per-user storage must be configured before enabling these actions.
struct WelcomeLoginView: View {
    @Environment(AccountAuth.self) private var auth
    @State private var emailForm = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack {
                    Image("FlowerMark").resizable().scaledToFit().frame(height: 30).accessibilityHidden(true)
                    Text(AppName.text).font(.system(.title, design: .serif).weight(.semibold)).foregroundStyle(Ink.heading)
                }.padding(.top, 30).accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Sign in to \(AppName.text)")
                        .font(.largeTitle.bold()).foregroundStyle(Ink.heading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Sign in or create an account to start your ledger.")
                        .font(.body).foregroundStyle(Ink.muted)
                }
                PaperCard {
                    VStack(spacing: Gap.item) {
                        Button { emailForm = true } label: {
                            Label("Continue with email", systemImage: "envelope")
                                .frame(maxWidth: .infinity, minHeight: 52)
                        }.buttonStyle(PrimaryButton())
                        Button { Task { await auth.googleLogin() } } label: {
                            HStack(spacing: 12) {
                                Image("GoogleSignInLogo")
                                    .frame(width: 20, height: 20)
                                    .accessibilityHidden(true)
                                Text("Continue with Google")
                                    .font(.headline)
                                    .foregroundStyle(Color(red: 227.0 / 255, green: 227.0 / 255, blue: 227.0 / 255))
                                    .multilineTextAlignment(.center)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(
                                Color(red: 19.0 / 255, green: 19.0 / 255, blue: 20.0 / 255),
                                in: RoundedRectangle(cornerRadius: Round.control)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: Round.control)
                                    .strokeBorder(Color(red: 142.0 / 255, green: 145.0 / 255, blue: 143.0 / 255))
                            }
                        }.buttonStyle(.plain)
                        // Apple and phone sign-in aren't offered until they work.
                    }
                }
                VStack(alignment: .leading, spacing: Gap.item) {
                    if auth.busy { ProgressView("Signing in…") }
                    if !emailForm { SignInMessage() }
                    Text("Connecting Gmail for subscription notices is a separate, optional step.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                }
                #if DEBUG && targetEnvironment(simulator)
                if TestAccounts.isOn { TestAccountsCard() }
                #endif
                Spacer(minLength: 8)
            }
            .padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .background { WelcomeGlow() }
        .foregroundStyle(Ink.green)
        .disabled(auth.busy)
        .sheet(isPresented: $emailForm, onDismiss: { auth.clearMessage() }) { NavigationStack { EmailAccountView() } }
        .accessibilityIdentifier("welcome-login")
    }
}

/// The latest sign-in result. Good news isn't colored as a warning.
struct SignInMessage: View {
    @Environment(AccountAuth.self) private var auth
    var body: some View {
        if let message = auth.message {
            Text(message).font(.footnote).foregroundStyle(auth.messageIsNotice ? Ink.green : Ink.warning)
                .accessibilityIdentifier("sign-in-message")
        }
    }
}

/// Shown when the service no longer accepts the saved login. The ledger stays usable.
struct SignInExpiredNotice: View {
    @Environment(AccountAuth.self) private var auth
    @State private var signingIn = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Your sign-in has expired", systemImage: "person.crop.circle.badge.exclamationmark").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.warning)
            Text("Your ledger is still here. Sign in again to update your bank and cloud copy.").font(.footnote).foregroundStyle(Ink.muted)
            Button("Sign In Again") { auth.clearMessage(); signingIn = true }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.green).frame(minHeight: 44).buttonStyle(.plain)
                .accessibilityIdentifier("sign-in-again")
        }
        .sheet(isPresented: $signingIn, onDismiss: { auth.clearMessage() }) {
            NavigationStack { EmailAccountView(renewing: auth.email) }
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// What the whole phone is holding, so a sign-out can be checked.
struct TestAccountsWaiting: View {
    @State private var text = ""
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Ink.muted).accessibilityIdentifier("test-waiting").task {
            while !Task.isCancelled {
                let reminders = await UNUserNotificationCenter.current().pendingNotificationRequests().count
                let requests = ["openShopping", QuickActionsIntent.pendingKey, "pendingAIConnection"].filter { UserDefaults.standard.object(forKey: $0) != nil }.count
                text = "Waiting on this phone: \(reminders) reminders, \(requests) requests"
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
private struct TestAccountsCard: View {
    @Environment(AccountAuth.self) private var auth
    var body: some View {
        PaperCard {
            Text("Test accounts").font(.headline)
            Text("Made-up people with different data. Nothing here reaches a real service.").font(.footnote).foregroundStyle(Ink.muted)
            ForEach(TestAccounts.people, id: \.id) { person in
                Button("Sign in as " + person.name) { Task { await auth.emailLogin(person.email, password: person.password, create: false) } }
                    .buttonStyle(.bordered).frame(minHeight: 44)
            }
            TestAccountsWaiting()
        }
    }
}
#endif

struct EmailAccountView: View {
    @Environment(AccountAuth.self) private var auth
    @Environment(\.dismiss) private var dismiss
    /// The email of an expired sign-in. This form then only signs in, and closes when done.
    var renewing: String? = nil
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var create = false
    private var passwordContentType: UITextContentType {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        // The simulator's automatic strong-password cover intercepts synthetic
        // typing. Only the offline signup fixture uses ordinary secure entry.
        if arguments.contains("--ui-testing") && arguments.contains("--signup-ui-test") { return .password }
        #endif
        return create ? .newPassword : .password
    }
    var body: some View {
        PaperForm {
            if renewing == nil {
                PaperSegments(title: "Account", selection: $create, options: [(false, "Sign In"), (true, "Create Account")])
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if create { TextField("Full name", text: $name, prompt: .hint("Full name")).textContentType(.name).textInputAutocapitalization(.words).accessibilityIdentifier("signup-full-name") }
            TextField("Email", text: $email, prompt: .hint("Email")).textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password, prompt: .hint("Password")).textContentType(passwordContentType)
            if create { Text("Use at least 6 characters, or the stronger password required by this app’s account policy.").font(.caption) }
            Button(create ? "Create Account" : "Sign In") { Task { await auth.emailLogin(email, password: password, create: create, name: name) } }
                .disabled(!email.contains("@") || password.isEmpty || (create && (password.count < 6 || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 80)) || auth.busy)
                .accessibilityIdentifier("email-auth-submit")
            if !create {
                Button("Forgot Password?") { Task { await auth.resetPassword(email) } }.disabled(!email.contains("@") || auth.busy)
                if !email.contains("@") { Text("To reset your password, enter your email first.").font(.caption).foregroundStyle(Ink.muted) }
            }
            if renewing != nil { Button("Continue with Google") { Task { await auth.googleLogin() } }.disabled(auth.busy) }
            if auth.busy { ProgressView("Connecting…") }
            SignInMessage()
        }.paperForm().navigationTitle(create ? "Create Account" : "Sign In")
            .toolbar { Button("Close") { dismiss() }.disabled(auth.busy) }
            .interactiveDismissDisabled(auth.busy)
            .onAppear { if let renewing, email.isEmpty { email = renewing } }
            .onChange(of: create) { _, _ in auth.clearMessage() }
            .onChange(of: auth.sessionExpired) { _, expired in if renewing != nil && !expired { dismiss() } }
            .onDisappear { password = "" }
    }
}

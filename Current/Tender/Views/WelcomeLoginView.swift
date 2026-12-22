import SwiftUI
import AuthenticationServices

/// Account entry point. Never unlock a personal ledger from a provider button.
/// Authentication and per-user storage must be configured before enabling these actions.
struct WelcomeLoginView: View {
    @Environment(AccountAuth.self) private var auth
    @State private var emailForm = false
    @State private var selectedMethod: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack {
                    Image(systemName: "leaf.circle").font(.title)
                    Text("tender").font(.system(.title, design: .serif).weight(.semibold)).foregroundStyle(Ink.heading)
                }.padding(.top, 30).accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Sign in to Money App")
                        .font(.largeTitle.bold()).foregroundStyle(Ink.heading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Sign in or create an account to start your ledger.")
                        .font(.body).foregroundStyle(Ink.muted)
                }
                PaperCard {
                    VStack(spacing: 14) {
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
                                in: RoundedRectangle(cornerRadius: 18)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 18)
                                    .strokeBorder(Color(red: 142.0 / 255, green: 145.0 / 255, blue: 143.0 / 255))
                            }
                        }.buttonStyle(.plain)
                        // Native Apple styling; no authorization request until account setup is complete.
                        SignInWithAppleButton(.continue) { _ in } onCompletion: { _ in }
                            .signInWithAppleButtonStyle(.black)
                            .frame(height: 54).clipShape(RoundedRectangle(cornerRadius: 18))
                            .allowsHitTesting(false).accessibilityHidden(true)
                            .overlay {
                                Button { selectedMethod = "Apple" } label: { Color.clear.contentShape(Rectangle()) }
                                    .accessibilityLabel("Continue with Apple")
                            }
                        Button { selectedMethod = "Phone" } label: {
                            Label("Continue with phone", systemImage: "iphone")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                                .background(Ink.periodControl, in: RoundedRectangle(cornerRadius: 18))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Ink.line))
                        }.buttonStyle(.plain)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    if auth.busy { ProgressView("Signing in…") }
                    if let message = auth.message { Text(message).font(.footnote).foregroundStyle(Ink.warning) }
                    Text("Apple and phone sign-in require additional setup.").font(.footnote).foregroundStyle(Ink.muted)
                    Text("Connecting Gmail for subscription notices is a separate, optional step.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 8)
            }
            .padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .background { WelcomeGlow() }
        .foregroundStyle(Ink.green)
        .disabled(auth.busy)
        .sheet(isPresented: $emailForm) { NavigationStack { EmailAccountView() } }
        .accessibilityIdentifier("welcome-login")
        .alert("Sign-in isn't available yet", isPresented: Binding(get: { selectedMethod != nil }, set: { if !$0 { selectedMethod = nil } })) {
            Button("OK") { selectedMethod = nil }
        } message: {
            Text("\(selectedMethod ?? "Account") sign-in still needs account-service configuration. No account has been created and your saved financial data has not been opened.")
        }
    }
}

struct EmailAccountView: View {
    @Environment(AccountAuth.self) private var auth
    @Environment(\.dismiss) private var dismiss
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
            PaperSegments(title: "Account", selection: $create, options: [(false, "Sign In"), (true, "Create Account")])
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            if create { TextField("Full name", text: $name, prompt: .hint("Full name")).textContentType(.name).textInputAutocapitalization(.words).accessibilityIdentifier("signup-full-name") }
            TextField("Email", text: $email, prompt: .hint("Email")).textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password, prompt: .hint("Password")).textContentType(passwordContentType)
            if create { Text("Use at least 6 characters, or the stronger password required by this app’s account policy.").font(.caption) }
            Button(create ? "Create Account" : "Sign In") { Task { await auth.emailLogin(email, password: password, create: create, name: name) } }
                .disabled(!email.contains("@") || password.isEmpty || (create && (password.count < 6 || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 80)) || auth.busy)
                .accessibilityIdentifier("email-auth-submit")
            Button("Forgot Password?") { Task { await auth.resetPassword(email) } }.disabled(!email.contains("@") || auth.busy)
            if auth.busy { ProgressView("Connecting…") }
            if let message = auth.message { Text(message).font(.footnote).foregroundStyle(Ink.warning) }
        }.paperForm().navigationTitle(create ? "Create Account" : "Sign In")
            .toolbar { Button("Close") { dismiss() }.disabled(auth.busy) }
            .interactiveDismissDisabled(auth.busy)
            .onDisappear { password = "" }
    }
}

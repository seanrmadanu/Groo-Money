import SafariServices
import SwiftUI

/// Apple's own browser. This app can't read the page or what someone types there.
private struct SafariPage: UIViewControllerRepresentable {
    var url: URL
    var close: () -> Void
    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        var close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { close() }
    }
    func makeCoordinator() -> Coordinator { Coordinator(close: close) }
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let page = SFSafariViewController(url: url)
        page.dismissButtonStyle = .done
        page.delegate = context.coordinator
        return page
    }
    func updateUIViewController(_ page: SFSafariViewController, context: Context) { context.coordinator.close = close }
}

/// Claude's or ChatGPT's setup page, opened inside the app. Allow appears on top of it,
/// because closing the page would stop it from finishing.
struct AIConnectionBrowser: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var provider: AssistantProvider
    var connected: () -> Void
    @State private var request: AIAuthorizationRequest?
    /// Allowed, while the page finishes.
    @State private var finishing: AssistantProvider?
    @State private var done = false
    @State private var problem: String?
    @State private var copied: String?
    var body: some View {
        VStack(spacing: 0) {
            help.font(.subheadline).frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 16).padding(.vertical, 6).background(Ink.paper)
            SafariPage(url: provider == .chatgpt ? AIConnectionsClient.chatGPTPlugins : AIConnectionsClient.addToClaude) { dismiss() }.ignoresSafeArea(edges: .bottom)
        }
        .onAppear { store.aiBrowserOpen = true }
        .onDisappear { store.aiBrowserOpen = false }
        .onChange(of: store.pendingAIAuthorization) { _, _ in Task { await ask() } }
        .task(id: finishing) { await waitToFinish() }
        .sheet(item: $request) { request in
            NavigationStack { AIConnectionApproval(request: request, overPage: true) { problem = nil; finishing = request.provider } }
        }
    }
    @ViewBuilder private var help: some View {
        if done {
            HStack {
                Label("Connected", systemImage: "checkmark.circle.fill").fontWeight(.semibold).foregroundStyle(Ink.accent).accessibilityIdentifier("ai-browser-connected")
                Spacer()
                copy("Copy a Test Message", AIPromptRow.eggs)
            }
        } else if finishing != nil {
            HStack(spacing: 10) { ProgressView(); Text("Finishing. If you see Continue, tap it.") }
        } else if let problem {
            Text(problem).foregroundStyle(Ink.warning)
        } else if provider == .chatgpt {
            HStack {
                copy("Copy Name", AppName.text)
                Spacer()
                copy("Copy Address", AIConnectionsClient.address)
            }
        } else {
            Text("Tap Add, then Connect.")
        }
    }
    private func copy(_ title: String, _ value: String) -> some View {
        Button(copied == value ? "Copied" : title, systemImage: copied == value ? "checkmark" : "doc.on.doc") { UIPasteboard.general.string = value; copied = value }
            .fontWeight(.semibold).accessibilityLabel(copied == value ? "Copied" : title)
    }
    /// The page's Open button brings its request here.
    private func ask() async {
        guard let pending = store.pendingAIAuthorization else { return }
        store.pendingAIAuthorization = nil
        do { request = try await store.aiClient.call("v3/authorize/" + pending); problem = nil }
        catch { problem = error.localizedDescription }
    }
    private func waitToFinish() async {
        guard let waiting = finishing else { return }
        for _ in 0..<40 {
            if let list: AIConnectionList = try? await store.aiClient.call("v3/connections"), list.connections.contains(where: { $0.provider == waiting }) {
                finishing = nil; done = true; connected(); return
            }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
        }
        finishing = nil
        problem = "\(provider.name) hasn’t finished. Look for a Continue button on the page, or start again."
    }
}

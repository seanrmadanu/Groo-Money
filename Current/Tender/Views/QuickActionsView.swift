import SwiftUI

struct QuickActionsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            NavigationLink {
                VoiceModeView()
            } label: {
                Label("Nova", systemImage: "sparkles")
            }
            .accessibilityIdentifier("quick-actions-voice")

            NavigationLink {
                ShoppingView()
            } label: {
                Label("Shopping Mode", systemImage: "basket")
            }
            .accessibilityIdentifier("quick-actions-shopping")

            NavigationLink {
                SubscriptionCaptureView { dismiss() }
            } label: {
                Label("Track Subscription", systemImage: "repeat")
            }
            .accessibilityIdentifier("quick-actions-subscription")
        }
        .paperForm()
        .navigationTitle("Quick Actions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
    }
}

private struct SubscriptionCaptureView: View {
    let onSaved: () -> Void
    @Environment(\.scenePhase) private var phase
    @FocusState private var inputFocused: Bool
    @State private var text = ""
    @State private var speech = ShoppingSpeech()
    @State private var draft: SubscriptionDraft?
    @State private var reviewing = false

    var body: some View {
        PaperForm {
            Section {
                TextField("Subscription or trial details", text: $text, prompt: .hint("Subscription or trial details"), axis: .vertical)
                    .lineLimit(3...6)
                    .focused($inputFocused)
                    .disabled(speech.recording)
                    .accessibilityIdentifier("subscription-capture-text")

                Button(speech.recording ? "Stop Dictation" : "Dictate Details", systemImage: speech.recording ? "stop.circle" : "mic") {
                    inputFocused = false
                    if speech.recording { speech.stop() }
                    else { Task { await speech.start(appendingTo: text) } }
                }
                if let message = speech.message {
                    Text(message).font(.footnote).foregroundStyle(Ink.muted)
                }
            }
            Section {
                Button(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Enter Details Manually" : "Review Details") {
                    speech.stop()
                    inputFocused = false
                    draft = SubscriptionQuickCapture.parse(text)
                    reviewing = true
                }
                .accessibilityIdentifier("subscription-capture-review")
            }
        }
        .paperForm()
        .navigationTitle("Track Subscription")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $reviewing) {
            if let draft { RecurringForm(quickDraft: draft, onSaved: onSaved) }
        }
        .onChange(of: speech.text) { _, transcript in text = transcript }
        .onChange(of: phase) { _, newPhase in if newPhase == .background { speech.stop() } }
        .onDisappear { speech.stop() }
    }
}

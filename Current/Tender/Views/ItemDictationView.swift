import SwiftUI

struct ItemDictationView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var speech = ShoppingSpeech()
    @State private var label = ""
    @State private var alternatives: [String] = []
    let vocabulary: [String]
    var useShoppingPlan: ((String) -> Void)? = nil
    let onUse: (String) -> Void

    var body: some View {
        PaperForm {
            Section {
                TextField("Item name", text: $label, prompt: .hint("Item name"), axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .disabled(speech.recording || speech.finishing)
                    .accessibilityIdentifier("dictated-item-name")
                Button {
                    if speech.recording { speech.finish() }
                    else {
                        alternatives = []
                        Task { await speech.start(context: vocabulary, singlePhrase: true) }
                    }
                } label: {
                    Label(speech.recording ? "Stop Listening" : "Speak", systemImage: speech.recording ? "stop.circle.fill" : "mic")
                        .frame(minHeight: 44)
                }
                .disabled(speech.finishing)
                if let message = speech.message { Text(message).foregroundStyle(Ink.muted) }
            }
            if !alternatives.isEmpty {
                Section(caps: "Other Matches") {
                    ForEach(alternatives, id: \.self) { alternative in Button(alternative) { label = alternative } }
                }
            }
            if let useShoppingPlan, canUse {
                Button("Use as Shopping Plan") { useShoppingPlan(cleanedLabel); dismiss() }
            }
        }
        .navigationTitle("Dictate Item Name")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Use Name") { onUse(cleanedLabel); dismiss() }.disabled(!canUse)
            }
        }
        .onChange(of: speech.text) { _, result in if !result.isEmpty { label = result } }
        .onChange(of: speech.alternatives) { _, results in
            let choices = ItemDictation.choices(recognized: results, vocabulary: vocabulary)
            if let first = choices.first { label = first; alternatives = Array(choices.dropFirst()) }
        }
        .onChange(of: speech.finishing) { wasFinishing, finishing in
            if wasFinishing && !finishing, speech.alternatives.isEmpty,
               let result = ItemDictation.choices(recognized: [speech.text], vocabulary: vocabulary).first {
                label = result
            }
        }
        .onChange(of: phase) { _, phase in if phase == .background { speech.stop() } }
        .onDisappear { speech.stop() }
    }

    private var cleanedLabel: String { label.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canUse: Bool { !speech.recording && !speech.finishing && (1...120).contains(cleanedLabel.count) }
}

extension Ledger {
    func itemDictationVocabulary(current: String) -> [String] {
        ItemDictation.vocabulary(current: current, recent: groceries.reversed().lazy.map(\.name))
    }
}

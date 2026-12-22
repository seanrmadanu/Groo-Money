import SwiftUI
import AVFoundation

struct VoiceModeView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editing: Bool

    var initialRequest: TenderVoiceRequest.Input? = nil
    var onHome: (() -> Void)? = nil
    var embeddedMessages: Binding<Bool>? = nil
    var embeddedCaptureToggle: UUID? = nil
    var closeInline: (() -> Void)? = nil
    @Environment(\.accessibilityReduceTransparency) private var solid

    private var isEmbedded: Bool { embeddedMessages != nil }

    @State private var audio = NovaAudio()
    @State private var transcript = ""
    @State private var conversation: [NovaMessage] = []
    @State private var aliases: [String: String] = [:]
    @State private var latestReply: NovaMessage?
    @State private var lastSpendingRequest: String?
    @State private var proposal: Proposal?
    @State private var saving = false
    @State private var interpretation: Task<Void, Never>?
    @State private var suggestedRoute: SuggestedRoute?
    @State private var sessionID = UUID()
    @State private var visible = false
    @State private var awaitingCapture = false
    @State private var handledRequestID: UUID?
    @State private var firstRequestWasVoice: Bool?
    @State private var speechPreference: Bool?
    @State private var rate = NovaSpeechRate.normal
    @State private var voiceID = ""
    @State private var settings: SettingsSheet?
    @State private var command: VoiceCommand?
    @State private var opening = false
    @State private var nearBottom = true
    @State private var scrollRequest = UUID()
    @State private var novaOrbFrame = CGRect.zero

    private let examples = ["Account balances", "Spending this month", "My groceries", "Add two oat milks to groceries"]
    private var spokenReplies: Bool { speechPreference ?? firstRequestWasVoice ?? false }
    private var canInteract: Bool { visible && !opening && phase == .active && identity.isCurrent }
    private var readyToSend: Bool {
        canInteract && !audio.isCapturing && interpretation == nil && !saving && proposal == nil && !draft.isEmpty
    }
    private var draft: String { transcript.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var voiceEnabled: Bool { canInteract && !saving && interpretation == nil && proposal == nil }
    private var wakeListening: Bool { initialRequest?.startsListening == true && audio.isListening }
    private var identity: AccountIdentity {
        AccountIdentity(scope: store.accountScope, hasAuth: store.accountAuth != nil, key: store.accountAuth?.storageKey)
    }
    private var status: String {
        if audio.isListening { return "Listening" }
        if audio.isStarting { return "Starting microphone" }
        if audio.isCapturing || interpretation != nil || saving { return "Thinking" }
        if audio.isSpeaking { return "Speaking" }
        return "Ready"
    }

    private struct AccountIdentity: Equatable {
        let scope: String?
        let hasAuth: Bool
        let key: String?
        var isCurrent: Bool { hasAuth ? (scope != nil && scope == key) : scope == nil }
    }

    private struct Proposal {
        let change: VoiceChange
        let ledger: Ledger
        let identity: AccountIdentity
    }

    private struct SuggestedRoute {
        let title: String
        let command: VoiceCommand
    }

    private struct SilenceWatch: Equatable {
        let active: Bool
        let transcript: String
    }

    private enum SettingsSheet: String, Identifiable {
        case shortcuts, speech
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let embeddedMessages {
                if embeddedMessages.wrappedValue {
                    NavigationStack { conversationScreen }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    compactVoiceStatus
                }
            } else {
                conversationScreen
            }
        }
        .sheet(item: $settings) { item in
            switch item {
            case .shortcuts: NovaShortcutsSheet(aliases: $aliases)
            case .speech:
                NovaSpeechSettings(
                    spokenReplies: Binding(get: { spokenReplies }, set: { setSpeaking($0) }),
                    rate: $rate, voiceID: $voiceID, preview: { play("Hi, I’m Nova. What would you like to check?") }
                )
            }
        }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            suspend()
        }
        .onChange(of: identity) { _, _ in
            settings = nil
            opening = false
            command = nil
            clearChat()
        }
        .onChange(of: phase) { _, phase in
            if phase != .active { suspend(discardProposal: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            guard notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            suspend(discardProposal: false)
        }
        .onChange(of: audio.transcript) { _, text in
            if awaitingCapture, canInteract, !text.isEmpty { transcript = text }
        }
        .onChange(of: audio.isCapturing) { _, capturing in
            if !capturing { finishCapture() }
        }
        .task(id: canInteract ? initialRequest : nil) {
            guard let initialRequest, initialRequest.id != handledRequestID, canInteract else { return }
            handledRequestID = initialRequest.id
            transcript = initialRequest.text
            if initialRequest.startsListening { await startCapture() }
            else if !draft.isEmpty { submit(fromVoice: true) }
        }
        .task(id: SilenceWatch(active: audio.isListening, transcript: audio.transcript)) {
            guard audio.isListening else { return }
            let timeout = audio.transcript.isEmpty ? 15.0 : 2.0
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            audio.finishCapture()
        }
        .onChange(of: embeddedCaptureToggle) { _, _ in
            guard isEmbedded, canInteract else { return }
            toggleListening()
        }
        .onChange(of: embeddedMessages?.wrappedValue) { _, shown in
            if shown == true {
                // Switching to text retains the current draft but releases the microphone.
                if audio.isCapturing { stopAudio() }
            } else if shown == false {
                editing = false
                opening = false
                command = nil
            }
        }
        .onChange(of: proposal != nil) { _, needsReview in
            if needsReview { embeddedMessages?.wrappedValue = true }
        }
        .onChange(of: suggestedRoute != nil) { _, needsReview in
            if needsReview { embeddedMessages?.wrappedValue = true }
        }
    }

    private var conversationScreen: some View {
        VStack(spacing: 0) {
            header
            PaperDivider()
            chat
        }
        .background {
            PaperBackground()
                .environment(\.novaWeaveOrigin, !isEmbedded && wakeListening && !novaOrbFrame.isEmpty
                    ? CGPoint(x: novaOrbFrame.midX, y: novaOrbFrame.midY) : nil)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .navigationTitle("Nova")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isEmbedded {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        visible = false
                        clearChat()
                        dismiss()
                    }
                    .frame(minHeight: 44)
                }
            }
            ToolbarItem(placement: .primaryAction) { settingsMenu }
        }
        .navigationDestination(isPresented: $opening) {
            if let command { destination(for: command) }
        }
    }

    private var compactVoiceStatus: some View {
        HStack(spacing: 0) {
            Button(action: toggleListening) {
                AssistantOrb(size: 29, isPlaying: audio.isCapturing || audio.isSpeaking)
                    .frame(width: 48, height: 56).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Nova")
            .accessibilityHint("Start or stop listening")
            .accessibilityIdentifier("nova-capture-toggle")
            VStack(alignment: .leading, spacing: 2) {
                Text(wakeListening ? "Nova is listening" : status)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("nova-status")
                if let message = audio.message {
                    Text(message).font(.caption).foregroundStyle(Ink.muted).lineLimit(2)
                } else if status == "Ready", let latestReply {
                    Text(latestReply.text).font(.caption).foregroundStyle(Ink.muted).lineLimit(2)
                } else if status == "Ready" {
                    Text("Tap Nova to speak.").font(.caption).foregroundStyle(Ink.muted)
                }
            }
            Spacer(minLength: 0)
            iconButton(spokenReplies || audio.isSpeaking ? "Mute replies" : "Unmute replies",
                       icon: spokenReplies || audio.isSpeaking ? "speaker.wave.2" : "speaker.slash") {
                setSpeaking(!(spokenReplies || audio.isSpeaking))
            }
            iconButton("Message", icon: "bubble.left") { embeddedMessages?.wrappedValue = true }
                .accessibilityIdentifier("nova-message-toggle")
            iconButton("Close", icon: "xmark") { closeInline?() }
                .accessibilityIdentifier("nova-close")
        }
        .foregroundStyle(Ink.heading)
        .frame(minHeight: 56)
        .padding(5)
        .padding(.trailing, 6)
        .dockGlass(Capsule(), solid: solid)
        .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
        .frame(maxWidth: 550)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nova-inline-status")
    }

    private func toggleListening() {
        editing = false
        if audio.isStarting { stopAudio() }
        else if audio.isListening { audio.finishCapture() }
        else if !audio.isCapturing { Task { await startCapture() } }
    }

    private var header: some View {
        HStack(spacing: 12) {
            AssistantOrb(size: 50, isPlaying: audio.isListening || audio.isSpeaking || interpretation != nil)
                .scaleEffect(wakeListening && !reduceMotion ? 1.12 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: wakeListening)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { novaOrbFrame = $0 }
            VStack(alignment: .leading, spacing: 3) {
                Text(wakeListening && !isEmbedded ? "Nova is listening" : status)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Ink.heading)
                    .accessibilityIdentifier("nova-status")
                if audio.isStarting {
                    Text("Allow access to speak a request.")
                        .font(.caption)
                        .foregroundStyle(Ink.muted)
                }
            }
            Spacer(minLength: 0)
            if let latestReply {
                if audio.isSpeaking {
                    iconButton("Stop speaking", icon: "stop.circle") { audio.stopSpeaking() }
                } else {
                    iconButton("Replay reply", icon: "arrow.counterclockwise") { play(latestReply.text) }
                        .disabled(audio.isCapturing || !canInteract)
                }
            }
            iconButton(spokenReplies || audio.isSpeaking ? "Mute replies" : "Unmute replies",
                       icon: spokenReplies || audio.isSpeaking ? "speaker.wave.2" : "speaker.slash") {
                setSpeaking(!(spokenReplies || audio.isSpeaking))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .background(Ink.card)
    }

    private var settingsMenu: some View {
        Menu {
            Button("Session shortcuts", systemImage: "text.badge.star") {
                editing = false
                stopAudio()
                settings = .shortcuts
            }
            Button("Speech settings", systemImage: "speaker.wave.2") {
                editing = false
                stopAudio()
                settings = .speech
            }
            Button("Clear Chat", systemImage: "trash", role: .destructive) { clearChat() }
                .disabled(conversation.isEmpty && aliases.isEmpty && transcript.isEmpty && !audio.isCapturing)
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Nova settings")
        }
        .accessibilityIdentifier("nova-settings-menu")
    }

    private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 15) {
                    if conversation.isEmpty { startSuggestions }
                    ForEach(conversation) { bubble($0) }
                    if let proposal { confirmation(proposal) }
                    if let suggestedRoute {
                        Button(suggestedRoute.title, systemImage: "arrow.up.right") {
                            apply(suggestedRoute.command)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .accessibilityIdentifier("voice-open-suggestion")
                    }
                    Color.clear.frame(height: 1).id("nova-chat-end").accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("nova-conversation")
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.top, for: .alignment)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY < 100
            } action: { _, near in nearBottom = near }
            .onChange(of: scrollRequest) { _, _ in
                if reduceMotion { proxy.scrollTo("nova-chat-end", anchor: .bottom) }
                else { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("nova-chat-end", anchor: .bottom) } }
            }
        }
    }

    private var startSuggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What can I help you with?")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Ink.heading)
                .accessibilityAddTraits(.isHeader)
            ForEach(examples, id: \.self) { example in
                Button {
                    transcript = example
                } label: {
                    HStack {
                        Text(example).multilineTextAlignment(.leading)
                        Spacer(minLength: 10)
                        Image(systemName: "arrow.up.left").accessibilityHidden(true)
                    }
                    .foregroundStyle(Ink.green)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Ink.card, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(audio.isCapturing)
            }
        }
    }

    private func bubble(_ item: NovaMessage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(item.user ? "You" : "Nova")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Ink.muted)
            if let interpretation = item.interpretation {
                Text("Interpreted as \(interpretation)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Ink.green)
            }
            Text(item.text)
                .foregroundStyle(Ink.heading)
                .textSelection(.enabled)
                .accessibilityIdentifier(item.id == latestReply?.id ? "voice-feedback" : "nova-message")
            if let interpretation = item.interpretation {
                Button("Correct request", systemImage: "pencil") {
                    if item.id == latestReply?.id {
                        proposal = nil
                        suggestedRoute = nil
                    }
                    audio.stopSpeaking()
                    transcript = interpretation
                    editing = true
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Ink.accent)
                .frame(minHeight: 44)
                .disabled(audio.isCapturing || saving)
            }
        }
        .padding(14)
        .background(item.user ? Ink.periodControl : Ink.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Ink.rule, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .padding(item.user ? .leading : .trailing, 32)
        .frame(maxWidth: .infinity, alignment: item.user ? .trailing : .leading)
    }

    private func confirmation(_ proposal: Proposal) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(proposal.change.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(proposal.change.detail)
                .foregroundStyle(Ink.muted)
            ViewThatFits(in: .horizontal) {
                HStack { confirmationButtons }
                VStack(alignment: .leading) { confirmationButtons }
            }
            .disabled(saving)
        }
        .foregroundStyle(Ink.heading)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Ink.accent, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var confirmationButtons: some View {
        Group {
            Button {
                Task { await save() }
            } label: {
                Label("Save Change", systemImage: "checkmark")
                    .foregroundStyle(Ink.card)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("voice-save")
            Button("Cancel Change", role: .cancel) {
                proposal = nil
                reply("Cancelled. No change was saved.")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    private var composer: some View {
        VStack(spacing: 0) {
            PaperDivider()
            if let message = audio.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("nova-audio-feedback")
                    .padding([.horizontal, .top], 12)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    "Speak or type a request", text: $transcript,
                    prompt: Text("Speak or type a request").foregroundStyle(Ink.muted),
                    axis: .vertical
                )
                    .lineLimit(1...5)
                    .focused($editing)
                    .disabled(audio.isCapturing || saving)
                    .accessibilityIdentifier("voice-transcript")
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Ink.paper, in: RoundedRectangle(cornerRadius: 14))
                iconButton(audio.isListening ? "Stop Listening" : "Speak",
                           icon: audio.isListening ? "stop.circle.fill" : "mic") {
                    toggleListening()
                }
                .disabled(!voiceEnabled || (audio.isCapturing && !audio.isListening))
                Button {
                    submit()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .foregroundStyle(readyToSend ? Ink.card : Ink.muted)
                        .background(readyToSend ? Ink.green : Ink.periodControl, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!readyToSend)
                .accessibilityLabel("Send")
                .accessibilityIdentifier("voice-review")
            }
            .padding(12)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity)
        }
        .background(Ink.card)
    }

    private func iconButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(Ink.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func setSpeaking(_ value: Bool) {
        speechPreference = value
        if !value { audio.stopSpeaking() }
    }

    private func startCapture() async {
        guard voiceEnabled, !audio.isCapturing else { return }
        if firstRequestWasVoice == nil { firstRequestWasVoice = true }
        audio.clearTranscript()
        awaitingCapture = true
        await audio.startCapture()
    }

    private func finishCapture() {
        guard awaitingCapture, canInteract else { return }
        awaitingCapture = false
        if !audio.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            transcript = audio.transcript
            // Recognition errors can leave only part of a request. Keep that
            // draft editable instead of treating it as a completed command.
            if audio.message == nil { submit(fromVoice: true) }
            else { embeddedMessages?.wrappedValue = true }
        } else if audio.message == nil {
            reply("I didn’t hear a request. Tap Speak to try again.", aloud: false)
        }
    }

    private func clearChat() {
        suspend()
        audio.clearTranscript()
        conversation.removeAll()
        aliases.removeAll()
        transcript = ""
        latestReply = nil
        lastSpendingRequest = nil
        firstRequestWasVoice = nil
        speechPreference = nil
        rate = .normal
        voiceID = ""
        nearBottom = true
    }

    private func suspend(discardProposal: Bool = true) {
        sessionID = UUID()
        interpretation?.cancel()
        interpretation = nil
        suggestedRoute = nil
        if discardProposal { proposal = nil }
        saving = false
        stopAudio()
    }

    private func stopAudio() {
        awaitingCapture = false
        audio.stop()
    }

    private func isCurrent(_ session: UUID, _ account: AccountIdentity) -> Bool {
        canInteract && sessionID == session && identity == account
    }

    private func submit(fromVoice: Bool = false) {
        guard readyToSend else { return }
        editing = false
        audio.stopSpeaking()
        if firstRequestWasVoice == nil { firstRequestWasVoice = fromVoice }
        let request = draft
        transcript = ""
        suggestedRoute = nil
        append(NovaMessage(user: true, text: request), scroll: true)
        let expanded = aliases[shortcutKey(request)] ?? request
        let query = NovaQuery.followUp(expanded, previous: lastSpendingRequest) ?? expanded
        if !resolve(query) { interpret(query) }
    }

    @discardableResult
    private func resolve(_ query: String, interpreted: Bool = false) -> Bool {
        let scope = interpreted ? query : nil
        if let answer = NovaQuery.answer(query, ledger: store.ledger) {
            rememberSpending(query)
            reply(answer, interpretation: scope, scroll: !interpreted)
            return true
        }
        do {
            if let batch = try NovaQuery.groceryBatch(query) {
                preview(batch, interpretation: scope)
                return true
            }
            let parsed = try VoiceCommand.parse(query)
            switch parsed {
            case .open, .purchase, .subscription, .editSubscription, .editPurchase:
                if interpreted {
                    suggestedRoute = SuggestedRoute(title: "Continue in Money App", command: parsed)
                    reply("Open the matching screen to continue.", interpretation: scope)
                } else { apply(parsed) }
            default:
                preview(try parsed.change(in: store.ledger), interpretation: scope)
            }
            return true
        } catch VoiceCommandError.unsupported {
            return false
        } catch LedgerError.budgetUnavailable {
            reply("This amount doesn’t fit the monthly budget and available funds.", interpretation: scope)
            return true
        } catch {
            reply(error.localizedDescription, interpretation: scope)
            return true
        }
    }

    private var unknownRequest: String {
        "I couldn’t understand that request. Try asking about this month’s spending, your grocery list, or a specific change."
    }

    private func rememberSpending(_ query: String) {
        let key = shortcutKey(query)
        if key.contains("spend") || key.contains("spent") { lastSpendingRequest = key }
    }

    private func interpret(_ request: String) {
        let session = sessionID
        let account = identity
        guard AssistantNavigation.isAvailable else {
            reply(unknownRequest, scroll: true)
            return
        }
        interpretation = Task {
            let query = await NovaInterpreter.suggest(request, previous: lastSpendingRequest)
            guard !Task.isCancelled, isCurrent(session, account) else { return }
            if let query, resolve(query, interpreted: true) {
                interpretation = nil
                return
            }
            let destination = query == nil ? await AssistantNavigation.suggest(for: request) : nil
            guard !Task.isCancelled, isCurrent(session, account) else { return }
            interpretation = nil
            if let destination {
                suggestedRoute = SuggestedRoute(title: "Open \(destination.title)", command: .open(destination.destination))
                reply("I can open \(destination.title) for that.")
            } else { reply(unknownRequest) }
        }
    }

    private func preview(_ change: VoiceChange, interpretation: String? = nil) {
        proposal = Proposal(change: change, ledger: store.ledger, identity: identity)
        reply("Review this change before saving.", interpretation: interpretation, scroll: true)
    }

    private func apply(_ command: VoiceCommand) {
        suspend()
        if command == .open(.home) {
            if let onHome { onHome() } else { dismiss() }
        } else {
            self.command = command
            embeddedMessages?.wrappedValue = true
            opening = true
        }
    }

    private func save() async {
        guard let proposal, !saving, canInteract else { return }
        let session = sessionID
        guard isCurrent(session, proposal.identity) else { return }
        saving = true
        defer { if sessionID == session { saving = false } }
        guard proposal.ledger == store.ledger else {
            self.proposal = nil
            reply("The ledger changed. Please send your request again.", scroll: true)
            return
        }
        if case .reminders(_, true) = proposal.change {
            let allowed = await store.enableReminders()
            guard isCurrent(session, proposal.identity) else { return }
            guard allowed else {
                self.proposal = nil
                reply(store.error ?? "Notifications couldn’t be enabled.", scroll: true)
                return
            }
        }
        self.proposal = nil
        guard proposal.ledger == store.ledger else {
            reply("The ledger changed. Please send your request again.", scroll: true)
            return
        }
        guard store.update({ try proposal.change.apply(to: &$0) }) else {
            reply(store.error ?? "The change couldn’t be saved.", scroll: true)
            return
        }
        reply("Saved.", scroll: true)
        Task { await store.refreshReminders() }
    }

    private func append(_ item: NovaMessage, scroll: Bool = false) {
        conversation.append(item)
        if conversation.count > 40 { conversation.removeFirst(conversation.count - 40) }
        if scroll || nearBottom { scrollRequest = UUID() }
    }

    private func reply(_ text: String, interpretation: String? = nil, scroll: Bool = false, aloud: Bool = true) {
        let item = NovaMessage(user: false, text: text, interpretation: interpretation)
        latestReply = item
        append(item, scroll: scroll)
        if aloud && spokenReplies { play(text) }
    }

    private func play(_ text: String) {
        guard canInteract else { return }
        audio.play(text, rate: rate, voice: voiceID.isEmpty ? nil : voiceID)
    }

    @ViewBuilder private func destination(for command: VoiceCommand) -> some View {
        switch command {
        case .purchase(let cents, let merchant, let category, let account):
            purchase(cents: cents, merchant: merchant, category: category, account: account)
        case .subscription(let details):
            RecurringForm(quickDraft: SubscriptionQuickCapture.parse(details))
        case .editSubscription(let name):
            if let bill = try? VoiceCommand.match(name, in: store.ledger.recurring, named: \.name) {
                RecurringForm(existing: bill)
            } else {
                unmatched(name)
            }
        case .editPurchase(let name):
            if let expense = try? VoiceCommand.match(name, in: store.ledger.expenses, named: \.merchant) {
                ExpenseDetail(expense: expense)
            } else {
                unmatched(name)
            }
        case .open(let destination):
            switch destination {
            case .home: EmptyView()
            case .budgets, .fixedExpenses: BudgetView()
            case .groceries: GroceryVoiceDestination()
            case .activity: ActivityView()
            case .settings: SettingsView()
            case .accounts: AccountForm()
            case .shopping: ShoppingView()
            case .transactions: BankActivityView()
            case .purchase: ExpenseForm()
            case .subscription: RecurringForm()
            case .subscriptions: SubscriptionsView()
            case .subscriptionEmails: EmailSubscriptionsView()
            case .archive: ArchiveSettingsView()
            case .backup: BackupSettingsView()
            case .reminders: UpdateSettingsView()
            case .profile: ProfileSettingsView()
            case .privacy: PrivacySettingsView()
            case .aiConnections: AIConnectionsView()
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func purchase(cents: Int64, merchant: String, category: String?, account: String?) -> some View {
        let envelope = category.flatMap { try? VoiceCommand.match($0, in: store.ledger.categories, named: \.name) }
        let wallet = account.flatMap { try? VoiceCommand.match($0, in: store.ledger.activeAccounts, named: \.name) }
        if category != nil && envelope == nil || account != nil && wallet == nil {
            let name = category != nil && envelope == nil ? (category ?? "") : (account ?? "")
            unmatched(name)
        } else {
            ExpenseForm(initialAmount: Money.input(cents), initialCategory: envelope?.id, initialAccount: wallet?.id, initialMerchant: merchant)
        }
    }

    private func unmatched(_ name: String) -> some View {
        ContentUnavailableView("Check the Name", systemImage: "magnifyingglass", description: Text("Money App couldn’t find a unique match for “\(name)”."))
    }
}

private struct GroceryVoiceDestination: View {
    @State private var sheet: SheetRoute?
    var body: some View {
        GroceryView(sheet: $sheet)
            .sheet(item: $sheet) { _ in NavigationStack { GroceryForm() } }
    }
}

private struct NovaMessage: Identifiable {
    let id = UUID()
    let user: Bool
    let text: String
    var interpretation: String? = nil
}

private func shortcutKey(_ phrase: String) -> String {
    VoiceCommand.key(phrase).trimmingCharacters(in: CharacterSet(charactersIn: " ?!.\n\r\t"))
}

private struct NovaShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var aliases: [String: String]
    @State private var name = ""
    @State private var request = ""
    @State private var editingKey: String?

    private var key: String { shortcutKey(name) }
    private var value: String { request.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !key.isEmpty && key.count <= 100 && !value.isEmpty && value.count <= 500 &&
            (editingKey != nil || aliases.count < 20) && (editingKey == key || aliases[key] == nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(aliases.keys.sorted(), id: \.self) { key in
                        Button {
                            editingKey = key
                            name = key
                            request = aliases[key] ?? ""
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(key).foregroundStyle(Ink.heading)
                                Text(aliases[key] ?? "").font(.subheadline).foregroundStyle(Ink.muted)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .accessibilityIdentifier("nova-edit-shortcut-\(key)")
                    }
                } footer: {
                    Text("Shortcuts are kept for this chat. Closing or clearing the chat or changing accounts removes them.")
                }
                .paperListRows()
                Section(editingKey == nil ? "New shortcut" : "Edit shortcut") {
                    TextField("Shortcut phrase", text: $name)
                    TextField("Request", text: $request)
                    Button("Save Shortcut", action: save)
                        .frame(minHeight: 44)
                        .disabled(!canSave)
                    if let editingKey {
                        Button("Delete Shortcut", role: .destructive) {
                            aliases.removeValue(forKey: editingKey)
                            reset()
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("nova-shortcut-delete")
                        Button("Cancel", action: reset).frame(minHeight: 44)
                    }
                }
                .paperListRows()
            }
            .paperForm()
            .navigationTitle("Session shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.frame(minHeight: 44)
                }
            }
        }
    }

    private func save() {
        guard canSave else { return }
        if let editingKey { aliases.removeValue(forKey: editingKey) }
        aliases[key] = value
        reset()
    }

    private func reset() {
        editingKey = nil
        name = ""
        request = ""
    }
}

private struct NovaSpeechSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var spokenReplies: Bool
    @Binding var rate: NovaSpeechRate
    @Binding var voiceID: String
    let preview: () -> Void
    @State private var voices: [AVSpeechSynthesisVoice] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Speak replies", isOn: $spokenReplies)
                    Picker("Speaking rate", selection: $rate) {
                        ForEach(NovaSpeechRate.allCases) { rate in Text(rate.rawValue).tag(rate) }
                    }
                    Picker("Voice", selection: $voiceID) {
                        Text("Nova (Automatic)").tag("")
                        ForEach(voices, id: \.identifier) { voice in
                            Text("\(voice.name) (\(voice.language))").tag(voice.identifier)
                        }
                    }
                    Button("Preview voice", action: preview)
                } footer: {
                    Text("These settings apply to this chat.")
                }
                .paperListRows()
            }
            .paperForm()
            .navigationTitle("Speech settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.frame(minHeight: 44)
                }
            }
            .task {
                voices = AVSpeechSynthesisVoice.speechVoices()
                    .filter { $0.language.hasPrefix("en-") }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }
        }
    }
}

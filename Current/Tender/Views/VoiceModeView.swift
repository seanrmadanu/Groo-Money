import SwiftUI
import AVFoundation

private struct HiddenWhenTypingSideways: ViewModifier {
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var typing = false
    func body(content: Content) -> some View {
        VStack(spacing: 0) { if !(typing && heightClass == .compact) { content } }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }
}

struct VoiceModeView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editing: Bool

    var initialRequest: TenderVoiceRequest.Input? = nil
    var onHome: (() -> Void)? = nil
    /// Set when this is the menu bar's Nova: voice runs from there, and the chat is a page over the app.
    var nova: NovaControl? = nil

    private var isEmbedded: Bool { nova != nil }
    @State private var chatShown = false
    @State private var chatDrag: CGFloat = 0
    /// Voice was still starting when iOS paused the app, such as for the microphone question.
    @State private var resumesListening = false
    /// Typed but not sent when voice took over. It returns to the text field afterwards.
    @State private var unsentText = ""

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
    @State private var showsReply = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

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

    /// How long Nova waits for the first word before it turns itself off.
    private static let firstWordLimit: Double = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        // Screen tests can't speak, and a busy Mac can spend 15 seconds between two taps.
        if arguments.contains("--ui-testing") { return arguments.contains("--nova-silence-test") ? 3 : 300 }
        #endif
        return 15
    }()

    private struct SilenceWatch: Equatable {
        let active: Bool
        let transcript: String
    }

    private enum SettingsSheet: String, Identifiable {
        case shortcuts, speech
        var id: Self { self }
    }

    var body: some View {
        Group {
            if let nova {
                VStack(spacing: 0) {
                    if cardIsVisible { replyCard.padding(.bottom, 10).transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 12))) }
                }
                .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0.12), value: cardIsVisible)
                .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0.12), value: proposal != nil)
                .fullScreenCover(isPresented: Binding(get: { nova.chatCovers }, set: { if !$0 { nova.chat = false; nova.chatCovers = false } })) {
                    chatPage(nova).presentationBackground(.clear)
                }
                .onChange(of: nova.on) { _, on in on ? voiceTurnedOn() : voiceTurnedOff() }
                .onChange(of: nova.chat) { _, open in open ? chatOpened(nova) : chatClosed(nova) }
                .onChange(of: novaPhase, initial: true) { _, phase in nova.phase = phase }
                .task(id: nova.on && !nova.chat && !novaIsBusy && phase == .active) {
                    // The answer is done and nothing is waiting: one tap asks the next question.
                    guard nova.on, !nova.chat, !novaIsBusy, phase == .active else { return }
                    do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
                    endedByItself = true
                    nova.on = false
                }
            } else {
                conversationScreen.environment(\.paletteMood, .dusk)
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
            if phase != .active {
                resumesListening = resumesListening || audio.isStarting
                suspend(discardProposal: false)
            } else if resumesListening {
                resumesListening = false
                if nova?.on == true { Task { await startCapture() } }
            }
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
            let timeout = audio.transcript.isEmpty ? Self.firstWordLimit : 2.0
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            audio.finishCapture()
        }
        .task(id: ReplyTimer(reply: latestReply?.id, message: audio.message, busy: replyNeedsAttention)) {
            guard isEmbedded, latestReply != nil || audio.message != nil else { return }
            showsReply = true
            guard !replyNeedsAttention, !voiceOver else { return }
            do { try await Task.sleep(for: .seconds(9)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { showsReply = false }
        }
    }

    /// A question, a suggestion or speech in progress keeps the reply on screen.
    private var replyNeedsAttention: Bool { proposal != nil || suggestedRoute != nil || audio.isSpeaking || saving }
    private struct ReplyTimer: Equatable { let reply: UUID?; let message: String?; let busy: Bool }
    @State private var endedByItself = false
    private var novaIsBusy: Bool { audio.isCapturing || interpretation != nil || replyNeedsAttention }
    private var novaPhase: NovaControl.Phase {
        if audio.isListening { return .listening }
        if audio.isStarting { return .starting }
        if audio.isCapturing || interpretation != nil || saving { return .thinking }
        if proposal != nil { return .review }
        return audio.isSpeaking ? .speaking : .ready
    }

    private func voiceTurnedOn() {
        endedByItself = false
        guard proposal == nil else { return }
        showsReply = false
        if nova?.chat != true { Task { await startCapture() } }
    }
    private func voiceTurnedOff() {
        if endedByItself { endedByItself = false; return }
        resumesListening = false
        suspend() // An unsaved change is dropped, never saved.
        withAnimation(.easeOut(duration: 0.15)) { showsReply = false }
    }
    private func chatOpened(_ nova: NovaControl) {
        // The microphone stays with the same request, so nothing is cut off or heard twice.
        chatDrag = 0
        if nova.chatCovers { withAnimation(chatMotion) { chatShown = true }; return }
        var instant = Transaction(); instant.disablesAnimations = true
        withTransaction(instant) { nova.chatCovers = true }
    }
    private func chatClosed(_ nova: NovaControl) {
        editing = false
        withAnimation(chatMotion) { chatShown = false } completion: {
            guard !nova.chat else { return }
            var instant = Transaction(); instant.disablesAnimations = true
            withTransaction(instant) { nova.chatCovers = false }
            opening = false; command = nil
        }
        // Nova goes back to how it was before the chat.
        if !nova.on { if audio.isCapturing { stopAudio() } }
        else if !novaIsBusy { Task { opening = false; await startCapture(keeping: draft) } }
    }
    private var chatMotion: Animation { reduceMotion ? .easeOut(duration: 0.15) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.3) }

    private func chatPage(_ nova: NovaControl) -> some View {
        GeometryReader { screen in
            ZStack(alignment: .top) {
                Color.black.opacity(chatShown ? 0.3 : 0).ignoresSafeArea().accessibilityHidden(true)
                VStack(spacing: 0) {
                    Capsule().fill(Ink.muted.opacity(0.6)).frame(width: 36, height: 5)
                        .frame(maxWidth: .infinity, minHeight: 22).contentShape(Rectangle())
                        .gesture(dragChatAway).accessibilityHidden(true)
                    NavigationStack { conversationScreen }
                }
                .environment(\.paletteMood, .dusk)
                .background { DuskSky().environment(\.paletteMood, .dusk) }
                .mask { UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).ignoresSafeArea(edges: [.horizontal, .bottom]) }
                .padding(.top, 6)
                .offset(y: reduceMotion ? 0 : chatShown ? chatDrag : screen.size.height + screen.safeAreaInsets.bottom + 40)
                .opacity(reduceMotion && !chatShown ? 0 : 1)
            }
        }
        .onAppear { withAnimation(chatMotion) { chatShown = true } }
        .accessibilityAction(.escape) { nova.chat = false }
    }
    private var dragChatAway: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { chatDrag = max(0, $0.translation.height) }
            .onEnded { value in
                if value.translation.height > 120 || value.velocity.height > 700 { nova?.chat = false }
                else { withAnimation(.spring(duration: 0.28, bounce: 0.1)) { chatDrag = 0 } }
            }
    }

    private var conversationScreen: some View {
        VStack(spacing: 0) {
            // On its side with the keyboard open, a phone has room for the text field only.
            header.modifier(HiddenWhenTypingSideways())
            chat
        }
        .background { DuskSky() }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .navigationTitle("Nova")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    if let nova { nova.chat = false; return }
                    visible = false
                    clearChat()
                    dismiss()
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("nova-chat-close")
            }
            ToolbarItem(placement: .principal) {
                Text("Nova").font(.headline).foregroundStyle(Ink.heading).accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .primaryAction) { settingsMenu }
        }
        .tint(Ink.heading)
        .navigationDestination(isPresented: $opening) {
            if let command { destination(for: command).environment(\.paletteMood, .green) }
        }
        .sheet(item: $settings) { item in
            Group {
                switch item {
                case .shortcuts: NovaShortcutsSheet(aliases: $aliases)
                case .speech:
                    NovaSpeechSettings(
                        spokenReplies: Binding(get: { spokenReplies }, set: { setSpeaking($0) }),
                        rate: $rate, voiceID: $voiceID, preview: { play("Hi, I’m Nova. What would you like to check?") }
                    )
                }
            }.environment(\.paletteMood, .green)
        }
    }

    // MARK: Nova over the app

    private var heard: String {
        if audio.isCapturing { return audio.transcript }
        return conversation.last { $0.user }?.text ?? ""
    }
    private var cardIsVisible: Bool {
        guard nova?.chatCovers != true else { return false }
        return (audio.isCapturing && !audio.transcript.isEmpty) || interpretation != nil
            || proposal != nil || suggestedRoute != nil || saving
            || (showsReply && !audio.isCapturing && (latestReply != nil || audio.message != nil))
    }

    private var replyCard: some View {
        let shape = RoundedRectangle(cornerRadius: 22)
        return ViewThatFits(in: .vertical) {
            replyContent
            ScrollView { replyContent }.scrollBounceBehavior(.basedOnSize)
        }
        .background { shape.fill(Ink.card).shadow(color: Tone.shade, radius: 12, y: 5) }
        .overlay { shape.strokeBorder(Color(fixed: 0x7EB0D6, 0.45)).allowsHitTesting(false) }
        .clipShape(shape)
        .frame(maxWidth: 550).padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nova-reply-card")
    }

    private var replyContent: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            if !heard.isEmpty {
                Text("“\(heard)”").font(.subheadline).foregroundStyle(Ink.muted).accessibilityIdentifier("nova-heard")
            }
            if let message = audio.message {
                Text(message).font(.subheadline).foregroundStyle(Ink.warning)
            }
            if let latestReply, !audio.isCapturing, interpretation == nil {
                if let interpretation = latestReply.interpretation {
                    Text("Interpreted as \(interpretation)").font(.footnote.weight(.semibold)).foregroundStyle(Ink.muted)
                }
                HStack(alignment: .top, spacing: 4) {
                    Text(latestReply.text).font(.callout).foregroundStyle(Ink.heading)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .accessibilityIdentifier("nova-reply")
                    muteButton.padding(.top, -8).padding(.trailing, -8).padding(.bottom, -8)
                }
            }
            if let proposal {
                VStack(alignment: .leading, spacing: Gap.line) {
                    Text(proposal.change.title).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.heading)
                    Text(proposal.change.detail).font(.subheadline).foregroundStyle(Ink.green)
                }.padding(Gap.item).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Ink.periodControl, in: RoundedRectangle(cornerRadius: Round.inner))
                    .accessibilityElement(children: .combine).accessibilityIdentifier("nova-proposal")
                HStack(spacing: Gap.item) {
                    Button { Task { await save() } } label: { choice("Save", fill: Ink.action, text: Ink.onAction) }
                        .accessibilityIdentifier("voice-save")
                    Button(action: cancelProposal) { choice("Don’t save", fill: Ink.periodControl, text: Ink.heading) }
                        .accessibilityIdentifier("voice-dont-save")
                }.buttonStyle(.plain).disabled(saving)
            } else if let suggestedRoute {
                Button { apply(suggestedRoute.command) } label: { choice(suggestedRoute.title, fill: Ink.action, text: Ink.onAction) }
                    .buttonStyle(.plain).accessibilityIdentifier("voice-open-suggestion")
            }
        }.padding(Gap.card).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func choice(_ title: String, fill: Color, text: Color) -> some View {
        Text(title).font(.headline).multilineTextAlignment(.center).foregroundStyle(text)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44).background(fill, in: RoundedRectangle(cornerRadius: 22)).contentShape(Rectangle())
    }
    private var muteButton: some View {
        iconButton(spokenReplies || audio.isSpeaking ? "Mute replies" : "Unmute replies",
                   icon: spokenReplies || audio.isSpeaking ? "speaker.wave.2" : "speaker.slash") {
            setSpeaking(!(spokenReplies || audio.isSpeaking))
        }
    }

    private func cancelProposal() {
        guard !saving else { return }
        proposal = nil
        reply("Cancelled. No change was saved.")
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
            VStack(alignment: .leading, spacing: Gap.line) {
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
        .padding(.horizontal, 12)
        .padding(.top, Gap.small).padding(.bottom, Gap.small + 3)
        .background {
            RoundedRectangle(cornerRadius: 22).fill(Color(fixed: 0xDDF45B))
            RoundedRectangle(cornerRadius: 22).fill(Ink.card).padding(.bottom, 3)
        }
        .frame(maxWidth: 660)
        .simultaneousGesture(dragChatAway, including: isEmbedded ? .all : .subviews)
        .padding(.horizontal, Gap.card).padding(.top, 6).padding(.bottom, 4)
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
            Image(systemName: "ellipsis")
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Nova settings")
        }
        .accessibilityIdentifier("nova-settings-menu")
    }

    private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Gap.card) {
                    if conversation.isEmpty { startSuggestions }
                    ForEach(conversation) { bubble($0) }
                    if let proposal { confirmation(proposal) }
                    if let suggestedRoute {
                        Button(suggestedRoute.title, systemImage: "arrow.up.right") {
                            apply(suggestedRoute.command)
                        }
                        .buttonStyle(.borderedProminent).tint(Ink.action).foregroundStyle(Ink.onAction)
                        .controlSize(.large)
                        .accessibilityIdentifier("voice-open-suggestion")
                    }
                    Color.clear.frame(height: 1).id("nova-chat-end").accessibilityHidden(true)
                }
                .padding(Gap.card)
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
        VStack(alignment: .leading, spacing: Gap.item) {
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
                    .foregroundStyle(Ink.accent)
                    .padding(.horizontal, Gap.card)
                    .frame(minHeight: 46)
                    .background(Ink.card, in: RoundedRectangle(cornerRadius: Round.control))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(audio.isCapturing)
            }
        }
    }

    private func bubble(_ item: NovaMessage) -> some View {
        VStack(alignment: .leading, spacing: Gap.small) {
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
        .padding(Gap.card)
        .background(item.user ? Ink.periodControl : Ink.card, in: RoundedRectangle(cornerRadius: Round.card))
        .padding(item.user ? .leading : .trailing, 32)
        .frame(maxWidth: .infinity, alignment: item.user ? .trailing : .leading)
    }

    private func confirmation(_ proposal: Proposal) -> some View {
        VStack(alignment: .leading, spacing: Gap.small) {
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
        .padding(Gap.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Round.card))
        .overlay {
            RoundedRectangle(cornerRadius: Round.card)
                .strokeBorder(Ink.accent, lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }

    private var confirmationButtons: some View {
        Group {
            Button {
                Task { await save() }
            } label: {
                Label("Save Change", systemImage: "checkmark")
                    .foregroundStyle(Ink.onAction)
            }
            .buttonStyle(.borderedProminent).tint(Ink.action)
            .controlSize(.large)
            .accessibilityIdentifier("voice-save")
            Button("Cancel Change", role: .cancel, action: cancelProposal)
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    private var composer: some View {
        VStack(spacing: 0) {
            if let message = audio.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Ink.heading)
                    .accessibilityIdentifier("nova-audio-feedback")
                    .padding(.horizontal, Gap.card).padding(.vertical, Gap.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Ink.card, in: RoundedRectangle(cornerRadius: Round.control))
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
                    .id(opening) // A new field per visit. iOS would otherwise bring the keyboard back over it on return.
                    .accessibilityIdentifier("voice-transcript")
                    .foregroundStyle(Ink.heading)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .frame(minHeight: 48)
                    .background(Ink.card, in: RoundedRectangle(cornerRadius: 24))
                    .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(Ink.line).allowsHitTesting(false) }
                iconButton(audio.isListening ? "Stop Listening" : "Speak",
                           icon: audio.isListening ? "stop.circle.fill" : "mic") {
                    toggleListening()
                }
                .frame(width: 48, height: 48).background(Ink.card, in: Circle())
                .disabled(!voiceEnabled || (audio.isCapturing && !audio.isListening))
                Button {
                    submit()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.semibold))
                        .frame(width: 48, height: 48)
                        .foregroundStyle(readyToSend ? Ink.onAction : Ink.muted)
                        .background(readyToSend ? Ink.action : Ink.periodControl, in: Circle())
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

    private func startCapture(keeping text: String = "") async {
        guard voiceEnabled, !audio.isCapturing else { return }
        unsentText = text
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
            else { nova?.chat = true }
        } else if audio.message == nil {
            reply(isEmbedded && nova?.chat != true ? "I didn’t hear a request. Tap Nova to try again." : "I didn’t hear a request. Tap Speak to try again.", aloud: false)
        }
    }

    private func clearChat() {
        suspend()
        audio.clearTranscript()
        conversation.removeAll()
        aliases.removeAll()
        transcript = ""
        unsentText = ""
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
        transcript = unsentText
        unsentText = ""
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
                    suggestedRoute = SuggestedRoute(title: "Continue in \(AppName.text)", command: parsed)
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
            nova?.chat = true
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
                reply(store.error ?? "Notifications are off. Turn on \(AppName.text) in iPhone Settings → Notifications.", scroll: true)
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
        ContentUnavailableView("Check the Name", systemImage: "magnifyingglass", description: Text("\(AppName.text) couldn’t find a unique match for “\(name)”."))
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
            PaperForm {
                Section {
                    ForEach(aliases.keys.sorted(), id: \.self) { key in
                        Button {
                            editingKey = key
                            name = key
                            request = aliases[key] ?? ""
                        } label: {
                            VStack(alignment: .leading, spacing: Gap.line) {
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
                    TextField("Shortcut phrase", text: $name, prompt: .hint("Shortcut phrase"))
                    TextField("Request", text: $request, prompt: .hint("Request"))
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
            PaperForm {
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

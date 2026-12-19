import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// What the Now card's controls do. `NowCardView()` fills it from the app; `NowCardView(card:)` (previews, tests) leaves
/// every action empty.
struct NowCardActions {
    /// A tap on the whole card, or on its notice line (`NowCardState.target`, `NowCardNotice.target`).
    var open: @MainActor (NowCardTarget) -> Void = { _ in }
    /// Options, Stop and save, Try Again.
    var perform: @MainActor (NowCardAction) -> Void = { _ in }
    /// A "Save the last" pill: the same save the panel's button makes.
    var save: @MainActor (SaveChoiceValue) -> Void = { _ in }
    /// "Audio now syncs with iCloud": Turn Off (true) or OK (false).
    var dismissAudioIntro: @MainActor (Bool) -> Void = { _ in }
    /// The notice line accepts a tap (the Mac's update line waits while Sparkle cannot act).
    var noticeEnabled = true
    /// The audio intro's second line ("Your recordings' audio is uploading…"), as the old card had it.
    var audioIntroDetail: String?

    static var none: NowCardActions { NowCardActions() }
}

/// The Now card drawn from a resolved `NowCard` (board A2-Now-states; `home-timeline.md` "The Now card"): the main
/// state on its tone, then the notice under a divider, or the notice alone on a white card. Nothing when the card is
/// empty. Holds no rules: the wording, the state and what each control does come from `NowCard` and `NowCardActions`.
///
/// Glass build of 2026-12-19 (board P-Home; `iphone-glass.md` "The Now card"):
/// - iPhone: every state but a recording sits on a glass shell (`glassPanel`, the card's radius) with ink words, a
///   ring for the listening mark and the light controls; a recording keeps its red card (red is for recording).
/// - Mac: the card is read in the sidebar's pinned Now area, about 188 pt wide. Under `narrowWidth` its rows stack
///   (the time over the heading, "Stop and save" and "Try Again" under their lines, the Save pills over two rows).
struct NowCardContent: View {
    let card: NowCard
    var actions: NowCardActions = .none
    /// The card's own width, measured (0 until laid out): the Mac's narrow layout follows it.
    @State private var cardWidth: CGFloat = 0

    /// Under this width the Mac's card stacks its rows (the sidebar's Now area).
    static let narrowWidth: CGFloat = 220

    var body: some View {
        if !card.isEmpty {
            shell {
                VStack(alignment: .leading, spacing: 12) {
                    if let main = card.main {
                        mainState(main)
                    }
                    if let notice = card.notice {
                        if card.main != nil { NowCardDivider() }
                        noticeLine(notice)
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.NowCard.card)
            .accessibilityValue(card.accessibilityValue ?? "")
        }
    }

    /// The card's surface: the kit's toned shell, or on the iPhone the glass shell for every state but a recording.
    /// On glass the controls read the kit's default tone (`.white`: ink words, neutral pills), which is `tone` there.
    @ViewBuilder private func shell<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        if usesGlass {
            inner()
                .foregroundStyle(DS.Colour.ink)
                .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 14))
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(radius: DS.Radius.nowCard)
                .contentShape(RoundedRectangle(cornerRadius: DS.Radius.nowCard, style: .continuous))
        } else if isFlat {
            // The sidebar's Now area is the surface already (boards Main, M-AlwaysOn): no card inside it.
            inner()
                .foregroundStyle(DS.Colour.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            NowCardShell(tone: stateTone) { inner() }
        }
    }

    /// The tone the state has on the kit's plain shell.
    private var stateTone: NowCardTone {
        switch card.main {
        case .recording?: .recording
        case .keepGoing?, .listening?: .ink
        case .alwaysOnPaused?: .grey
        case .settingUp?, .setupFailed?, .importing?, nil: .white
        }
    }

    /// iPhone: glass for everything but the red recording card. The Mac keeps the plain shell.
    private var usesGlass: Bool {
        #if os(iOS)
        stateTone != .recording
        #else
        false
        #endif
    }

    /// The tone the card's own text reads: the light one on glass.
    private var tone: NowCardTone { usesGlass || isFlat ? .white : stateTone }

    /// The Mac's sidebar, for every state but a recording (its red card stays).
    private var isFlat: Bool { isNarrow && stateTone != .recording }

    /// The listening and Keep going mark: a ring on glass (board P-Home), the prism bars on the ink card.
    private var liveMark: NowCardMark.Style { usesGlass || isFlat ? .ring : .prism }

    /// The Mac's card in the sidebar (never on the iPhone, whose card is the screen's width).
    private var isNarrow: Bool {
        #if os(macOS)
        cardWidth < Self.narrowWidth   // 0 until measured: the sidebar is the Mac's only place for it
        #else
        false
        #endif
    }

    private var label: String { card.accessibilityLabel ?? "" }
    private var hint: String { card.main?.accessibilityHint ?? "" }

    // MARK: Main states

    @ViewBuilder private func mainState(_ main: NowCardState) -> some View {
        switch main {
        case .recording:
            recordingRow(main)
        case .keepGoing:
            keepGoingRow
        case .listening:
            listeningRows(main)
        case .alwaysOnPaused:
            openButton(target: .alwaysOnPanel) {
                HStack(spacing: 12) {
                    NowCardMark(style: .grey)
                    heading
                }
            }
        case .settingUp:
            settingUpRows(main)
        case .setupFailed:
            let failedHeading = HStack(spacing: 12) {
                Image(systemName: main.symbol ?? "exclamationmark.triangle")
                    .modifier(NowText(iPhone: 20, mac: 15, weight: .semibold, style: .title3))
                    .foregroundStyle(DS.Colour.warningText)
                    .accessibilityHidden(true)
                NowCardHeading(card.title ?? "", detail: card.detail, titleColour: DS.Colour.warningText)
                    .accessibilityIdentifier(AX.NowCard.heading)
            }
            let tryAgain = NowCardPillButton(main.actionTitle ?? NowCardCopy.tryAgain, id: AX.NowCard.tryAgain) {
                actions.perform(.tryAgain)
            }
            .fixedSize()
            .accessibilityHint("Loads the speech models again")
            if isNarrow {
                VStack(alignment: .leading, spacing: 8) {
                    failedHeading
                    tryAgain
                }
            } else {
                HStack(spacing: 12) {
                    failedHeading
                    tryAgain
                }
            }
        case .importing:
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                heading
            }
        }
    }

    private var heading: some View {
        NowCardHeading(card.title ?? "", detail: card.detail)
            .accessibilityLabel(label)
            .accessibilityIdentifier(AX.NowCard.heading)
    }

    /// The red card: the mark, "Recording" over "Always-on is paused" (or the Mac's source), the elapsed time and a
    /// chevron; the whole card opens the recording.
    private func recordingRow(_ main: NowCardState) -> some View {
        openButton(target: .recording) {
            if isNarrow {
                // The sidebar: the mark, the time and the chevron on one line, the two lines under them.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        NowCardMark(style: .white)
                        Spacer(minLength: 0)
                        recordingTime(main)
                        chevron(colour: Color.white)
                    }
                    NowCardHeading(card.title ?? "", detail: card.detail)
                        .accessibilityIdentifier(AX.NowCard.heading)
                }
            } else {
                HStack(spacing: 12) {
                    NowCardMark(style: .white)
                    NowCardHeading(card.title ?? "", detail: card.detail)
                        .accessibilityIdentifier(AX.NowCard.heading)
                    recordingTime(main)
                    chevron(colour: Color.white)
                }
            }
        }
    }

    /// "12:04" on the red card.
    @ViewBuilder private func recordingTime(_ main: NowCardState) -> some View {
        if let trailing = main.trailing {
            Text(trailing)
                .modifier(NowText(iPhone: 17, mac: 14, weight: .semibold, style: .headline))
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .fixedSize()
        }
    }

    /// Keep going: the mark and its two lines (a tap opens the panel), and "Stop and save".
    @ViewBuilder private var keepGoingRow: some View {
        let open = openButton(target: .alwaysOnPanel) {
            HStack(spacing: 12) {
                NowCardMark(style: liveMark)
                NowCardHeading(card.title ?? "", detail: card.detail)
                    .accessibilityIdentifier(AX.NowCard.heading)
            }
        }
        let stop = NowCardPillButton(NowCardCopy.stopAndSave, prominent: true, id: AX.NowCard.stopAndSave) {
            actions.perform(.stopAndSave)
        }
        .fixedSize()
        .disabled(!card.savesEnabled)
        .accessibilityHint("Saves what Keep going kept as a recording, and keeps listening")
        if isNarrow {
            VStack(alignment: .leading, spacing: 8) {
                open
                stop
            }
        } else {
            HStack(spacing: 12) {
                open
                stop
            }
        }
    }

    /// Listening: the mark, its two lines and the options button; under them "Save the last" and the pills.
    private func listeningRows(_ main: NowCardState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if isNarrow {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        NowCardMark(style: liveMark)
                        Text(card.title ?? "")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.Colour.ink)
                            .accessibilityLabel(label)
                            .accessibilityIdentifier(AX.NowCard.heading)
                        Spacer(minLength: 0)
                        NowCardRoundButton(accessibilityLabel: NowCardCopy.options, id: AX.NowCard.options) {
                            actions.perform(.options)
                        }
                        .accessibilityHint("Shows always-on listening")
                    }
                    if let detail = card.detail {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(DS.Colour.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityHidden(true)
                    }
                }
            } else {
            HStack(spacing: 12) {
                NowCardMark(style: liveMark)
                heading
                NowCardRoundButton(accessibilityLabel: NowCardCopy.options, id: AX.NowCard.options) {
                    actions.perform(.options)
                }
                .accessibilityHint("Shows always-on listening")
            }
            }
            let saves = main.saves
            if !saves.isEmpty {
                if isNarrow {
                    // The sidebar: "Save the last", then the pills over two rows (two, then the rest).
                    VStack(alignment: .leading, spacing: 6) {
                        saveTheLast
                        HStack(spacing: 6) { savePills(Array(saves.prefix(2))) }
                        if saves.count > 2 {
                            HStack(spacing: 6) { savePills(Array(saves.dropFirst(2))) }
                        }
                    }
                    .disabled(!card.savesEnabled)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            saveTheLast
                            savePills(saves)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            saveTheLast
                            HStack(spacing: 8) { savePills(saves) }
                        }
                    }
                    .disabled(!card.savesEnabled)
                }
            }
        }
    }

    private var saveTheLast: some View {
        Text(NowCardCopy.saveTheLast)
            .modifier(NowText(iPhone: 13, mac: 12, weight: .regular, style: .footnote))
            .foregroundStyle(tone.secondary)
            .fixedSize()
            .accessibilityHidden(true)
    }

    @ViewBuilder private func savePills(_ saves: [NowCardSave]) -> some View {
        ForEach(saves) { save in
            NowCardPillButton(save.title, fillsWidth: true, id: Self.saveID(save.slot)) {
                actions.save(save.choice)
            }
            .accessibilityLabel(save.accessibilityLabel)
            .accessibilityHint("Saves this sound as a recording")
        }
    }

    static func saveID(_ slot: NowCardSave.Slot) -> String {
        switch slot {
        case .five: AX.NowCard.save5
        case .fifteen: AX.NowCard.save15
        case .all: AX.NowCard.saveAll
        }
    }

    /// Setting up: the headline with the percent at the right, a 4 pt bar, and "You can record now…". A tap opens the
    /// setup sheet (`NowCardTarget.setupStatus`). Not a `Button`: its label would swallow the `home.nowCard.heading`
    /// element the UI tests read, so the rows take the tap and VoiceOver's activation themselves.
    private func settingUpRows(_ main: NowCardState) -> some View {
        let fraction = Swift.min(1, Swift.max(0, main.progress ?? 0))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(card.title ?? "")
                    .modifier(NowText(iPhone: 16, mac: 14, weight: .semibold, style: .callout))
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let percent = main.trailing {
                    Text(percent)
                        .modifier(NowText(iPhone: 16, mac: 14, weight: .medium, style: .callout))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize()
                }
            }
            Capsule(style: .continuous)
                .fill(DS.Colour.divider)
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule(style: .continuous)
                            .fill(DS.Colour.accent)
                            .frame(width: proxy.size.width * fraction)
                    }
                }
            if let detail = card.detail {
                Text(detail)
                    .modifier(NowText(iPhone: 13, mac: 12, weight: .regular, style: .footnote))
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { if let target = main.target { actions.open(target) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([label, card.detail].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let target = main.target { actions.open(target) } }
        .accessibilityIdentifier(AX.NowCard.heading)
    }

    /// A plain button around part of the card that opens `target`; VoiceOver reads the card's sentence and hint.
    private func openButton<Content: View>(target: NowCardTarget, @ViewBuilder content: () -> Content) -> some View {
        let body = content()
        return Button { actions.open(target) } label: {
            body
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
        .accessibilityIdentifier(AX.NowCard.open)
    }

    private func chevron(colour: Color) -> some View {
        Image(systemName: "chevron.right")
            .modifier(NowText(iPhone: 15, mac: 12, weight: .semibold, style: .subheadline))
            .foregroundStyle(colour)
            .accessibilityHidden(true)
    }

    // MARK: The notice

    @ViewBuilder private func noticeLine(_ notice: NowCardNotice) -> some View {
        if notice.offersTurnOffAndOK {
            audioIntroLine(notice)
        } else {
            Button {
                if let target = notice.target { actions.open(target) }
            } label: {
                HStack(spacing: 10) {
                    noticeSymbol(notice)
                    Text(notice.title)
                        .modifier(NowText(iPhone: 15, mac: 13, weight: .semibold, style: .subheadline))
                        .foregroundStyle(tone.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let link = notice.linkTitle {
                        Text(link)
                            .modifier(NowText(iPhone: 15, mac: 13, weight: .regular, style: .subheadline))
                            .foregroundStyle(DS.Colour.accentText)
                            .fixedSize()
                    }
                    if !isNarrow { chevron(colour: tone.secondary) }
                }
                .frame(minHeight: Self.noticeHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!actions.noticeEnabled)
            .accessibilityLabel(notice.accessibilityLabel)
            .accessibilityHint(notice.accessibilityHint ?? "")
            .accessibilityValue(notice.accessibilityValue)
            .accessibilityIdentifier(AX.NowCard.notice)
        }
    }

    /// "Audio now syncs with iCloud" with its upload line, then Turn Off and OK.
    private func audioIntroLine(_ notice: NowCardNotice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                noticeSymbol(notice)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.title)
                        .modifier(NowText(iPhone: 15, mac: 13, weight: .semibold, style: .subheadline))
                        .foregroundStyle(tone.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        // The notice's id is on its heading: a `.contain` container here was the card's only child,
                        // and SwiftUI folded the two into one element with the card's id (G3b).
                        .accessibilityLabel(notice.accessibilityLabel)
                        .accessibilityValue(notice.accessibilityValue)
                        .accessibilityIdentifier(AX.NowCard.notice)
                    if let detail = actions.audioIntroDetail {
                        Text(detail)
                            .modifier(NowText(iPhone: 13, mac: 12, weight: .regular, style: .footnote))
                            .foregroundStyle(tone.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                NowCardPillButton(NowCardNotice.turnOffTitle, id: AX.NowCard.noticeTurnOff) {
                    actions.dismissAudioIntro(true)
                }
                .fixedSize()
                .accessibilityLabel(NowCardNotice.turnOffAccessibilityLabel)
                NowCardPillButton(NowCardNotice.okTitle, prominent: true, id: AX.NowCard.noticeOK) {
                    actions.dismissAudioIntro(false)
                }
                .fixedSize()
            }
        }
    }

    private func noticeSymbol(_ notice: NowCardNotice) -> some View {
        Image(systemName: notice.symbol)
            .modifier(NowText(iPhone: 18, mac: 14, weight: .semibold, style: .body))
            .foregroundStyle(symbolColour(notice))
            .frame(minWidth: 22)
            .accessibilityHidden(true)
    }

    /// Amber for what needs the user (only on the iCloud lines), the accent for the update (a link), else the text's
    /// colour. On the dark cards the adaptive colours resolve to their dark values (the shell draws in dark mode).
    private func symbolColour(_ notice: NowCardNotice) -> Color {
        switch notice {
        case .iCloudDecision, .syncPaused: DS.Colour.warningText
        case .updateAvailable: DS.Colour.accentText
        case .audioSyncIntro, .macAudioNeedsOK, .shortcutsNeedPermission: tone.foreground
        }
    }

    #if os(macOS)
    private static let noticeHeight: CGFloat = 24
    #else
    private static let noticeHeight: CGFloat = 44
    #endif
}

/// The card's leading mark (board A2-Now-states): the logo's six bars, each in its own colour on the ink cards, white on
/// the red card, grey on the paused card. 34 × 28 (Mac 26 × 21). Decorative.
struct NowCardMark: View {
    enum Style { case prism, white, grey, ring }
    let style: Style

    /// The logo's bar heights with the tallest at 26, in a 28 pt box (bars 3 wide, 2 apart): 6.1, 13.4, 26, 16.25,
    /// 22.75, 7.7, the board's.
    static let heights: [CGFloat] = RecordKeyGeometry.restingHeights(tallest: 26)

    #if os(macOS)
    private static let scale: CGFloat = 0.75
    #else
    private static let scale: CGFloat = 1
    #endif

    var body: some View {
        let s = Self.scale
        Group {
            if style == .ring {
                // The always-on ring (board P-Home; the menu bar icon's hollow ring): 22 pt, a 2.5 pt ink line.
                Circle()
                    .strokeBorder(DS.Colour.ink, lineWidth: 2.5 * s)
                    .frame(width: 22 * s, height: 22 * s)
            } else {
                HStack(alignment: .center, spacing: 2 * s) {
                    ForEach(Array(Self.heights.enumerated()), id: \.offset) { index, height in
                        RoundedRectangle(cornerRadius: 1.5 * s, style: .continuous)
                            .fill(colour(index))
                            .frame(width: 3 * s, height: height * s)
                    }
                }
            }
        }
        .frame(width: (style == .ring ? 22 : 34) * s, height: 28 * s)
        .accessibilityHidden(true)
    }

    private func colour(_ index: Int) -> Color {
        switch style {
        case .prism:
            let bands = RecordKeyGeometry.barHex
            return Color(hex: bands[index % bands.count])
        case .white:
            return Color.white
        case .grey, .ring:
            return DS.Colour.secondary
        }
    }
}

/// A fixed size on the Mac; on the iPhone a size that follows Dynamic Type next to `style` (as the kit's `NowFont`).
struct NowText: ViewModifier {
    let iPhone: CGFloat
    let mac: CGFloat
    let weight: Font.Weight
    let style: Font.TextStyle

    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: mac, weight: weight))
        #else
        content.scaledFont(size: iPhone, weight: weight, relativeTo: style)
        #endif
    }
}

#Preview("Now card states") {
    ScrollView {
        VStack(spacing: 14) {
            NowCardContent(card: NowCard(main: .listening(minutes: 48, saves: [
                NowCardSave(choice: .last(5), slot: .five), NowCardSave(choice: .last(15), slot: .fifteen),
                NowCardSave(choice: .all(48), slot: .all),
            ]), notice: .iCloudDecision, platform: .iPhone))
            NowCardContent(card: NowCard(main: .keepGoing(keptSeconds: 72 * 60), platform: .iPhone))
            NowCardContent(card: NowCard(main: .recording(elapsed: 724, alwaysOnPaused: true, paused: false,
                                                          sources: .microphone), platform: .iPhone))
            NowCardContent(card: NowCard(main: .settingUp(progress: 0.6), platform: .iPhone))
            NowCardContent(card: NowCard(main: .alwaysOnPaused(reason: "Paused · Low Power Mode"), platform: .iPhone))
            NowCardContent(card: NowCard(main: .setupFailed(detail: "The speech models couldn't load. Try again."),
                                         platform: .iPhone))
            NowCardContent(card: NowCard(notice: .audioSyncIntro, platform: .iPhone),
                           actions: NowCardActions(audioIntroDetail: "3 recordings, 42 MB, upload on Wi-Fi."))
        }
        .padding(16)
    }
    .screenBackground()
}

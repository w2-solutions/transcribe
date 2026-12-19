import OSLog
import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

private let coachLog = Logger(subsystem: "ai.w2solutions.transcribe", category: "naming")

// Teaching naming once (glass build of 2026-12-19, decision 1; boards M-Naming-First and P-Transcript-First;
// `naming-coach.md`). The rules are `NamingCoach`'s (TranscribeKit); these views draw them.
//
// `NamingCoachCard` is the one-time "Who’s speaking?" prompt on a finished transcript. It shows only while the user
// has no saved person, has neither named anyone nor chosen Not now on this device (`AppSettings.namingCoachDone`), and
// someone in the transcript needs a name. It is the only exception to "no nagging for unnamed voices".
// - iPhone: a clip of the person who talked most, "Name Speaker 2" (the Name sheet through `Router`, with the other
//   candidates as its walk) and "Not now".
// - Mac: up to three rows, each a clip, the speaker's chip, their talk time and a name field. Tab moves between the
//   fields; Return saves every row that has a name, then the prompt is over; "Not Now".
//
// `RecognisedLine` is the one line the first automatic label ever shows ("Recognised Karan automatically.").

/// The one-time "Who’s speaking?" prompt. Draws nothing unless `NamingCoach.showsPrompt`.
struct NamingCoachCard: View {
    let recordingID: UUID
    let speakers: [TranscriptSpeaker]
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.showNamingPayoff) private var showNamingPayoff
    @Query private var matches: [Recording]
    @Query private var profiles: [VoiceProfile]
    /// One clip per candidate, read once per set of candidates (the transcript is decoded for it).
    @State private var clips: [SpeakerKey: NameSpeakerModel.Clip] = [:]
    /// Mac: what each row's field holds.
    @State private var names: [SpeakerKey: String] = [:]
    @State private var error: String?
    @FocusState private var focused: SpeakerKey?

    init(recordingID: UUID, speakers: [TranscriptSpeaker]) {
        self.recordingID = recordingID
        self.speakers = speakers
        _matches = Query(filter: #Predicate<Recording> { $0.id == recordingID })
    }

    var body: some View {
        let candidates = NamingCoach.candidates(speakers)
        if shows(candidates: candidates.count) {
            card(candidates)
                .task(id: candidates.map(\.key)) { loadClips(candidates) }
                .onDisappear {
                    if let playing = env.player.playingClipID, clips.values.contains(where: { $0.id == playing }) {
                        env.player.pause()
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AX.NamingCoach.card)
        }
    }

    // MARK: When

    private var recording: Recording? {
        guard let recording = matches.first, !GoneModels.isGone(recording) else { return nil }
        return recording
    }

    private func shows(candidates: Int) -> Bool {
        guard let recording else { return false }
        let saved = profiles.filter { !GoneModels.isGone($0) }.count
        return NamingCoach.showsPrompt(savedPeople: saved, coachDone: env.settings.namingCoachDone,
                                       stageIsReady: recording.stage == .ready, candidates: candidates)
    }

    // MARK: Clips

    private var audioURL: URL? {
        guard let recording else { return nil }
        // Reads audio sync's `revision`, so a clip becomes playable when its download lands.
        _ = env.sync?.audio?.revision
        guard env.store.hasLocalAudio(recording) else { return nil }
        return env.paths.audioURL(fileName: recording.audioFileName)
    }

    private func loadClips(_ candidates: [NamingCoach.Candidate]) {
        guard let recording else { return }
        let turns = recording.transcript?.turns ?? []
        var out: [SpeakerKey: NameSpeakerModel.Clip] = [:]
        for candidate in candidates {
            guard let clip = CleanSpeech.listenClips(for: candidate.key, turns: turns, max: 1).first else { continue }
            out[candidate.key] = NameSpeakerModel.Clip(id: "\(recordingID.uuidString)-\(candidate.key)-coach",
                                                       range: clip.range, quote: clip.quote, peaks: [])
        }
        clips = out
    }

    private func toggle(_ clip: NameSpeakerModel.Clip) {
        guard let audioURL else { return }
        if env.player.playingClipID == clip.id {
            env.player.pause()
        } else {
            env.player.playClip(url: audioURL, range: clip.range, id: clip.id)
        }
    }

    // MARK: Words

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(NamingCoach.promptTitle)
                .modifier(CoachTitleFont())
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(AX.NamingCoach.title)
            Text(NamingCoach.promptBody(platform: .current))
                .modifier(CoachBodyFont())
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.NamingCoach.body)
        }
    }

    private var notNowTitle: String { NamingCoach.notNowTitle(platform: .current) }

    /// Not now: the prompt is over for good on this device.
    private func notNow() {
        if let playing = env.player.playingClipID, clips.values.contains(where: { $0.id == playing }) {
            env.player.pause()
        }
        withAnimation(.snappy) { env.settings.namingCoachDone = true }
    }

    // MARK: Card

    #if os(macOS)
    private func card(_ candidates: [NamingCoach.Candidate]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            titleBlock
                .padding(.bottom, 2)
            // A grid, so the chips, the talk times and the fields each start on one line whatever a row's chip and
            // time measure (board M-Naming-First).
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                    macRow(candidate, index: index, candidates: candidates)
                }
            }
            if let error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.NamingCoach.error)
            }
            HStack(spacing: 6) {
                KeyCap("↩")
                Text("Save")
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.secondary)
                KeyCap("⇥")
                    .padding(.leading, 8)
                Text("Next")
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.secondary)
                Spacer(minLength: 8)
                Button(action: notNow) {
                    Text(notNowTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DS.Colour.accentText)
                        .padding(.horizontal, 8)
                        .frame(minHeight: Self.macRowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(notNowTitle)
                .accessibilityIdentifier(AX.NamingCoach.notNow)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DS.Colour.accentFill)
        }
    }

    /// A row's height: the play disc's, the field's and Not Now's (the Mac's 28 pt pointer target; board
    /// M-Naming-First).
    private static let macRowHeight: CGFloat = 28

    private func macRow(_ candidate: NamingCoach.Candidate, index: Int,
                        candidates: [NamingCoach.Candidate]) -> some View {
        GridRow(alignment: .center) {
            macPlayDisc(candidate, index: index)
            SpeakerChip(name: candidate.name, slot: candidate.slot, style: .unnamed, size: .compact)
            Text(DisplayFormat.duration(candidate.totalSeconds))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityLabel("Spoke for \(DisplayFormat.spokenDuration(candidate.totalSeconds))")
            TextField("Name", text: nameBinding(candidate.key))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colour.ink)
                .autocorrectionDisabled()
                .textContentType(.name)
                .focused($focused, equals: candidate.key)
                .onSubmit { saveAll(candidates) }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: Self.macRowHeight)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.surface)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(focused == candidate.key ? DS.Colour.accent : DS.Colour.sharedOutline,
                                      lineWidth: focused == candidate.key ? 1.5 : 1)
                }
                .accessibilityLabel("Name for \(candidate.name)")
                .accessibilityIdentifier(AX.NamingCoach.field(index))
        }
    }

    /// The row's clip as a small play disc; an empty space of the same width while there is no clip or no audio here,
    /// so the rows stay in line.
    @ViewBuilder
    private func macPlayDisc(_ candidate: NamingCoach.Candidate, index: Int) -> some View {
        if let clip = clips[candidate.key], audioURL != nil {
            let isPlaying = env.player.playingClipID == clip.id
            Button { toggle(clip) } label: {
                Circle()
                    .fill(isPlaying ? DS.Colour.accent : DS.Colour.surface)
                    .frame(width: Self.macRowHeight, height: Self.macRowHeight)
                    .overlay {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(isPlaying ? DS.Colour.onAccent : DS.Colour.accent)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(isPlaying ? "Pause" : "Play") clip of \(candidate.name): \(clip.quote)")
            .accessibilityIdentifier(AX.NamingCoach.clip(index))
        } else {
            Color.clear
                .frame(width: Self.macRowHeight, height: Self.macRowHeight)
                .accessibilityHidden(true)
        }
    }

    private func nameBinding(_ key: SpeakerKey) -> Binding<String> {
        Binding(get: { names[key] ?? "" }, set: { names[key] = $0 })
    }

    /// Return: names every row whose field holds a name, through `NameSpeakerModel` (so each save follows the Name
    /// sheet's rules, and a name typed twice is one person). One payoff toast says all of them.
    private func saveAll(_ candidates: [NamingCoach.Candidate]) {
        guard let recording else { return }
        var savedNames: [String] = []
        var turns = 0
        var allRemembered = true
        var lastResult: NameResult?
        error = nil
        for candidate in candidates {
            let typed = (names[candidate.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !typed.isEmpty else { continue }
            let saved = (try? env.container.mainContext.fetch(FetchDescriptor<VoiceProfile>())) ?? []
            let model = NameSpeakerModel(recording: recording, key: candidate.key, mode: .name, profiles: saved,
                                         syncOn: env.copy.syncOn)
            model.name = typed
            guard model.canSave else {
                error = NameSpeakerModel.message(for: StoreError.invalidName)
                break
            }
            do {
                let count = model.labelledTurnCount
                let name = model.payoffName
                guard let result = try model.save(using: env.store) else { continue }
                savedNames.append(name)
                turns += count
                if !result.sampleStored { allRemembered = false }
                lastResult = result
                names[candidate.key] = nil
            } catch {
                coachLog.error("Save failed: \(String(describing: error), privacy: .public)")
                self.error = NameSpeakerModel.message(for: error)
                break
            }
        }
        guard !savedNames.isEmpty else { return }
        if let playing = env.player.playingClipID, clips.values.contains(where: { $0.id == playing }) {
            env.player.pause()
        }
        focused = nil
        env.settings.namingCoachDone = true
        if savedNames.count == 1 {
            showNamingPayoff?(NamingPayoff.saved(name: savedNames[0], turns: turns, result: lastResult))
        } else {
            // "Karan and Priya · 30 turns labelled."
            let joined = savedNames.dropLast().joined(separator: ", ") + " and " + savedNames[savedNames.count - 1]
            showNamingPayoff?(NamingPayoff(name: joined, turns: turns, remembered: allRemembered))
        }
    }
    #else
    private func card(_ candidates: [NamingCoach.Candidate]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            titleBlock
            if let first = candidates.first, let clip = clips[first.key] {
                NameClipRow(quote: clip.quote, duration: clip.range.duration,
                            isPlaying: env.player.playingClipID == clip.id, canPlay: audioURL != nil) {
                    toggle(clip)
                }
                .padding(.vertical, 6)
                .padding(.leading, 6)
                .padding(.trailing, 14)
                .background { Capsule(style: .continuous).fill(DS.Colour.neutralFill) }
                .accessibilityIdentifier(AX.NamingCoach.clip(0))
            }
            if let first = candidates.first {
                HStack(spacing: 8) {
                    Button { name(first, candidates: candidates) } label: {
                        Text(NamingCoach.nameButton(first.name))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillButtonStyle(.primary))
                    .accessibilityIdentifier(AX.NamingCoach.nameButton)
                    Button(action: notNow) {
                        Text(notNowTitle)
                    }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier(AX.NamingCoach.notNow)
                }
            }
        }
        .padding(16)
        .surfaceCard(radius: DS.Radius.list)
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.list, style: .continuous)
                .strokeBorder(DS.Colour.accent.opacity(0.55), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }

    /// "Name Speaker 2": the Name sheet for the person who talked most, then the other candidates as its walk.
    private func name(_ first: NamingCoach.Candidate, candidates: [NamingCoach.Candidate]) {
        if let playing = env.player.playingClipID, clips.values.contains(where: { $0.id == playing }) {
            env.player.pause()
        }
        let rest = candidates.map(\.key).filter { $0 != first.key }
        router.nameSpeaker(NameSpeakerContext(recordingID: recordingID, key: first.key, mode: .name, followUps: rest))
    }
    #endif
}

private struct CoachTitleFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 15, weight: .semibold))
        #else
        content.scaledFont(size: 19, weight: .bold, relativeTo: .title3)
        #endif
    }
}

private struct CoachBodyFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 12))
        #else
        content.scaledFont(size: 15, relativeTo: .subheadline)
        #endif
    }
}

/// The one line the first automatic label ever shows: "Recognised Karan automatically." It decides once per
/// appearance (so the line stays while this transcript is on screen), then sets `AppSettings.firstAutoLabelSeen`, and
/// no transcript shows it again on this device. Draws nothing otherwise.
struct RecognisedLine: View {
    let speakers: [TranscriptSpeaker]
    @Environment(AppEnvironment.self) private var env
    @State private var line: String?

    init(speakers: [TranscriptSpeaker]) {
        self.speakers = speakers
    }

    var body: some View {
        Group {
            if let line {
                Label {
                    Text(line)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle")
                        .accessibilityHidden(true)
                }
                .modifier(CoachBodyFont())
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line)
                .accessibilityValue(line)
                .staticTextOnMac()
                .accessibilityIdentifier(AX.NamingCoach.recognisedLine)
            }
        }
        .onAppear { decide() }
        .onChange(of: speakers) { decide() }
    }

    /// The speakers can arrive after the view does (a recording that becomes ready while open), so this runs again
    /// when they change, until it has a line.
    private func decide() {
        guard line == nil else { return }
        guard let text = NamingCoach.recognisedLine(alreadySeen: env.settings.firstAutoLabelSeen,
                                                    speakers: speakers) else { return }
        line = text
        env.settings.firstAutoLabelSeen = true
    }
}

#Preview("Recognised line") {
    Text(NamingCoach.recognisedLine(alreadySeen: false, speakers: [
        TranscriptSpeaker(key: "S1", ordinal: 1, slot: 0, label: .autoLabelled, name: "Karan")
    ]) ?? "")
    .padding()
}

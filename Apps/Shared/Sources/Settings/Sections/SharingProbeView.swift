import SwiftUI
import TranscribeCloudKit
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// TEMPORARY, testers only (`sharing-status.md`, "Sharing test (2026-12-05)"): Settings → Troubleshooting → Sharing
// test. It runs `SharingProbe` against this build's real iCloud. Remove this file, its row and its identifiers with
// the probe once the three questions are answered.

/// The probe and its log, kept for the whole launch so closing the screen loses nothing.
@MainActor @Observable
final class SharingProbeModel {
    static let shared = SharingProbeModel()

    /// The log is also kept in a file in Caches, so it survives the app stopping in the middle of a step.
    @ObservationIgnored let probe = SharingProbe(
        logFile: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SharingProbe.log"))
    private(set) var lines: [String] = []
    private(set) var running = false
    private(set) var people: [SharingProbe.Person] = []
    var selectedZone: String?

    /// The row shows only in a build that runs real sharing: never with the fake engine, in UI tests, or without a
    /// share transport.
    static func isAvailable(_ env: AppEnvironment) -> Bool {
        !env.config.uiTesting && !env.config.useFakeEngine && env.sharedWithMe != nil
    }

    func refresh() async { lines = await probe.logLines() }

    /// Runs one step; the log refreshes twice a second while it runs.
    func run(_ work: @escaping @Sendable (SharingProbe) async -> Void) {
        guard !running else { return }
        running = true
        let probe = self.probe
        Task {
            let ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    await self?.refresh()
                }
            }
            await work(probe)
            ticker.cancel()
            await refresh()
            running = false
        }
    }

    func readPeople() {
        guard !running else { return }
        running = true
        let probe = self.probe
        Task {
            let found = await probe.readPeople()
            people = found
            if selectedZone == nil || !found.contains(where: { $0.zoneName == selectedZone }) {
                selectedZone = found.first?.zoneName
            }
            await refresh()
            running = false
        }
    }
}

/// Settings → Troubleshooting: "Sharing test (testers only)", opening `SharingProbeView` in a sheet.
struct SharingProbeRow: View {
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            ValueRow(systemImage: "person.2.badge.gearshape", tint: .neutral, title: "Sharing test (testers only)",
                     value: nil)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens a test of sharing for testers.")
        .accessibilityIdentifier(AX.SharingProbe.row)
        .sheet(isPresented: $showing) {
            NavigationStack {
                SharingProbeView()
            }
            #if os(macOS)
            .frame(minWidth: 560, idealWidth: 620, minHeight: 640, idealHeight: 760)
            #endif
        }
    }
}

/// The test screen: a short explanation, the owner's steps, the person's step, and the log with Copy Log.
struct SharingProbeView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var model = SharingProbeModel.shared
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("This tests a new way to share audio. It uses your real iCloud. Run it only when asked.")
                    .font(DS.Typo.cardBody)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                SectionHeader("If you shared with someone").padding(.top, 18).padding(.bottom, 6)
                SettingsCard {
                    stepRow("1. Read people", icon: "person.2", id: AX.SharingProbe.readPeople) { model.readPeople() }
                    if model.people.count > 1 { personPicker }
                    stepRow("2. Share test files", icon: "square.and.arrow.up", id: AX.SharingProbe.shareFiles,
                            enabled: model.selectedZone != nil) {
                        guard let zone = model.selectedZone else { return }
                        model.run { await $0.shareTestFiles(zoneName: zone) }
                    }
                    stepRow("3. Remove them from the test files", icon: "person.badge.minus",
                            id: AX.SharingProbe.removeFromFiles) {
                        model.run { await $0.removeFromTestFiles() }
                    }
                    stepRow("Storage test A (100 MB)", icon: "externaldrive", id: AX.SharingProbe.storageA) {
                        model.run { await $0.uploadStorageTestFile(.a) }
                    }
                    stepRow("Storage test B (100 MB)", icon: "externaldrive", id: AX.SharingProbe.storageB) {
                        model.run { await $0.uploadStorageTestFile(.b) }
                    }
                    stepRow("4. Clean up", icon: "trash", id: AX.SharingProbe.cleanUp) {
                        model.run { await $0.cleanUp() }
                    }
                }
                SettingsFootnote(selectedPersonNote)
                SettingsFootnote("The storage test uploads 200 MB to your iCloud: 100 MB for A and 100 MB for B. Use Wi-Fi. Check iCloud storage in the Settings app before A, between A and B, and after B.")

                SectionHeader("If someone shared with you").padding(.top, 18).padding(.bottom, 6)
                SettingsCard {
                    stepRow("Check test files", icon: "checkmark.icloud", id: AX.SharingProbe.check) {
                        model.run { await $0.check() }
                    }
                }
                SettingsFootnote("Tap it after the sender shares the test files, and again after they remove you.")

                HStack {
                    SectionHeader("Log")
                    Spacer()
                    if model.running {
                        ProgressView().controlSize(.small).accessibilityIdentifier(AX.SharingProbe.running)
                    }
                }
                .padding(.top, 18).padding(.bottom, 6)
                SettingsCard {
                    Button { copyLog() } label: {
                        ValueRow(systemImage: "doc.on.clipboard", tint: .neutral, title: copied ? "Copied" : "Copy log",
                                 value: nil, accessory: .none)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Copies the test log. It has no names, emails or links.")
                    .accessibilityIdentifier(AX.SharingProbe.copyLog)
                    Text(model.lines.joined(separator: "\n"))
                        .font(DS.Typo.monoSmall)
                        .foregroundStyle(DS.Colour.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .accessibilityIdentifier(AX.SharingProbe.log)
                }
            }
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.bottom, 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.SharingProbe.screen)
        .navigationTitle("Sharing test")
        .inlineNavigationTitle()
        .screenBackground()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.accessibilityIdentifier(AX.SharingProbe.done)
            }
        }
        .task { await model.refresh() }
    }

    private var selectedPersonNote: String {
        guard let zone = model.selectedZone, let person = model.people.first(where: { $0.zoneName == zone }) else {
            return "Start with Read people. The test uses someone who has already accepted your invitation."
        }
        return "Testing with \(label(person)): \(person.accepted) of \(person.others) accepted."
    }

    private var personPicker: some View {
        HStack {
            Text("Person").font(DS.Typo.rowTitle).foregroundStyle(DS.Colour.ink)
            Spacer()
            Picker("Person", selection: Binding(get: { model.selectedZone }, set: { model.selectedZone = $0 })) {
                ForEach(model.people) { person in
                    Text(label(person)).tag(Optional(person.zoneName))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .disabled(model.running)
            .accessibilityIdentifier(AX.SharingProbe.personPicker)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
    }

    /// The person's name on this device, else "Person N".
    private func label(_ person: SharingProbe.Person) -> String {
        if let name = env.sync?.sharing?.person(person.personID)?.label, !name.isEmpty { return name }
        let index = (model.people.firstIndex(of: person) ?? 0) + 1
        return "Person \(index)"
    }

    private func stepRow(_ title: String, icon: String, id: String, enabled: Bool = true,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ValueRow(systemImage: icon, tint: .neutral, title: title, value: nil, accessory: .none)
        }
        .buttonStyle(.plain)
        .disabled(model.running || !enabled)
        .opacity(model.running || !enabled ? 0.5 : 1)
        .accessibilityIdentifier(id)
    }

    private func copyLog() {
        Pasteboard.copy(model.lines.joined(separator: "\n"))
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

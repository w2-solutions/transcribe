import Foundation
import Testing
@testable import TranscribeFluid

/// `StableModelsFolder` with a stand-in for "every model file is here": a folder is complete when it has `done`.
@Suite("StableModelsFolder")
struct StableModelsFolderTests {
    static let complete: @Sendable (URL) -> Bool = {
        FileManager.default.fileExists(atPath: $0.appendingPathComponent("done").path)
    }

    private func makeSource(complete: Bool = true) throws -> URL {
        let source = try TestAudio.temporaryDirectory().appendingPathComponent("pack", isDirectory: true)
        let inner = source.appendingPathComponent("parakeet/Encoder.mlmodelc", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data("weights".utf8).write(to: inner.appendingPathComponent("weight.bin"))
        if complete { try Data().write(to: source.appendingPathComponent("done")) }
        return source
    }

    private func folder(_ id: String, base: URL) -> StableModelsFolder {
        StableModelsFolder(base: base, id: id, isComplete: Self.complete)
    }

    @Test func adoptCopiesTheWholeTreeAndIsThenInstalled() throws {
        let base = try TestAudio.temporaryDirectory().appendingPathComponent("SpeechModels", isDirectory: true)
        let stable = folder("SpeechModels-aaaa", base: base)
        #expect(stable.installed() == nil)
        let root = try stable.adopt(from: try makeSource())
        #expect(root == base.appendingPathComponent("SpeechModels-aaaa", isDirectory: true))
        #expect(stable.installed() == root)
        let weights = root.appendingPathComponent("parakeet/Encoder.mlmodelc/weight.bin")
        #expect(try Data(contentsOf: weights) == Data("weights".utf8))
        // Nothing but the id's folder is left in the base.
        #expect(try FileManager.default.contentsOfDirectory(atPath: base.path) == ["SpeechModels-aaaa"])
    }

    /// The path is the same on every launch: a second folder value for the same id finds the first one's copy.
    @Test func aLaterLaunchFindsTheSameFolderWithoutCopying() throws {
        let base = try TestAudio.temporaryDirectory().appendingPathComponent("SpeechModels", isDirectory: true)
        let first = try folder("SpeechModels-aaaa", base: base).adopt(from: try makeSource())
        let later = folder("SpeechModels-aaaa", base: base)
        #expect(later.installed() == first)
        // Adopting again copies nothing, even from a source that is gone.
        #expect(try later.adopt(from: URL(fileURLWithPath: "/nonexistent")) == first)
    }

    @Test func newModelsReplaceTheOldFolderAndAnInterruptedCopy() throws {
        let base = try TestAudio.temporaryDirectory().appendingPathComponent("SpeechModels", isDirectory: true)
        try folder("SpeechModels-aaaa", base: base).adopt(from: try makeSource())
        let leftover = base.appendingPathComponent(".incoming-1234", isDirectory: true)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try folder("SpeechModels-bbbb", base: base).adopt(from: try makeSource())
        #expect(try FileManager.default.contentsOfDirectory(atPath: base.path) == ["SpeechModels-bbbb"])
    }

    @Test func anIncompleteSourceIsRefusedAndLeavesNothing() throws {
        let base = try TestAudio.temporaryDirectory().appendingPathComponent("SpeechModels", isDirectory: true)
        let stable = folder("SpeechModels-aaaa", base: base)
        #expect(throws: (any Error).self) { try stable.adopt(from: try makeSource(complete: false)) }
        #expect(stable.installed() == nil)
        #expect(!FileManager.default.fileExists(atPath: stable.url.path))
    }

    /// An incomplete folder in the id's place (files lost from the caches) is not installed and is replaced.
    @Test func anIncompleteFolderInPlaceIsReplaced() throws {
        let base = try TestAudio.temporaryDirectory().appendingPathComponent("SpeechModels", isDirectory: true)
        let stable = folder("SpeechModels-aaaa", base: base)
        try FileManager.default.createDirectory(at: stable.url, withIntermediateDirectories: true)
        #expect(stable.installed() == nil)
        let root = try stable.adopt(from: try makeSource())
        #expect(stable.installed() == root)
    }

    @Test func theDefaultBaseIsInTheCachesFolder() {
        let base = StableModelsFolder.defaultBase()
        #expect(base.lastPathComponent == "SpeechModels")
        #expect(base.deletingLastPathComponent().lastPathComponent == "Caches")
    }
}

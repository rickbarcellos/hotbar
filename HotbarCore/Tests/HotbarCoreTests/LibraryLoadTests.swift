import Foundation
import Testing
import HotbarCore

private let current = try! LibraryCodec.decode(LibraryCodec.encode(Library(emptyPage: "Now")))
private let newer = try! LibraryCodec.decode(Data(#"{"schema": 3, "pages": [{"id": "p", "title": "Later", "items": []}]}"#.utf8))

struct LibraryLoadPlanTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let primary: LibraryRead
        let backup: LibraryRead
        let source: LibraryLoadPlan.Source
        let renamePrimary: Bool
        let renameBackup: Bool
        let readOnly: Bool
        let notice: LibraryLoadPlan.Notice?
        var testDescription: String { name }
    }

    @Test(arguments: [
        Case(name: "a readable library", primary: .decoded(current), backup: .decoded(current),
             source: .primary, renamePrimary: false, renameBackup: false, readOnly: false, notice: nil),
        Case(name: "a readable library beside a broken backup", primary: .decoded(current), backup: .failed(.malformed),
             source: .primary, renamePrimary: false, renameBackup: true, readOnly: false, notice: nil),
        Case(name: "a newer Hotbar's library it can still read", primary: .decoded(newer), backup: .failed(.malformed),
             source: .primary, renamePrimary: false, renameBackup: false, readOnly: true, notice: .readOnly),
        Case(name: "first launch", primary: .missing, backup: .missing,
             source: .firstLaunch, renamePrimary: false, renameBackup: false, readOnly: false, notice: nil),
        Case(name: "no library but a backup", primary: .missing, backup: .decoded(current),
             source: .backup, renamePrimary: false, renameBackup: false, readOnly: false, notice: nil),
        Case(name: "no library and a broken backup", primary: .missing, backup: .failed(.newerSchema(9)),
             source: .firstLaunch, renamePrimary: false, renameBackup: true, readOnly: false, notice: nil),
        Case(name: "a corrupt library with a backup", primary: .failed(.malformed), backup: .decoded(current),
             source: .backup, renamePrimary: true, renameBackup: false, readOnly: false, notice: .restored),
        Case(name: "a library breaking an invariant", primary: .failed(.invalid(.noPages)), backup: .decoded(current),
             source: .backup, renamePrimary: true, renameBackup: false, readOnly: false, notice: .restored),
        Case(name: "a corrupt library and no backup", primary: .failed(.unsupportedSchema(0)), backup: .missing,
             source: .firstLaunch, renamePrimary: true, renameBackup: false, readOnly: false, notice: .startedOver),
        Case(name: "a corrupt library and a corrupt backup", primary: .failed(.malformed), backup: .failed(.malformed),
             source: .firstLaunch, renamePrimary: true, renameBackup: true, readOnly: false, notice: .startedOver),
        Case(name: "a newer library it can't read, with a backup", primary: .failed(.newerSchema(3)), backup: .decoded(current),
             source: .backup, renamePrimary: false, renameBackup: false, readOnly: true, notice: .readOnly),
        Case(name: "a newer library it can't read, no backup", primary: .failed(.newerSchema(3)), backup: .failed(.malformed),
             source: .firstLaunch, renamePrimary: false, renameBackup: false, readOnly: true, notice: .readOnly),
    ])
    func decides(_ c: Case) {
        let plan = LibraryLoadPlan(primary: c.primary, backup: c.backup)
        #expect(plan.source == c.source)
        #expect(plan.renamePrimary == c.renamePrimary)
        #expect(plan.renameBackup == c.renameBackup)
        #expect(plan.readOnly == c.readOnly)
        #expect(plan.notice == c.notice)
    }

    @Test func neverRenamesAFileItLoadsOrWritesInAReadOnlyRun() {
        let reads: [LibraryRead] = [.missing, .decoded(current), .decoded(newer), .failed(.malformed), .failed(.newerSchema(3)),
                                    .failed(.unsupportedSchema(-1)), .failed(.invalid(.noPages))]
        for primary in reads {
            for backup in reads {
                let plan = LibraryLoadPlan(primary: primary, backup: backup)
                if plan.readOnly { #expect(!plan.renameBackup) }
                if plan.source == .primary { #expect(!plan.renamePrimary) }
                if plan.source == .backup { #expect(!plan.renameBackup) }
                if case .failed(.newerSchema) = primary { #expect(plan.readOnly && !plan.renamePrimary) }
                if case .failed = primary, plan.renamePrimary { #expect(plan.notice == .restored || plan.notice == .startedOver) }
            }
        }
    }
}

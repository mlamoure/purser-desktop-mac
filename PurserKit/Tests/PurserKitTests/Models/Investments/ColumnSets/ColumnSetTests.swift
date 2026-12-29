import Foundation
import Testing

@testable import PurserKit

@MainActor struct ColumnSetTests {
    private let preferences = MemoryDefaults()
    private var simple: [HoldingColumn] { HoldingColumnSet.simple.columns }

    private func add(_ name: String, to sets: SavedColumnSets) {
        let editor = ColumnSetEditor(sets, from: simple)
        editor.name = name
        _ = editor.save()
    }

    @Test func theBuiltInSetsHaveTheWebsColumns() {
        #expect(
            HoldingColumnSet.performance.columns.map(\.rawValue)
                == ["value", "added", "period_gain", "return", "vs_benchmark"])
        #expect(
            HoldingColumnSet.tax.columns.map(\.rawValue)
                == ["shares", "cost_basis", "value", "short_term", "long_term"])
    }

    @Test func aSetIsNamedOrderedAndKept() throws {
        let sets = SavedColumnSets(preferences: preferences)
        let editor = ColumnSetEditor(sets, from: simple)
        #expect(editor.title == "New Column Set" && editor.isNew)
        #expect(editor.status == "Name the set to save it." && !editor.canSave)
        editor.name = "  Mine "
        #expect(editor.status == "5 columns." && editor.canSave)
        editor.set(.price, on: false)
        editor.set(.paidOut, on: true)
        editor.move(.value, by: -1)
        #expect(editor.status == "Value moved to 1 of 5")
        #expect(!editor.canMove(.value, by: -1) && editor.canMove(.value, by: 1))
        editor.set(.value, on: false)
        #expect(editor.lines.first?.note == "always shown" && editor.lines.first?.isOn == true)
        #expect(editor.lines.count == HoldingColumn.allCases.count)
        #expect(editor.lines.first { $0.column == .paidOut }?.note == "for the period")
        let saved = try #require(editor.save())
        #expect(saved.name == "Mine")
        #expect(saved.columns == [.value, .shares, .totalGain, .weight, .paidOut])
        // Kept on this Mac.
        let later = SavedColumnSets(preferences: preferences)
        #expect(later.all == [saved] && later.shown(saved.columns) == saved)
        #expect(later.shown(saved.columns.reversed()) == nil)
        let change = ColumnSetEditor(later, editing: saved, from: [])
        #expect(change.title == "Edit Column Set" && change.name == "Mine")
        change.name = "Yours"
        #expect(change.save()?.id == saved.id && later.all.map(\.name) == ["Yours"])
        change.delete()
        #expect(later.all.isEmpty && SavedColumnSets(preferences: preferences).all.isEmpty)
    }

    @Test func aSetHasTwoToEightColumns() {
        let sets = SavedColumnSets(preferences: preferences)
        let editor = ColumnSetEditor(sets, from: [.value])
        editor.name = String(repeating: "x", count: 50)
        #expect(editor.name.count == 40)
        #expect(editor.status == "Choose 2 to 8 columns; 1 chosen." && !editor.canSave)
        for column in HoldingColumn.allCases { editor.set(column, on: true) }
        #expect(editor.status == "Choose 2 to 8 columns; 16 chosen." && editor.save() == nil)
    }

    @Test func aDropPutsAColumnWhereItFell() {
        let editor = ColumnSetEditor(SavedColumnSets(preferences: preferences), from: simple)
        editor.drop(.shares, before: 3)
        #expect(editor.chosen == [.price, .value, .shares, .totalGain, .weight])
        editor.drop(.weight, before: 0)
        #expect(editor.chosen.first == .weight)
        // Among those that are not in the set is the end of those that are.
        editor.drop(.weight, before: 12)
        #expect(editor.chosen.last == .weight)
        editor.drop(.lots, before: 0)
        #expect(!editor.chosen.contains(.lots))
    }

    @Test func thisMacKeepsTwelve() {
        let sets = SavedColumnSets(preferences: preferences)
        for number in 1...12 { add("Set \(number)", to: sets) }
        #expect(sets.isFull && sets.all.count == 12)
        let editor = ColumnSetEditor(sets, from: simple)
        editor.name = "One more"
        #expect(editor.status == "This Mac keeps 12 column sets; delete one to add another.")
        #expect(editor.save() == nil && sets.all.count == 12)
        #expect(ColumnSetEditor(sets, editing: sets.all[0], from: []).canSave)
    }

    @Test func whatCannotBeReadIsDropped() throws {
        let stored = """
            [{"id":"a","name":"Good","columns":["value","shares","gone","shares"]},
             {"id":"a","name":"Twice","columns":["value","shares"]},
             {"id":"b","name":" ","columns":["value","shares"]},
             {"id":"c","name":"No value","columns":["price","shares"]},
             {"id":"tax","name":"Built in","columns":["value","shares"]},
             {"id":"d","name":"One","columns":["value","gone"]}]
            """
        preferences.set(Data(stored.utf8), forKey: "investments.columnSets")
        let sets = SavedColumnSets(preferences: preferences)
        #expect(sets.all.map(\.name) == ["Good"] && sets.all[0].columns == [.value, .shares])
        preferences.set(Data("nonsense".utf8), forKey: "investments.columnSets")
        #expect(SavedColumnSets(preferences: preferences).all.isEmpty)
    }
}

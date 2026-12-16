//
//  MlisbTableDirectionTests.swift
//  MarkdownEngineTests
//
//  mlisb: a table has one writing direction, taken from all of its text.
//

import AppKit
import Foundation
import Testing
@testable import MarkdownEngine

@Suite("Table writing direction")
struct MlisbTableDirectionTests {

    private func direction(_ source: String) throws -> NSWritingDirection {
        MarkdownStyler.tableWritingDirection(try #require(MarkdownStyler.parseTableSource(source)))
    }

    @Test("An English table stays left to right when a cell opens with a Hebrew quote")
    func englishTableWithHebrewQuotes() throws {
        let source = """
        | Value | Meaning in code |
        |---|---|
        | `'U'` | "*** ההצהרה במצב עידכון ***" (the declaration is in update mode): a correction is being prepared |
        | `'D'` | "*** ההצהרה מוכנה לביטול במכס ***" (ready) |
        """
        #expect(try direction(source) == .leftToRight)
    }

    @Test("A Hebrew or Arabic table is right to left, whatever its code spans hold")
    func rightToLeftTable() throws {
        let hebrew = """
        | עמודה | משמעות |
        |---|---|
        | `ca_i_resh_master.declaration_mode` | ההצהרה במצב עידכון |
        | `ca_i_resh_master.must_resend` | null |
        """
        #expect(try direction(hebrew) == .rightToLeft)
        #expect(try direction("| اسم | قيمة |\n|---|---|\n| حالة | API |") == .rightToLeft)
    }

    @Test("A table with no letters is left to right")
    func noLetters() throws {
        #expect(try direction("| 1 | 2 |\n|---|---|\n| 3 | ٤ |") == .leftToRight)
    }
}

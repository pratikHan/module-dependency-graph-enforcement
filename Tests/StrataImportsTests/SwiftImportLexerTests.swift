import StrataImports
import Testing

/// Module names found, in order.
func modules(_ source: String) -> [String] {
    ImportScanner.swiftImports(in: source).map(\.module)
}

@Suite struct SwiftImportLexerTests {
    // MARK: Basics

    @Test func plainImportsWithLineNumbers() {
        let imports = ImportScanner.swiftImports(in: """
        import Foundation

        import UIKit; import SwiftUI
        """)
        #expect(imports == [
            ImportStatement(module: "Foundation", line: 1),
            ImportStatement(module: "UIKit", line: 3),
            ImportStatement(module: "SwiftUI", line: 3),
        ])
    }

    @Test func submodulesAndScopedImportsNameTheTopLevelModule() {
        let imports = ImportScanner.swiftImports(in: """
        import Darwin.C
        import struct CheckoutInterface.CheckoutRequest
        import func Darwin.C.exit
        import `Weird Module`
        """)
        #expect(imports.map(\.module) == ["Darwin", "CheckoutInterface", "Darwin", "Weird Module"])
        #expect(imports.map(\.kind) == [nil, "struct", "func", nil])
    }

    @Test func attributesAndAccessLevels() {
        let imports = ImportScanner.swiftImports(in: """
        @testable import Feature
        @_exported import Reexported
        @_implementationOnly import Hidden
        @preconcurrency @_spi(Internal) import Legacy
        public import Domain
        internal import Utilities
        @_exported
        public
        import SplitAcrossLines
        """)
        #expect(imports.map(\.attributes) == [
            ["testable"], ["_exported"], ["_implementationOnly"], ["_spi", "preconcurrency"], [], [], ["_exported"],
        ])
        #expect(imports.map(\.accessLevel) == [nil, nil, nil, nil, "public", "internal", "public"])
        #expect(imports[0].isTestable)
        #expect(imports[1].isExported)
        #expect(imports.last?.line == 9)
    }

    @Test func conditionalImports() {
        let imports = ImportScanner.swiftImports(in: """
        import Foundation
        #if canImport(UIKit)
        import UIKit
        #elseif os(macOS)
        import AppKit
        #if DEBUG
        import DebugTools
        #endif
        #else
        import Glibc
        #endif
        import After
        """)
        #expect(imports.map(\.module) == ["Foundation", "UIKit", "AppKit", "DebugTools", "Glibc", "After"])
        #expect(imports.map(\.isConditional) == [false, true, true, true, true, false])
    }

    // MARK: Things that are not imports

    @Test func comments() {
        #expect(modules("""
        // import A
        /// import B
        /* import C */
        /*
         /* nested */ import D
         */
        /** import E */
        import Real // import F
        """) == ["Real"])
    }

    @Test func strings() {
        #expect(modules(##"""
        let a = "import A"
        let b = "escaped \" import B"
        let c = """
            import C
            """
        let d = #"raw " import D"#
        let e = ##"raw "# import E"##
        let f = #"""
            import F """ still inside
            """#
        import Real
        """##) == ["Real"])
    }

    @Test func interpolationsContainingStringsAndParentheses() {
        #expect(modules(##"""
        let a = "\(f("import A", (1, 2)))"
        let b = """
            \(g("""
                import B
                """))
            """
        let c = #"\#(h(")")) import C"#
        import Real
        """##) == ["Real"])
    }

    @Test func regexLiterals() {
        #expect(modules("""
        let r = #/import A/#
        let multi = #/
            import B
            /#
        import Real
        """) == ["Real"])
    }

    @Test func importAsLabelMemberOrInsideBrackets() {
        #expect(modules("""
        foo(import: 1)
        let x = settings.import
        func f(import name: String) {}
        enum E { case `import` }
        let y = [
            import
        ]
        import Real
        """) == ["Real"])
    }

    @Test func attributesOnOtherDeclarationsDoNotLeakIntoLaterImports() {
        let imports = ImportScanner.swiftImports(in: """
        @available(iOS 13, *)
        @MainActor
        final class Screen {}
        import Later
        """)
        #expect(imports == [ImportStatement(module: "Later", line: 4)])
    }

    // MARK: Robustness

    @Test func lineNumbersStayCorrectAfterMultiLineConstructs() {
        let imports = ImportScanner.swiftImports(in: #"""
        /*
         comment
        */
        let s = """
            text
            \(value)
            """
        import Ten
        """#)
        #expect(imports.map(\.line) == [8])
    }

    @Test func unterminatedStringRecoversOnTheNextLine() {
        #expect(modules("""
        let broken = "no closing quote
        import Next
        """) == ["Next"])
    }

    @Test func unicodeIdentifiers() {
        #expect(modules("import Módulo\nimport 模块") == ["Módulo", "模块"])
    }

    @Test func emptyAndIncompleteInput() {
        #expect(modules("").isEmpty)
        #expect(modules("import").isEmpty)
        #expect(modules("import struct").isEmpty == false)  // a module literally named "struct" is impossible, but don't crash
        #expect(modules("/* never closed").isEmpty)
        #expect(modules("\"never closed").isEmpty)
    }
}

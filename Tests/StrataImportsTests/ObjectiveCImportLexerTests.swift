import StrataImports
import Testing

@Suite struct ObjectiveCImportLexerTests {
    @Test func moduleImportsAndFrameworkHeaders() {
        let imports = ImportScanner.objectiveCImports(in: """
        @import UIKit;
        @import Foundation.NSString;
          #import <Networking/Networking.h>
        # include <Analytics/Events.h>
        #import "LocalHeader.h"
        #include <stdio.h>
        """)
        #expect(imports == [
            ImportStatement(module: "UIKit", line: 1),
            ImportStatement(module: "Foundation", line: 2),
            ImportStatement(module: "Networking", line: 3),
            ImportStatement(module: "Analytics", line: 4),
        ])
    }

    @Test func commentsAndStringsAreIgnored() {
        let imports = ImportScanner.objectiveCImports(in: """
        // @import A;
        /* #import <B/B.h>
           @import C; */
        NSString *url = @"http://example.com/*";
        @import Real;
        """)
        #expect(imports.map(\.module) == ["Real"])
    }

    @Test func preprocessorConditionals() {
        let imports = ImportScanner.objectiveCImports(in: """
        #if TARGET_OS_IOS
        @import UIKit;
        #endif
        #ifdef DEBUG
        #import <DebugKit/DebugKit.h>
        #endif
        @import Foundation;
        """)
        #expect(imports.map(\.isConditional) == [true, true, false])
    }
}

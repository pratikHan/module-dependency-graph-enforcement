// Edge cases the import scanner (build step 3) must handle.
// Expected real imports in this file: Foundation, Reexports, CheckoutInterface (kind import),
// and UIKit inside `#if canImport(UIKit)`.

import Foundation
@_implementationOnly import Reexports
import struct CheckoutInterface.CheckoutRequest

#if canImport(UIKit)
import UIKit
#endif

// import Analytics            <- in a line comment, must be ignored
/*
 import Analytics              <- in a block comment, must be ignored
 /* nested */ import Analytics <- still inside the block comment
*/

let notAnImport = "import Analytics"   // in a string literal, must be ignored
let multiline = """
    import Analytics
    """

/// Finds module imports in Objective-C and C-family files (FR-3, optional):
///
///     @import UIKit;                    → UIKit
///     @import Foundation.NSString;      → Foundation
///     #import <Networking/Networking.h> → Networking
///     #include <Analytics/Events.h>     → Analytics
///
/// `#import "Local.h"` and `#include <stdio.h>` name headers, not modules, so they're
/// skipped. Preprocessor directives are line-based, so this lexer works line by line,
/// after removing comments.
enum ObjectiveCImportLexer {
    static func imports(in source: String) -> [ImportStatement] {
        var imports: [ImportStatement] = []
        var conditionalDepth = 0
        var inBlockComment = false

        for (index, rawLine) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let code = removingComments(from: rawLine, inBlockComment: &inBlockComment)
            let trimmed = code.drop { $0 == " " || $0 == "\t" }

            if trimmed.hasPrefix("@import") {
                let module = trimmed.dropFirst("@import".count).drop { $0 == " " || $0 == "\t" }.prefix { $0.isModuleNameCharacter }
                if !module.isEmpty {
                    imports.append(ImportStatement(module: String(module), line: index + 1, isConditional: conditionalDepth > 0))
                }
            } else if trimmed.hasPrefix("#") {
                let directive = trimmed.dropFirst().drop { $0 == " " || $0 == "\t" }
                let name = directive.prefix { $0.isLetter || $0 == "_" }
                let argument = directive.dropFirst(name.count).drop { $0 == " " || $0 == "\t" }
                switch name {
                case "if", "ifdef", "ifndef":
                    conditionalDepth += 1
                case "endif":
                    conditionalDepth = max(0, conditionalDepth - 1)
                case "import", "include", "include_next":
                    // <Module/Header.h>: the framework (module) is the part before the slash.
                    if argument.hasPrefix("<"), let slash = argument.firstIndex(of: "/"),
                       let close = argument.firstIndex(of: ">"), slash < close
                    {
                        let module = argument[argument.index(after: argument.startIndex)..<slash]
                        if !module.isEmpty {
                            imports.append(ImportStatement(module: String(module), line: index + 1, isConditional: conditionalDepth > 0))
                        }
                    }
                default:
                    break
                }
            }
        }
        return imports
    }

    /// The line without `//` and `/* */` comments, skipping string and character
    /// literals so `"http://…"` or `"/*"` don't start a comment.
    private static func removingComments(from line: Substring, inBlockComment: inout Bool) -> String {
        var result = ""
        var index = line.startIndex
        var quote: Character?

        while index < line.endIndex {
            let character = line[index]
            let next = line.index(after: index) < line.endIndex ? line[line.index(after: index)] : nil

            if inBlockComment {
                if character == "*" && next == "/" {
                    inBlockComment = false
                    index = line.index(index, offsetBy: 2)
                } else {
                    index = line.index(after: index)
                }
                continue
            }
            if let open = quote {
                result.append(character)
                if character == "\\", next != nil {
                    result.append(next!)
                    index = line.index(index, offsetBy: 2)
                    continue
                }
                if character == open { quote = nil }
                index = line.index(after: index)
                continue
            }
            if character == "/" && next == "/" { break }
            if character == "/" && next == "*" {
                inBlockComment = true
                index = line.index(index, offsetBy: 2)
                continue
            }
            if character == "\"" || character == "'" { quote = character }
            result.append(character)
            index = line.index(after: index)
        }
        return result
    }
}

private extension Character {
    var isModuleNameCharacter: Bool {
        isLetter || isNumber || self == "_"
    }
}

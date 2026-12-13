import Foundation
import StrataCore

/// How Xcode names things: pure functions, testable without a project.
enum XcodeNaming {
    /// The Swift module a target builds, from its build settings.
    ///
    /// `PRODUCT_MODULE_NAME` if set literally; otherwise `PRODUCT_NAME`, which defaults to
    /// `$(TARGET_NAME)`. Xcode turns the result into a C99 identifier, so a target named
    /// "Search-Feature" is imported as `Search_Feature`.
    static func moduleName(targetName: String, settings: [String: String]) -> String {
        if let moduleName = settings["PRODUCT_MODULE_NAME"], !moduleName.contains("$(") {
            return c99Identifier(moduleName)
        }
        let productName = settings["PRODUCT_NAME"].flatMap { $0.contains("$(") ? nil : $0 } ?? targetName
        return c99Identifier(productName)
    }

    /// Like Xcode's `c99extidentifier`: anything that isn't a letter, digit or underscore
    /// becomes `_`, and a leading digit gets a `_` in front.
    static func c99Identifier(_ name: String) -> String {
        var identifier = String(name.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })
        if let first = identifier.first, first.isNumber {
            identifier = "_" + identifier
        }
        return identifier.isEmpty ? "_" : identifier
    }

    /// Module kind from a target's product type, e.g. `com.apple.product-type.framework`.
    static func kind(productType: String?) -> Module.Kind {
        guard let productType else { return .unknown }
        let type = productType.replacingOccurrences(of: "com.apple.product-type.", with: "")
        if type.hasPrefix("bundle.unit-test") || type.hasPrefix("bundle.ui-testing") || type.hasPrefix("bundle.ocunit-test") {
            return .test
        }
        if type.hasPrefix("framework") || type.hasPrefix("library") || type == "xcframework" || type == "bundle" {
            return .library
        }
        // Apps, extensions, tools and services: they run, nobody imports them.
        let executables = ["application", "app-extension", "extensionkit-extension", "watchkit", "tv-app-extension",
                           "tool", "xpc-service", "xcode-extension", "driver-extension", "system-extension"]
        if executables.contains(where: { type.hasPrefix($0) }) {
            return .executable
        }
        return .unknown
    }

    /// What a linked file is: `Networking.framework` → module "Networking". Plain libraries
    /// (`.tbd`, `.dylib`, `.a`) aren't modules, and CocoaPods' umbrella frameworks
    /// (`Pods_App.framework`) aren't either: CocoaPods projects are out of scope.
    static func linkedModuleName(fileName: String) -> String? {
        let parts = fileName.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, ["framework", "xcframework"].contains(parts.last!) else { return nil }
        let name = parts.dropLast().joined(separator: ".")
        if name.hasPrefix("Pods_") { return nil }
        return name
    }

    /// The package identity for a remote package URL: `…/Alamofire.git` → "alamofire".
    static func packageIdentity(repositoryURL: String) -> String {
        var name = repositoryURL.split(separator: "/").last.map(String.init) ?? repositoryURL
        if name.hasSuffix(".git") { name.removeLast(4) }
        return name.lowercased()
    }
}

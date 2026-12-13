import StrataCore
@testable import StrataXcode
import Testing

@Suite struct XcodeNamingTests {
    @Test func moduleNames() {
        #expect(XcodeNaming.moduleName(targetName: "SearchFeature", settings: [:]) == "SearchFeature")
        #expect(XcodeNaming.moduleName(targetName: "SearchFeature", settings: ["PRODUCT_NAME": "$(TARGET_NAME)"]) == "SearchFeature")
        #expect(XcodeNaming.moduleName(targetName: "Search", settings: ["PRODUCT_NAME": "SearchKit"]) == "SearchKit")
        #expect(XcodeNaming.moduleName(targetName: "Search", settings: ["PRODUCT_NAME": "SearchKit", "PRODUCT_MODULE_NAME": "Search"]) == "Search")
        // A build-setting expression we can't evaluate falls back to the target name.
        #expect(XcodeNaming.moduleName(targetName: "Search", settings: ["PRODUCT_NAME": "$(TARGET_NAME:c99extidentifier)"]) == "Search")
        #expect(XcodeNaming.moduleName(targetName: "Search-Feature", settings: [:]) == "Search_Feature")
    }

    @Test func c99Identifiers() {
        #expect(XcodeNaming.c99Identifier("My App") == "My_App")
        #expect(XcodeNaming.c99Identifier("3DViewer") == "_3DViewer")
        #expect(XcodeNaming.c99Identifier("Shop.Core") == "Shop_Core")
        #expect(XcodeNaming.c99Identifier("") == "_")
    }

    @Test(arguments: [
        ("com.apple.product-type.application", Module.Kind.executable),
        ("com.apple.product-type.app-extension", .executable),
        ("com.apple.product-type.app-extension.messages", .executable),
        ("com.apple.product-type.extensionkit-extension", .executable),
        ("com.apple.product-type.application.watchapp2", .executable),
        ("com.apple.product-type.tool", .executable),
        ("com.apple.product-type.framework", .library),
        ("com.apple.product-type.framework.static", .library),
        ("com.apple.product-type.library.static", .library),
        ("com.apple.product-type.library.dynamic", .library),
        ("com.apple.product-type.bundle", .library),
        ("com.apple.product-type.bundle.unit-test", .test),
        ("com.apple.product-type.bundle.ui-testing", .test),
        ("com.apple.product-type.metal-library", .unknown),
    ])
    func kinds(productType: String, kind: Module.Kind) {
        #expect(XcodeNaming.kind(productType: productType) == kind)
    }

    @Test func linkedFiles() {
        #expect(XcodeNaming.linkedModuleName(fileName: "Networking.framework") == "Networking")
        #expect(XcodeNaming.linkedModuleName(fileName: "Vendor.xcframework") == "Vendor")
        #expect(XcodeNaming.linkedModuleName(fileName: "libz.tbd") == nil)
        #expect(XcodeNaming.linkedModuleName(fileName: "libSQLite.a") == nil)
        #expect(XcodeNaming.linkedModuleName(fileName: "Pods_ShopApp.framework") == nil)
    }

    @Test func packageIdentities() {
        #expect(XcodeNaming.packageIdentity(repositoryURL: "https://github.com/Alamofire/Alamofire.git") == "alamofire")
        #expect(XcodeNaming.packageIdentity(repositoryURL: "git@github.com:apple/swift-collections") == "swift-collections")
    }
}

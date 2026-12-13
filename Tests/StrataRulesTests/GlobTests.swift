import StrataRules
import Testing

@Suite struct GlobTests {
    @Test func moduleNames() {
        #expect(Glob("*Feature").matches("SearchFeature"))
        #expect(Glob("*Feature").matches("Feature"))
        #expect(!Glob("*Feature").matches("SearchFeatureTests"))
        #expect(Glob("*Feature*").matches("SearchFeatureTests"))
        #expect(Glob("Domain*").matches("DomainModels"))
        #expect(Glob("Core?").matches("Core2"))
        #expect(!Glob("Core?").matches("Core"))
        #expect(Glob("Networking").matches("Networking"))
        #expect(!Glob("networking").matches("Networking"), "case-sensitive")
        #expect(Glob("*").matches(""))
        #expect(!Glob("").matches("A"))
        #expect(Glob("*a*b*c*").matches("xxaxxbxxcxx"))
        #expect(!Glob("*a*b*c*").matches("xxcxxbxxaxx"))
    }

    @Test func paths() {
        #expect(Glob("Packages/*/Sources").matchesPath("Packages/Core/Sources"))
        #expect(!Glob("Packages/*/Sources").matchesPath("Packages/A/B/Sources"), "* stays within one directory")
        #expect(Glob("Packages/**/Sources").matchesPath("Packages/A/B/Sources"))
        #expect(Glob("Packages/**/Sources").matchesPath("Packages/Sources"), "**/ also matches zero directories")
        #expect(Glob("Packages/Data/**").matchesPath("Packages/Data/Sources/Networking"))
        #expect(!Glob("Packages/Data/**").matchesPath("Packages/DataKit/Sources"))
        #expect(Glob("**/Sources/*Feature").matchesPath("App/Sources/SearchFeature"))
        #expect(Glob("**/Sources/*Feature").matchesPath("Sources/SearchFeature"))
        #expect(!Glob("Sources/?").matchesPath("Sources//"))
    }

    @Test func literalDetection() {
        #expect(Glob("Networking").isLiteral)
        #expect(!Glob("*Feature").isLiteral)
    }
}

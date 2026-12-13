#if os(macOS)
import Foundation
import StrataTestSupport
import Testing

@Suite struct XcodeCheckTests {
    @Test(arguments: ["xcode-app", "xcode-app-xcproj"])
    func xcodeProjectsAreChecked(fixture: String) throws {
        let result = try CLI.run("check", Fixtures.url(fixture).path)
        #expect(result.status == 1)
        #expect(result.stdout.contains("""
          ProfileFeature → Networking
            'ProfileFeature' imports 'Networking' but doesn't declare it as a dependency.
            ProfileFeature/ProfileView.swift:1
        """))
        #expect(result.stdout.hasSuffix("✗ 1 error in 6 modules (16 dependencies).\n"))
    }

    @Test func layersWorkOnXcodeTargets() throws {
        let config = try temporaryFile("""
        groups:
          app: { kinds: [executable] }
          features: ["*Feature"]
          data: Networking
        layers: [app, features, data]
        rules:
          - id: features-isolated
            from: features
            deny: features
        """)
        let result = try CLI.run("check", Fixtures.url("xcode-app").path, "--config", config.path)
        #expect(result.status == 1)
        #expect(result.stdout.contains("""
          ProfileFeature → SearchFeature
            'features' must not depend on 'features'.
            ProfileFeature/ProfileView.swift:2
        """))
        #expect(!result.stdout.contains("layers ·"), "app → features → data holds")
    }

    @Test func initRecognizesXcodeTargets() throws {
        let result = try CLI.run("init", "--stdout", Fixtures.url("xcode-app").path)
        #expect(result.stdout.contains("  app: [\"*App\", \"ShopWidget\"]"))
        #expect(result.stdout.contains("  features: [\"*Feature\"]"))
        #expect(result.stdout.contains("  data: [\"*Networking\"]"))
    }
}
#endif

#!/usr/bin/env python3
"""Generates the Xcode fixture projects (project.pbxproj files and their sources).

Run from the repository root:  python3 Tests/Fixtures/generate_xcode_fixtures.py

Output is deterministic (object IDs are hashes of names), so regenerating changes nothing
unless this script changes. Every generated project is checked with `xcodebuild -list`.
"""
import hashlib
import os
import re

FIXTURES = os.path.dirname(os.path.abspath(__file__))


# MARK: - pbxproj writer

class Project:
    """A project.pbxproj: a flat table of objects that refer to each other by ID."""

    def __init__(self, name):
        self.name = name
        self.objects = {}

    def add(self, isa, key, **fields):
        object_id = hashlib.md5(f"{self.name}/{isa}/{key}".encode()).hexdigest()[:24].upper()
        assert object_id not in self.objects, f"duplicate object {isa} {key}"
        self.objects[object_id] = dict(isa=isa, **fields)
        return object_id

    def render(self, root):
        lines = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {", "\t};", "\tobjectVersion = 77;", "\tobjects = {", ""]
        for isa in sorted({o["isa"] for o in self.objects.values()}):
            lines.append(f"/* Begin {isa} section */")
            for object_id in sorted(i for i, o in self.objects.items() if o["isa"] == isa):
                lines.append(f"\t\t{object_id} = {value(self.objects[object_id], 2)};")
            lines += [f"/* End {isa} section */", ""]
        lines += ["\t};", f"\trootObject = {root};", "}", ""]
        return "\n".join(lines)


def value(v, depth):
    """Old-style plist syntax, the way Xcode writes it."""
    indent = "\t" * depth
    if isinstance(v, dict):
        keys = (["isa"] if "isa" in v else []) + sorted(k for k in v if k != "isa")
        body = "".join(f"{indent}\t{k} = {value(v[k], depth + 1)};\n" for k in keys)
        return "{\n" + body + indent + "}"
    if isinstance(v, list):
        return "(\n" + "".join(f"{indent}\t{value(x, depth + 1)},\n" for x in v) + indent + ")"
    s = str(v)
    return s if re.fullmatch(r"[A-Za-z0-9_$/:.\-]+", s) else '"' + s.replace('"', '\\"') + '"'


def configurations(p, key, settings):
    configs = [p.add("XCBuildConfiguration", f"{key}/{n}", name=n, buildSettings=settings) for n in ("Debug", "Release")]
    return p.add("XCConfigurationList", key, buildConfigurations=configs, defaultConfigurationIsVisible=0, defaultConfigurationName="Release")


def finish(p, targets, main_children, products, packages=(), project_references=()):
    products_group = p.add("PBXGroup", "Products", children=products, name="Products", sourceTree="<group>")
    main = p.add("PBXGroup", "main", children=main_children + [products_group], sourceTree="<group>")
    fields = dict(
        attributes={"BuildIndependentTargetsInParallel": 1, "LastSwiftUpdateCheck": 1600, "LastUpgradeCheck": 1600},
        buildConfigurationList=configurations(p, "project", {"SDKROOT": "iphoneos", "IPHONEOS_DEPLOYMENT_TARGET": "17.0"}),
        developmentRegion="en", hasScannedForEncodings=0, knownRegions=["en", "Base"], mainGroup=main,
        minimizedProjectReferenceProxies=1, preferredProjectObjectVersion=77, productRefGroup=products_group,
        projectDirPath="", projectRoot="", targets=targets,
    )
    if packages:
        fields["packageReferences"] = list(packages)
    if project_references:
        fields["projectReferences"] = list(project_references)
    return p.add("PBXProject", "project", **fields)


PRODUCT_TYPES = {
    "app": ("com.apple.product-type.application", "wrapper.application", "app"),
    "framework": ("com.apple.product-type.framework", "wrapper.framework", "framework"),
    "extension": ("com.apple.product-type.app-extension", "wrapper.app-extension", "appex"),
    "tests": ("com.apple.product-type.bundle.unit-test", "wrapper.cfbundle", "xctest"),
}


def target(p, name, kind, sources=(), frameworks=(), dependencies=(), package_products=(), synchronized=(), settings=None):
    """A native target. `sources` are file reference IDs; `frameworks` file or product IDs."""
    product_type, file_type, extension = PRODUCT_TYPES[kind]
    product = p.add("PBXFileReference", f"product/{name}", explicitFileType=file_type, includeInIndex=0,
                    path=f"{name}.{extension}", sourceTree="BUILT_PRODUCTS_DIR")
    source_files = [p.add("PBXBuildFile", f"{name}/source/{s}", fileRef=s) for s in sources]
    linked = [p.add("PBXBuildFile", f"{name}/link/{f}", **{("productRef" if f.startswith("product:") else "fileRef"): f.removeprefix("product:")})
              for f in frameworks]
    phases = [
        p.add("PBXSourcesBuildPhase", f"{name}/sources", buildActionMask=2147483647, files=source_files, runOnlyForDeploymentPostprocessing=0),
        p.add("PBXFrameworksBuildPhase", f"{name}/frameworks", buildActionMask=2147483647, files=linked, runOnlyForDeploymentPostprocessing=0),
    ]
    base = {"PRODUCT_NAME": "$(TARGET_NAME)", "PRODUCT_BUNDLE_IDENTIFIER": f"com.example.{name}", "SWIFT_VERSION": "5.0",
            "GENERATE_INFOPLIST_FILE": "YES"}
    fields = dict(buildConfigurationList=configurations(p, f"target/{name}", {**base, **(settings or {})}), buildPhases=phases,
                  buildRules=[], dependencies=list(dependencies), name=name, productName=name, productReference=product,
                  productType=product_type)
    if package_products:
        fields["packageProductDependencies"] = list(package_products)
    if synchronized:
        fields["fileSystemSynchronizedGroups"] = list(synchronized)
    target_id = p.add("PBXNativeTarget", name, **fields)
    return target_id, product


def depend(p, project_id, on_target, on_name, key):
    """A dependency on a target in the same project. `key` keeps object IDs unique."""
    proxy = p.add("PBXContainerItemProxy", f"proxy/{key}", containerPortal=project_id, proxyType=1,
                  remoteGlobalIDString=on_target, remoteInfo=on_name)
    return p.add("PBXTargetDependency", f"dependency/{key}", target=on_target, targetProxy=proxy)


def swift_group(p, directory, files):
    refs = {f: p.add("PBXFileReference", f"{directory}/{f}", lastKnownFileType="sourcecode.swift", path=f, sourceTree="<group>") for f in files}
    group = p.add("PBXGroup", directory, children=list(refs.values()), path=directory, sourceTree="<group>")
    return group, refs


def write(fixture, project_path, p, root, sources):
    base = os.path.join(FIXTURES, fixture)
    for path, text in sources.items():
        os.makedirs(os.path.dirname(os.path.join(base, path)), exist_ok=True)
        with open(os.path.join(base, path), "w") as f:
            f.write(text)
    os.makedirs(os.path.join(base, project_path), exist_ok=True)
    with open(os.path.join(base, project_path, "project.pbxproj"), "w") as f:
        f.write(p.render(root))


# MARK: - xcode-app: a pure Xcode app

def xcode_app():
    p = Project("ShopApp")

    app_group, app_files = swift_group(p, "ShopApp", ["ShopApp.swift", "ContentView.swift"])
    search_group, search_files = swift_group(p, "SearchFeature", ["SearchView.swift"])
    networking_group, networking_files = swift_group(p, "Networking", ["APIClient.swift"])
    widget_group, widget_files = swift_group(p, "ShopWidget", ["ShopWidget.swift"])
    tests_group, tests_files = swift_group(p, "ShopAppTests", ["ShopAppTests.swift"])
    uikit = p.add("PBXFileReference", "UIKit", lastKnownFileType="wrapper.framework", name="UIKit.framework",
                  path="System/Library/Frameworks/UIKit.framework", sourceTree="SDKROOT")
    frameworks_group = p.add("PBXGroup", "Frameworks", children=[uikit], name="Frameworks", sourceTree="<group>")

    alamofire = p.add("XCRemoteSwiftPackageReference", "Alamofire", repositoryURL="https://github.com/Alamofire/Alamofire.git",
                      requirement={"kind": "upToNextMajorVersion", "minimumVersion": "5.9.0"})
    alamofire_product = p.add("XCSwiftPackageProductDependency", "Alamofire", package=alamofire, productName="Alamofire")

    networking, networking_product = target(p, "Networking", "framework", sources=networking_files.values(),
                                            frameworks=[f"product:{alamofire_product}"], package_products=[alamofire_product])
    search, search_product = target(p, "SearchFeature", "framework", sources=search_files.values(),
                                     frameworks=[networking_product], dependencies=["NETWORKING_DEP"])

    # ProfileFeature uses an Xcode 16 synchronized folder. Legacy.swift is excluded from it.
    profile_exceptions_key = "ProfileFeature/exceptions"
    profile_folder = p.add("PBXFileSystemSynchronizedRootGroup", "ProfileFeature", exceptions=["PROFILE_EXCEPTIONS"],
                           path="ProfileFeature", sourceTree="<group>")
    profile, profile_product = target(p, "ProfileFeature", "framework", frameworks=[search_product],
                                      dependencies=["SEARCH_DEP_FROM_PROFILE"], synchronized=[profile_folder])
    exceptions = p.add("PBXFileSystemSynchronizedBuildFileExceptionSet", profile_exceptions_key,
                       membershipExceptions=["Legacy.swift"], target=profile)
    p.objects[profile_folder]["exceptions"] = [exceptions]

    widget, widget_product = target(p, "ShopWidget", "extension", sources=widget_files.values())
    app, app_product = target(p, "ShopApp", "app", sources=app_files.values(), frameworks=[search_product, profile_product, uikit],
                              dependencies=["SEARCH_DEP", "PROFILE_DEP", "WIDGET_DEP"])
    tests, tests_product = target(p, "ShopAppTests", "tests", sources=tests_files.values(), dependencies=["APP_DEP"],
                                  settings={"TEST_HOST": "$(BUILT_PRODUCTS_DIR)/ShopApp.app/ShopApp", "BUNDLE_LOADER": "$(TEST_HOST)"})

    root = finish(p, [app, search, profile, networking, widget, tests],
                  [app_group, search_group, profile_folder, networking_group, widget_group, tests_group, frameworks_group],
                  [app_product, search_product, profile_product, networking_product, widget_product, tests_product],
                  packages=[alamofire])
    # Now that the project exists, replace the placeholders with dependencies that point into it.
    wire = {
        (search, "NETWORKING_DEP"): (networking, "Networking"),
        (profile, "SEARCH_DEP_FROM_PROFILE"): (search, "SearchFeature"),
        (app, "SEARCH_DEP"): (search, "SearchFeature"),
        (app, "PROFILE_DEP"): (profile, "ProfileFeature"),
        (app, "WIDGET_DEP"): (widget, "ShopWidget"),
        (tests, "APP_DEP"): (app, "ShopApp"),
    }
    for (owner, placeholder), (on, name) in wire.items():
        dependency = depend(p, root, on, name, key=f"{p.objects[owner]['name']}->{name}")
        deps = p.objects[owner]["dependencies"]
        deps[deps.index(placeholder)] = dependency

    write("xcode-app", "ShopApp.xcodeproj", p, root, {
        "ShopApp/ShopApp.swift": "import SwiftUI\n\n@main\nstruct ShopApp: App {\n    var body: some Scene {\n        WindowGroup { ContentView() }\n    }\n}\n",
        "ShopApp/ContentView.swift": "import ProfileFeature\nimport SearchFeature\nimport SwiftUI\n\nstruct ContentView: View {\n    var body: some View {\n        TabView {\n            SearchView()\n            ProfileView()\n        }\n    }\n}\n",
        "SearchFeature/SearchView.swift": "import Networking\nimport SwiftUI\n\npublic struct SearchView: View {\n    public init() {}\n    public var body: some View { Text(APIClient.baseURL) }\n}\n",
        "ProfileFeature/ProfileView.swift": "import Networking  // implicit: ProfileFeature doesn't declare Networking\nimport SearchFeature\nimport SwiftUI\n\npublic struct ProfileView: View {\n    public init() {}\n    public var body: some View { Text(APIClient.baseURL) }\n}\n",
        "ProfileFeature/Legacy.swift": "// Excluded from the ProfileFeature target by a membership exception.\nimport LegacyKit\n",
        "Networking/APIClient.swift": "import Alamofire\nimport Foundation\n\npublic enum APIClient {\n    public static let baseURL = \"https://example.com\"\n}\n",
        "ShopWidget/ShopWidget.swift": "import SwiftUI\nimport WidgetKit\n\nstruct ShopWidget {}\n",
        "ShopAppTests/ShopAppTests.swift": "@testable import ShopApp\nimport XCTest\n\nfinal class ShopAppTests: XCTestCase {}\n",
    })


# MARK: - mixed-xcode-spm: an app that uses a local package

def mixed():
    p = Project("MixedApp")
    app_folder = p.add("PBXFileSystemSynchronizedRootGroup", "MixedApp", path="MixedApp", sourceTree="<group>")
    tests_folder = p.add("PBXFileSystemSynchronizedRootGroup", "MixedAppTests", path="MixedAppTests", sourceTree="<group>")
    core = p.add("XCLocalSwiftPackageReference", "Core", relativePath="Packages/Core")
    corekit = p.add("XCSwiftPackageProductDependency", "CoreKit", package=core, productName="CoreKit")

    app, app_product = target(p, "MixedApp", "app", frameworks=[f"product:{corekit}"], package_products=[corekit], synchronized=[app_folder])
    tests, tests_product = target(p, "MixedAppTests", "tests", dependencies=["APP_DEP"], synchronized=[tests_folder],
                                  settings={"TEST_HOST": "$(BUILT_PRODUCTS_DIR)/MixedApp.app/MixedApp", "BUNDLE_LOADER": "$(TEST_HOST)"})
    root = finish(p, [app, tests], [app_folder, tests_folder], [app_product, tests_product], packages=[core])
    dependency = depend(p, root, app, "MixedApp", key="MixedAppTests->MixedApp")
    p.objects[tests]["dependencies"] = [dependency]

    write("mixed-xcode-spm", "MixedApp.xcodeproj", p, root, {
        "MixedApp/MixedApp.swift": "import Domain\nimport Networking\nimport SwiftUI\n\n@main\nstruct MixedApp: App {\n    var body: some Scene {\n        WindowGroup { Text(User().id) }\n    }\n}\n",
        "MixedAppTests/MixedAppTests.swift": "import Domain  // implicit: the test target only declares MixedApp\n@testable import MixedApp\nimport XCTest\n\nfinal class MixedAppTests: XCTestCase {}\n",
        "Packages/Core/Package.swift": """// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "Domain", targets: ["Domain"]),
        // Two modules in one product: the app depends on CoreKit and imports both.
        .library(name: "CoreKit", targets: ["Domain", "Networking"]),
    ],
    targets: [
        .target(name: "Domain"),
        .target(name: "Networking", dependencies: ["Domain"]),
    ]
)
""",
        "Packages/Core/Sources/Domain/User.swift": "public struct User {\n    public let id = \"1\"\n    public init() {}\n}\n",
        "Packages/Core/Sources/Networking/Client.swift": "import Domain\n\npublic enum Client {\n    public static func user() -> User { User() }\n}\n",
    })


# MARK: - xcode-multi-project: one project per module, in a workspace (Tuist's layout)

def multi_project():
    # Core/Core.xcodeproj
    core = Project("Core")
    core_group, core_files = swift_group(core, "Sources", ["Core.swift"])
    core_target, core_product = target(core, "Core", "framework", sources=core_files.values())
    core_root = finish(core, [core_target], [core_group], [core_product])
    write("xcode-multi-project", "Core/Core.xcodeproj", core, core_root, {"Core/Sources/Core.swift": "import Foundation\n\npublic enum Core {}\n"})

    def cross_reference(p, other_name, other_path, other_target, other_product, product_file):
        """A reference into another project: its file, a dependency proxy, and a product proxy."""
        project_file = p.add("PBXFileReference", f"project/{other_name}", lastKnownFileType="wrapper.pb-project",
                             name=f"{other_name}.xcodeproj", path=other_path, sourceTree="<group>")
        dependency_proxy = p.add("PBXContainerItemProxy", f"proxy/target/{other_name}", containerPortal=project_file, proxyType=1,
                                 remoteGlobalIDString=other_target, remoteInfo=other_name)
        dependency = p.add("PBXTargetDependency", f"dependency/{other_name}", name=other_name, targetProxy=dependency_proxy)
        product_proxy = p.add("PBXContainerItemProxy", f"proxy/product/{other_name}", containerPortal=project_file, proxyType=2,
                              remoteGlobalIDString=other_product, remoteInfo=other_name)
        reference = p.add("PBXReferenceProxy", f"reference/{other_name}", fileType="wrapper.framework", path=product_file,
                          remoteRef=product_proxy, sourceTree="BUILT_PRODUCTS_DIR")
        products = p.add("PBXGroup", f"products/{other_name}", children=[reference], name="Products", sourceTree="<group>")
        return project_file, dependency, reference, {"ProductGroup": products, "ProjectRef": project_file}

    # Features/Features.xcodeproj: FeedFeature depends on Core in the Core project.
    features = Project("Features")
    feed_group, feed_files = swift_group(features, "Sources", ["Feed.swift"])
    core_file, core_dependency, core_reference, core_project_ref = cross_reference(
        features, "Core", "../Core/Core.xcodeproj", core_target, core_product, "Core.framework")
    feed_target, feed_product = target(features, "FeedFeature", "framework", sources=feed_files.values(),
                                       frameworks=[core_reference], dependencies=[core_dependency])
    features_root = finish(features, [feed_target], [feed_group, core_file], [feed_product], project_references=[core_project_ref])
    write("xcode-multi-project", "Features/Features.xcodeproj", features, features_root,
          {"Features/Sources/Feed.swift": "import Core\n\npublic enum Feed {}\n"})

    # App/App.xcodeproj: App depends on FeedFeature in the Features project.
    app = Project("App")
    app_group, app_files = swift_group(app, "Sources", ["App.swift"])
    feed_file, feed_dependency, feed_reference, feed_project_ref = cross_reference(
        app, "FeedFeature", "../Features/Features.xcodeproj", feed_target, feed_product, "FeedFeature.framework")
    app_target, app_product = target(app, "App", "app", sources=app_files.values(), frameworks=[feed_reference], dependencies=[feed_dependency])
    app_root = finish(app, [app_target], [app_group, feed_file], [app_product], project_references=[feed_project_ref])
    write("xcode-multi-project", "App/App.xcodeproj", app, app_root, {
        "App/Sources/App.swift": "import Core  // implicit: App only declares FeedFeature\nimport FeedFeature\nimport SwiftUI\n\n@main\nstruct ShopApp: App {\n    var body: some Scene { WindowGroup { Text(\"Feed\") } }\n}\n",
        "Shop.xcworkspace/contents.xcworkspacedata": """<?xml version="1.0" encoding="UTF-8"?>
<Workspace
   version = "1.0">
   <FileRef
      location = "group:App/App.xcodeproj">
   </FileRef>
   <FileRef
      location = "group:Features/Features.xcodeproj">
   </FileRef>
   <FileRef
      location = "group:Core/Core.xcodeproj">
   </FileRef>
</Workspace>
""",
    })


if __name__ == "__main__":
    xcode_app()
    mixed()
    multi_project()
    print("Generated xcode-app, mixed-xcode-spm, xcode-multi-project.")

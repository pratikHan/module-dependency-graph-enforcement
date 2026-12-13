/// Modules that ship with the OS SDKs or the Swift toolchain (FR-5).
///
/// Imports of these become `.system` modules instead of `.unknown` ones. The list covers
/// the commonly used frameworks; anything missing simply stays `.unknown`.
public enum SystemModules {
    public static func contains(_ name: String) -> Bool {
        names.contains(name)
    }

    public static let names: Set<String> = [
        // Swift toolchain
        "Swift", "_Concurrency", "_StringProcessing", "RegexBuilder", "Distributed", "Observation",
        "Synchronization", "Cxx", "CxxStdlib", "Dispatch", "XCTest", "Testing",
        "Foundation", "FoundationEssentials", "FoundationInternationalization", "FoundationNetworking", "FoundationXML",
        // C libraries
        "Darwin", "Glibc", "Musl", "WinSDK", "ObjectiveC", "os", "OSLog", "simd",
        // App frameworks
        "UIKit", "AppKit", "SwiftUI", "WatchKit", "CarPlay", "Combine", "SwiftData", "CoreData", "CloudKit",
        "WidgetKit", "ActivityKit", "AppIntents", "Intents", "IntentsUI", "TipKit", "Charts",
        "UserNotifications", "UserNotificationsUI", "BackgroundTasks", "StoreKit", "StoreKitTest",
        "AuthenticationServices", "LocalAuthentication", "Security", "CryptoKit", "CommonCrypto",
        "Network", "NetworkExtension", "SystemConfiguration", "MultipeerConnectivity", "WatchConnectivity",
        "SafariServices", "WebKit", "JavaScriptCore", "LinkPresentation", "QuickLook", "QuickLookThumbnailing", "PDFKit",
        "MessageUI", "Messages", "Contacts", "ContactsUI", "EventKit", "EventKitUI", "CallKit", "PushKit",
        "Photos", "PhotosUI", "MapKit", "CoreLocation", "CoreLocationUI", "HealthKit", "HomeKit", "PassKit",
        "UniformTypeIdentifiers", "MobileCoreServices", "CoreServices", "CoreTransferable", "FileProvider",
        "DeviceCheck", "AppTrackingTransparency", "AdSupport", "AdServices", "Social", "Accounts",
        // Core frameworks
        "CoreFoundation", "CoreGraphics", "CoreImage", "CoreText", "CoreVideo", "CoreMedia", "CoreAudio",
        "CoreAudioKit", "CoreAnimation", "QuartzCore", "CoreMotion", "CoreBluetooth", "CoreNFC", "CoreHaptics",
        "CoreML", "CoreSpotlight", "CoreTelephony", "ImageIO", "Accelerate",
        // Media, graphics, games, ML
        "AVFoundation", "AVKit", "AVRouting", "AudioToolbox", "MediaPlayer", "MusicKit", "ShazamKit", "ReplayKit",
        "Metal", "MetalKit", "MetalPerformanceShaders", "GLKit", "OpenGLES", "SpriteKit", "SceneKit",
        "RealityKit", "ARKit", "GameKit", "GameplayKit", "GameController",
        "Vision", "VisionKit", "NaturalLanguage", "Speech", "Translation", "SensitiveContentAnalysis",
        "ExternalAccessory",
    ]
}

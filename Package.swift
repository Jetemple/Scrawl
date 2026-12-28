// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Scrawl",
    platforms: [
        .macOS(.v14),
        .iOS("18.0"),
    ],
    products: [
        .executable(name: "ScrawlApp", targets: ["ScrawlApp"]),
        .library(name: "AppUI", targets: ["AppUI"]),
        .library(name: "HotkeyEngine", targets: ["HotkeyEngine"]),
        .library(name: "AudioCapture", targets: ["AudioCapture"]),
        .library(name: "TranscriptionCore", targets: ["TranscriptionCore"]),
        .library(name: "ParakeetProvider", targets: ["ParakeetProvider"]),
        .library(name: "WhisperCppProvider", targets: ["WhisperCppProvider"]),
        .library(name: "TextOutput", targets: ["TextOutput"]),
        .library(name: "DictionaryStore", targets: ["DictionaryStore"]),
        .library(name: "TranscriptHistoryStore", targets: ["TranscriptHistoryStore"]),
        .library(name: "SettingsStore", targets: ["SettingsStore"]),
        .library(name: "Permissions", targets: ["Permissions"]),
        .library(name: "RecordingOverlay", targets: ["RecordingOverlay"]),
        .library(name: "DictationBridge", targets: ["DictationBridge"]),
        .library(name: "SpeechBench", targets: ["SpeechBench"]),
        .library(name: "WritingStyle", targets: ["WritingStyle"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            revision: "7e73ea3099706a21cf06e478c4440d1e9cdd0830" // v0.18.8
        ),
    ],
    targets: [
        .executableTarget(
            name: "ScrawlApp",
            dependencies: [
                "AppUI",
            ],
            linkerSettings: [
                // Embed the app Info.plist into the executable so `Bundle.main` reports the
                // real version even when launched as a bare binary via `swift run`/`make run`
                // (no .app bundle). Installed bundles still read their own Contents/Info.plist,
                // which takes precedence. Single source of truth: Config/ScrawlApp-Info.plist.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Config/ScrawlApp-Info.plist",
                ]),
            ]
        ),
        .target(
            name: "AppUI",
            dependencies: [
                "AudioCapture",
                "DictionaryStore",
                "HotkeyEngine",
                "Permissions",
                "RecordingOverlay",
                "SettingsStore",
                "TextOutput",
                "TranscriptHistoryStore",
                "TranscriptionCore",
                "ParakeetProvider",
                "WhisperCppProvider",
                "WritingStyle",
            ],
            resources: [
                .copy("Resources/AboutAppIcon.png"),
            ]
        ),
        .target(name: "HotkeyEngine"),
        .target(name: "AudioCapture"),
        .target(name: "TranscriptionCore"),
        .target(
            name: "ParakeetProvider",
            dependencies: [
                "TranscriptionCore",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ]
        ),
        .target(
            name: "WhisperCppProvider",
            dependencies: [
                "TranscriptionCore",
            ]
        ),
        .target(name: "TextOutput"),
        .target(name: "DictionaryStore"),
        .target(name: "TranscriptHistoryStore"),
        .target(name: "SettingsStore", dependencies: ["WritingStyle"]),
        .target(name: "Permissions"),
        .target(name: "RecordingOverlay"),
        .target(name: "DictationBridge"),
        .target(name: "SpeechBench"),
        .target(name: "WritingStyle"),
        .testTarget(
            name: "AppUITests",
            dependencies: [
                "AppUI",
                "DictionaryStore",
                "Permissions",
                "TranscriptHistoryStore",
                "SettingsStore",
                "WritingStyle",
            ]
        ),
        .testTarget(
            name: "HotkeyEngineTests",
            dependencies: [
                "HotkeyEngine",
            ]
        ),
        .testTarget(
            name: "AudioCaptureTests",
            dependencies: [
                "AudioCapture",
            ]
        ),
        .testTarget(
            name: "DictationBenchmarkTests",
            dependencies: [
                "AppUI",
                "AudioCapture",
                "ParakeetProvider",
                "TranscriptionCore",
            ]
        ),
        .testTarget(
            name: "DictionaryStoreTests",
            dependencies: [
                "DictionaryStore",
            ]
        ),
        .testTarget(
            name: "TranscriptHistoryStoreTests",
            dependencies: [
                "TranscriptHistoryStore",
            ]
        ),
        .testTarget(
            name: "SettingsStoreTests",
            dependencies: [
                "SettingsStore",
                "WritingStyle",
            ]
        ),
        .testTarget(
            name: "WhisperCppProviderTests",
            dependencies: [
                "WhisperCppProvider",
            ]
        ),
        .testTarget(
            name: "ParakeetProviderTests",
            dependencies: [
                "ParakeetProvider",
            ],
            resources: [
                .copy("Fixtures/clip5.wav"),
                .copy("Fixtures/silence1.wav"),
            ]
        ),
        .testTarget(
            name: "RoutingTranscriptionProviderTests",
            dependencies: [
                "ParakeetProvider",
                "TranscriptionCore",
            ]
        ),
        .testTarget(
            name: "TextOutputTests",
            dependencies: [
                "TextOutput",
            ]
        ),
        .testTarget(
            name: "RecordingOverlayTests",
            dependencies: [
                "RecordingOverlay",
            ]
        ),
        .testTarget(
            name: "DictationBridgeTests",
            dependencies: [
                "DictationBridge",
            ]
        ),
        .testTarget(
            name: "SpeechBenchTests",
            dependencies: [
                "SpeechBench",
            ]
        ),
        .testTarget(
            name: "WritingStyleTests",
            dependencies: [
                "WritingStyle",
            ]
        ),
    ]
)

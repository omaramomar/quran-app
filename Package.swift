// swift-tools-version:6.0
import PackageDescription

let coreSources = [
    "ArabicNumerals.swift",
    "AyahWordMap.swift",
    "DownloadManifest.swift",
    "DownloadState.swift",
    "History.swift",
    "Models.swift",
    "MushafOrthography.swift",
    "MushafPagination.swift",
    "QuranBundleLoader.swift",
    "QuranDataSource.swift",
    "Settings.swift",
    "SurahSearch.swift",
    "PodcastCatalog.swift",
    "Tajweed.swift",
    "TimeFormat.swift",
    "TimingLookup.swift",
    "Validation.swift",
]

let package = Package(
    name: "QuranCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        .library(name: "QuranCore", targets: ["QuranCore"]),
    ],
    targets: [
        // Pure data layer. The UI that used to share this folder now lives in
        // Sources/<domain>/ and builds into the app target.
        .target(
            name: "QuranCore",
            path: "Sources/Shared",
            sources: coreSources
        ),
        .testTarget(name: "QuranCoreTests", dependencies: ["QuranCore"]),
    ]
)

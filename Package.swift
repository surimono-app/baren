// swift-tools-version: 5.9
import PackageDescription

// Browser-hosted layout reads the embedded TFMs. Keep display assets in a
// separate native bundle; browser rendering uses the same files in JavaScript.
let htmlAssets = ["BarenPSNFSSMath-License.txt", "BarenDvipsDisplay.json", "BarenDvips-License.txt", "BarenPSNFSSCompanionDisplay.json", "BarenPSNFSSCompanion-License.txt", "BarenPSNFSSCourierDisplay.json", "BarenPSNFSSCourier-License.txt", "BarenPSNFSSHelveticaDisplay.json", "BarenPSNFSSHelvetica-License.txt", "BarenTXRing.json", "BarenFACircleRegular.json", "BarenFACircleSolid.json", "BarenPSNFSSPalatinoDisplay.json", "BarenPSNFSSPalatino-License.txt", "EC-Original.zip", "BarenBBMDisplay.json", "BarenBBM-License.txt", "BarenECDisplay.json", "BarenJPMincho.woff2", "BarenJPGothic.woff2", "HaranoAji-OFL.txt", "cm-display.json", "BarenPSNFSSTimesDisplay.json", "BarenPSNFSSTimes-License.txt", "BarenLatinModernDisplay.json", "BarenLatinModern-License.txt", "BarenCompanionDisplay.json", "EC-Fonts-License.txt", "AMS-Fonts-OFL.txt", "CMU-Fonts-OFL.txt", "cmunrm.otf", "cmunbx.ttf", "cmunsl.ttf", "page.html", "render.js"]
let mathMetrics = ["zptmcm7t", "zptmcm7m", "zptmcm7y", "zptmcm7v",
                   "cmr10", "cmr7", "cmr5", "cmmi10", "cmmi7", "cmmi5", "cmsy10", "cmsy7", "cmsy5", "cmex10", "cmex7", "cmex8", "cmex9", "cmmi6", "cmmi8", "cmmi9", "cmmi12", "cmsy6", "cmsy8", "cmsy9", "msam5", "msam7", "msam10", "bbm5", "bbm6", "bbm7", "bbm8", "bbm9", "bbm10", "bbm12", "bbm17", "msbm5", "msbm7", "msbm10", "eufm5", "eufm7", "eufm10", "eufb5", "eufb7", "eufb10", "cmmib5", "cmmib6", "cmmib7", "cmmib8", "cmmib9", "cmmib10", "cmbsy5", "cmbsy6", "cmbsy7", "cmbsy8", "cmbsy9", "cmbsy10"].map { $0 + ".tfm" }
let textMetrics = ["pcrb8c.tfm", "pcrbo8c.tfm", "pcrr8c.tfm", "pcrro8c.tfm", "ptmb8c.tfm", "ptmbi8c.tfm", "ptmbo8c.tfm", "ptmr8c.tfm", "ptmri8c.tfm", "ptmro8c.tfm", "phvb7t.tfm", "phvb8t.tfm", "phvbc7t.tfm", "phvbc8t.tfm", "phvbo7t.tfm", "phvbo8t.tfm", "phvr7t.tfm", "phvr8t.tfm", "phvrc7t.tfm", "phvrc8t.tfm", "phvro7t.tfm", "phvro8t.tfm", "pcrb7t.tfm", "pcrb8t.tfm", "pcrbc7t.tfm", "pcrbc8t.tfm", "pcrbo7t.tfm", "pcrbo8t.tfm", "pcrr7t.tfm", "pcrr8t.tfm", "pcrrc7t.tfm", "pcrrc8t.tfm", "pcrro7t.tfm", "pcrro8t.tfm", "pplr8t.tfm", "pplrc8t.tfm", "pplri8t.tfm", "pplro8t.tfm", "pplb8t.tfm", "pplbc8t.tfm", "pplbi8t.tfm", "pplbo8t.tfm", "ecrm0500.tfm", "ecrm0600.tfm", "ecrm0700.tfm", "ecrm0800.tfm", "ecrm0900.tfm", "ecrm1000.tfm", "ecrm1095.tfm", "ecrm1200.tfm", "ecrm1440.tfm", "ecrm1728.tfm", "ecrm2074.tfm", "ecrm2488.tfm", "ecrm2986.tfm", "ecrm3583.tfm", "ecti0500.tfm", "ecti0600.tfm", "ecti0700.tfm", "ecti0800.tfm", "ecti0900.tfm", "ecti1000.tfm", "ecti1095.tfm", "ecti1200.tfm", "ecti1440.tfm", "ecti1728.tfm", "ecti2074.tfm", "ecti2488.tfm", "ecti2986.tfm", "ecti3583.tfm", "ecsl0500.tfm", "ecsl0600.tfm", "ecsl0700.tfm", "ecsl0800.tfm", "ecsl0900.tfm", "ecsl1000.tfm", "ecsl1095.tfm", "ecsl1200.tfm", "ecsl1440.tfm", "ecsl1728.tfm", "ecsl2074.tfm", "ecsl2488.tfm", "ecsl2986.tfm", "ecsl3583.tfm", "ecbx0500.tfm", "ecbx0600.tfm", "ecbx0700.tfm", "ecbx0800.tfm", "ecbx0900.tfm", "ecbx1000.tfm", "ecbx1095.tfm", "ecbx1200.tfm", "ecbx1440.tfm", "ecbx1728.tfm", "ecbx2074.tfm", "ecbx2488.tfm", "ecbx2986.tfm", "ecbx3583.tfm", "eccc0500.tfm", "eccc0600.tfm", "eccc0700.tfm", "eccc0800.tfm", "eccc0900.tfm", "eccc1000.tfm", "eccc1095.tfm", "eccc1200.tfm", "eccc1440.tfm", "eccc1728.tfm", "eccc2074.tfm", "eccc2488.tfm", "eccc2986.tfm", "eccc3583.tfm", "ecbi0500.tfm", "ecbi0600.tfm", "ecbi0700.tfm", "ecbi0800.tfm", "ecbi0900.tfm", "ecbi1000.tfm", "ecbi1095.tfm", "ecbi1200.tfm", "ecbi1440.tfm", "ecbi1728.tfm", "ecbi2074.tfm", "ecbi2488.tfm", "ecbi2986.tfm", "ecbi3583.tfm", "ecss0800.tfm", "ecss0900.tfm", "ecss1000.tfm", "ecss1095.tfm", "ecss1200.tfm", "ecss1440.tfm", "ecss1728.tfm", "ecss2074.tfm", "ecss2488.tfm", "ecss2986.tfm", "ecss3583.tfm", "ecsi0800.tfm", "ecsi0900.tfm", "ecsi1000.tfm", "ecsi1095.tfm", "ecsi1200.tfm", "ecsi1440.tfm", "ecsi1728.tfm", "ecsi2074.tfm", "ecsi2488.tfm", "ecsi2986.tfm", "ecsi3583.tfm", "ecsx0800.tfm", "ecsx0900.tfm", "ecsx1000.tfm", "ecsx1095.tfm", "ecsx1200.tfm", "ecsx1440.tfm", "ecsx1728.tfm", "ecsx2074.tfm", "ecsx2488.tfm", "ecsx2986.tfm", "ecsx3583.tfm", "ecso0800.tfm", "ecso0900.tfm", "ecso1000.tfm", "ecso1095.tfm", "ecso1200.tfm", "ecso1440.tfm", "ecso1728.tfm", "ecso2074.tfm", "ecso2488.tfm", "ecso2986.tfm", "ecso3583.tfm", "ectt0800.tfm", "ectt0900.tfm", "ectt1000.tfm", "ectt1095.tfm", "ectt1200.tfm", "ectt1440.tfm", "ectt1728.tfm", "ectt2074.tfm", "ectt2488.tfm", "ectt2986.tfm", "ectt3583.tfm", "ecst0800.tfm", "ecst0900.tfm", "ecst1000.tfm", "ecst1095.tfm", "ecst1200.tfm", "ecst1440.tfm", "ecst1728.tfm", "ecst2074.tfm", "ecst2488.tfm", "ecst2986.tfm", "ecst3583.tfm", "ecit0800.tfm", "ecit0900.tfm", "ecit1000.tfm", "ecit1095.tfm", "ecit1200.tfm", "ecit1440.tfm", "ecit1728.tfm", "ecit2074.tfm", "ecit2488.tfm", "ecit2986.tfm", "ecit3583.tfm", "ectc0800.tfm", "ectc0900.tfm", "ectc1000.tfm", "ectc1095.tfm", "ectc1200.tfm", "ectc1440.tfm", "ectc1728.tfm", "ectc2074.tfm", "ectc2488.tfm", "ectc2986.tfm", "ectc3583.tfm", "eurm5.tfm", "eurm7.tfm", "eurm10.tfm", "eurb5.tfm", "eurb7.tfm", "eurb10.tfm", "ptmr8t.tfm", "ptmrc8t.tfm", "ptmri8t.tfm", "ptmro8t.tfm", "ptmb8t.tfm", "ptmbc8t.tfm", "ptmbi8t.tfm", "ptmbo8t.tfm", "cmssi8.tfm", "cmssi9.tfm", "cmssi10.tfm", "cmssi12.tfm", "cmssi17.tfm", "cmssdc10.tfm", "cmbxti10.tfm", "cmssbx10.tfm", "cmtt8.tfm", "cmtt9.tfm", "cmtt10.tfm", "cmtt12.tfm", "cmitt10.tfm", "cmsltt10.tfm", "ptmr7t.tfm", "ptmrc7t.tfm", "ptmri7t.tfm", "ptmro7t.tfm", "ptmb7t.tfm", "ptmbc7t.tfm", "ptmbi7t.tfm", "ptmbo7t.tfm", "cmss8.tfm", "cmss9.tfm", "cmss10.tfm", "cmss12.tfm", "cmss17.tfm", "cmti7.tfm", "cmti8.tfm", "cmti9.tfm", "cmti10.tfm", "cmti12.tfm", "cmr6.tfm", "cmr8.tfm", "cmr9.tfm", "cmr12.tfm", "cmr17.tfm", "cmbx5.tfm", "cmbx6.tfm", "cmbx7.tfm", "cmbx8.tfm", "cmbx9.tfm", "cmbx10.tfm", "cmbx12.tfm", "cmsl8.tfm", "cmsl9.tfm", "cmsl10.tfm", "cmsl12.tfm"]
// Compiled into BarenCore by PackedResources.swift, never loaded as HTML assets.
let packedBinaries = ["BarenCompanionMetrics.bin", "BarenNewTXMetrics.bin",
                      "BarenFACircleRegular.bin", "BarenFACircleSolid.bin"]
let nativePlatforms: [Platform] = [.linux, .macOS, .iOS, .tvOS, .watchOS, .visionOS, .macCatalyst, .windows, .android]

let package = Package(
    name: "Baren",
    platforms: [.macOS("15.0")],
    products: [
        .library(name: "BarenCore", targets: ["BarenCore"]),
        .library(name: "BarenParagraph", targets: ["BarenParagraph"]),
        .executable(name: "baren", targets: ["BarenCLI"]),
        .executable(name: "baren-wasm", targets: ["BarenWasm"])
    ],
    targets: [
        // Experimental targets. No library or executable product depends on them.
        .target(name: "BarenLua"),
        .testTarget(name: "BarenLuaTests", dependencies: ["BarenLua"]),
        .target(name: "BarenLuaBridge", dependencies: ["BarenCore", "BarenLua", "BarenParagraph"]),
        .testTarget(name: "BarenLuaBridgeTests", dependencies: ["BarenLuaBridge", "BarenCore", "BarenLua", "BarenParagraph"]),
        .target(name: "BarenParagraph", resources: [.embedInCode("Resources/hyphen.tex"), .embedInCode("Resources/hyph-it.tex")]),
        .target(
            name: "BarenCore",
            dependencies: ["BarenParagraph", .target(name: "BarenHTMLAssets", condition: .when(platforms: nativePlatforms))],
            // Original resource files remain available for regeneration and byte checks.
            // PackedResources.swift supplies their lazy in-memory representation on every platform.
            exclude: ["Resources", "JapaneseTables"]
        ),
        .target(
            name: "BarenHTMLAssets", path: "Sources/BarenCore/Resources",
            exclude: ["barenroman.tfm", "barenbold.tfm", "barenslanted.tfm", "cmcsc10.tfm"]
                + packedBinaries + mathMetrics + textMetrics,
            resources: htmlAssets.map { .process($0) }
        ),
        .executableTarget(name: "BarenWasm", dependencies: ["BarenCore"]),
        .executableTarget(name: "BarenCLI", dependencies: ["BarenCore"], resources: [.process("Resources/webkit_pdf.py"), .process("Resources/harfbuzz_shape.py"), .process("Resources/native_article.py")]),
        .testTarget(name: "BarenCoreTests", dependencies: ["BarenCore", "BarenParagraph"])
    ]
)

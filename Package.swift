// swift-tools-version: 5.9
import PackageDescription

// Browser-hosted layout reads the embedded TFMs. Keep display assets in a
// separate native bundle; browser rendering uses the same files in JavaScript.
let htmlAssets = ["EC-Original.zip", "BarenECDisplay.json", "BarenJPMincho.woff2", "BarenJPGothic.woff2", "HaranoAji-OFL.txt", "cm-display.json", "BarenPSNFSSTimesDisplay.json", "BarenPSNFSSTimes-License.txt", "BarenLatinModernDisplay.json", "BarenLatinModern-License.txt", "BarenCompanionDisplay.json", "EC-Fonts-License.txt", "AMS-Fonts-OFL.txt", "CMU-Fonts-OFL.txt", "cmunrm.otf", "cmunbx.ttf", "cmunsl.ttf", "page.html", "render.js"]
let mathMetrics = ["cmr10", "cmr7", "cmr5", "cmmi10", "cmmi7", "cmmi5", "cmsy10", "cmsy7", "cmsy5", "cmex10", "cmex7", "cmex8", "cmex9", "cmmi6", "cmmi8", "cmmi9", "cmmi12", "cmsy6", "cmsy8", "cmsy9", "msam5", "msam7", "msam10", "msbm5", "msbm7", "msbm10", "eufm5", "eufm7", "eufm10", "eufb5", "eufb7", "eufb10", "cmmib5", "cmmib6", "cmmib7", "cmmib8", "cmmib9", "cmmib10", "cmbsy5", "cmbsy6", "cmbsy7", "cmbsy8", "cmbsy9", "cmbsy10"].map { $0 + ".tfm" }
let textMetrics = ["ecrm0500.tfm", "ecrm0600.tfm", "ecrm0700.tfm", "ecrm0800.tfm", "ecrm0900.tfm", "ecrm1000.tfm", "ecrm1095.tfm", "ecrm1200.tfm", "ecrm1440.tfm", "ecrm1728.tfm", "ecrm2074.tfm", "ecrm2488.tfm", "ecrm2986.tfm", "ecrm3583.tfm", "ecti0500.tfm", "ecti0600.tfm", "ecti0700.tfm", "ecti0800.tfm", "ecti0900.tfm", "ecti1000.tfm", "ecti1095.tfm", "ecti1200.tfm", "ecti1440.tfm", "ecti1728.tfm", "ecti2074.tfm", "ecti2488.tfm", "ecti2986.tfm", "ecti3583.tfm", "ecsl0500.tfm", "ecsl0600.tfm", "ecsl0700.tfm", "ecsl0800.tfm", "ecsl0900.tfm", "ecsl1000.tfm", "ecsl1095.tfm", "ecsl1200.tfm", "ecsl1440.tfm", "ecsl1728.tfm", "ecsl2074.tfm", "ecsl2488.tfm", "ecsl2986.tfm", "ecsl3583.tfm", "ecbx0500.tfm", "ecbx0600.tfm", "ecbx0700.tfm", "ecbx0800.tfm", "ecbx0900.tfm", "ecbx1000.tfm", "ecbx1095.tfm", "ecbx1200.tfm", "ecbx1440.tfm", "ecbx1728.tfm", "ecbx2074.tfm", "ecbx2488.tfm", "ecbx2986.tfm", "ecbx3583.tfm", "eccc0500.tfm", "eccc0600.tfm", "eccc0700.tfm", "eccc0800.tfm", "eccc0900.tfm", "eccc1000.tfm", "eccc1095.tfm", "eccc1200.tfm", "eccc1440.tfm", "eccc1728.tfm", "eccc2074.tfm", "eccc2488.tfm", "eccc2986.tfm", "eccc3583.tfm", "eurm5.tfm", "eurm7.tfm", "eurm10.tfm", "eurb5.tfm", "eurb7.tfm", "eurb10.tfm", "ptmr8t.tfm", "ptmrc8t.tfm", "ptmri8t.tfm", "ptmro8t.tfm", "ptmb8t.tfm", "ptmbc8t.tfm", "ptmbi8t.tfm", "ptmbo8t.tfm", "cmssi8.tfm", "cmssi9.tfm", "cmssi10.tfm", "cmssi12.tfm", "cmssi17.tfm", "cmssdc10.tfm", "cmbxti10.tfm", "cmssbx10.tfm", "cmtt8.tfm", "cmtt9.tfm", "cmtt10.tfm", "cmtt12.tfm", "ptmr7t.tfm", "ptmrc7t.tfm", "ptmri7t.tfm", "ptmro7t.tfm", "ptmb7t.tfm", "ptmbc7t.tfm", "ptmbi7t.tfm", "ptmbo7t.tfm", "cmss8.tfm", "cmss9.tfm", "cmss10.tfm", "cmss12.tfm", "cmss17.tfm", "cmti7.tfm", "cmti8.tfm", "cmti9.tfm", "cmti10.tfm", "cmti12.tfm", "cmr6.tfm", "cmr8.tfm", "cmr9.tfm", "cmr12.tfm", "cmr17.tfm", "cmbx5.tfm", "cmbx6.tfm", "cmbx7.tfm", "cmbx8.tfm", "cmbx9.tfm", "cmbx10.tfm", "cmbx12.tfm", "cmsl8.tfm", "cmsl9.tfm", "cmsl10.tfm", "cmsl12.tfm"]
let pTeXMetrics = ["min10.tfm", "goth10.tfm", "tmin10.tfm", "tgoth10.tfm", "jis.tfm", "jisg.tfm", "jis-v.tfm", "jisg-v.tfm", "ptex-shifts.dat"]
let nativePlatforms: [Platform] = [.linux, .macOS, .iOS, .tvOS, .watchOS, .visionOS, .macCatalyst, .windows, .android]

let package = Package(
    name: "Baren",
    products: [
        .library(name: "BarenCore", targets: ["BarenCore"]),
        .library(name: "BarenParagraph", targets: ["BarenParagraph"]),
        .executable(name: "baren", targets: ["BarenCLI"]),
        .executable(name: "baren-wasm", targets: ["BarenWasm"])
    ],
    targets: [
        .target(name: "BarenParagraph", resources: [.embedInCode("Resources/hyphen.tex"), .embedInCode("Resources/hyph-it.tex")]),
        .target(
            name: "BarenCore",
            dependencies: ["BarenParagraph", .target(name: "BarenHTMLAssets", condition: .when(platforms: nativePlatforms))],
            exclude: (htmlAssets + ["BarenHTMLAssets.swift"]).map { "Resources/" + $0 } + ["JapaneseTables/uptex-fonts-LICENSE.txt", "JapaneseTables/ptex-fonts-LICENSE.txt"],
            resources: (pTeXMetrics + ["display.dat", "blocks.dat", "jis.dat", "aliases.dat", "upjisr-h.tfm", "upjisr-v.tfm", "ujlreq.tfm", "ujlreq-v.tfm", "ujlreq-jidori.tfm", "ujlreq-v-jidori.tfm"]).map { .embedInCode("JapaneseTables/" + $0) } + [.embedInCode("Resources/BarenCompanionMetrics.bin"), .embedInCode("Resources/barenroman.tfm"), .embedInCode("Resources/barenbold.tfm"), .embedInCode("Resources/barenslanted.tfm"), .embedInCode("Resources/cmcsc10.tfm")] + (mathMetrics + textMetrics).map { .embedInCode("Resources/" + $0) }
        ),
        .target(
            name: "BarenHTMLAssets", path: "Sources/BarenCore/Resources",
            exclude: ["barenroman.tfm", "barenbold.tfm", "barenslanted.tfm", "cmcsc10.tfm", "BarenCompanionMetrics.bin"] + mathMetrics + textMetrics, resources: htmlAssets.map { .process($0) }
        ),
        .executableTarget(name: "BarenWasm", dependencies: ["BarenCore"]),
        .executableTarget(name: "BarenCLI", dependencies: ["BarenCore"], resources: [.process("Resources/webkit_pdf.py"), .process("Resources/harfbuzz_shape.py")]),
        .testTarget(name: "BarenCoreTests", dependencies: ["BarenCore", "BarenParagraph"])
    ]
)

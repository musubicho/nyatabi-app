import Foundation

// One file of TinyASR's Hugging Face repo, stored gzipped there and unpacked on the device.
struct DictationAsset: Hashable, Sendable {
    let name: String
    let bytes: Int64
    let sha256: String

    var stem: String { name.components(separatedBy: ".").first ?? name }
    var languages: [String] { stem.components(separatedBy: "-") }
    var url: URL { DictationModelCatalog.base.appending(path: name + ".gz") }
}

enum DictationModelCatalog {
    // Pinned so the files always match the library in Packages/TinyASR (version 10 reads TZF7).
    static let revision = "0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239"
    static let base = URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/\(revision)/models")
        ?? URL(filePath: "/")

    static let vad = DictationAsset(name: "silero_vad.onnx", bytes: 1936861, sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13")

    // Sizes and hashes from the repo's LFS metadata at `revision`.
    static let models: [DictationAsset] = [
        DictationAsset(name: "am.tzf", bytes: 36730123, sha256: "51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827"),
        DictationAsset(name: "ar.tzf", bytes: 31288180, sha256: "ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3"),
        DictationAsset(name: "be.tzf", bytes: 36771925, sha256: "550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744"),
        DictationAsset(name: "bg-sr-hr-bs-sl-mk.tzf", bytes: 36792910, sha256: "5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189"),
        DictationAsset(name: "bn.tzf", bytes: 35834382, sha256: "acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791"),
        DictationAsset(name: "el.tzf", bytes: 35845004, sha256: "d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361"),
        DictationAsset(name: "en-es-it-pt.tzf", bytes: 32201841, sha256: "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20"),
        DictationAsset(name: "en-fa.tzf", bytes: 30111631, sha256: "026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411"),
        DictationAsset(name: "en-km.tzf", bytes: 30127841, sha256: "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590"),
        DictationAsset(name: "en-ru-uk.tzf", bytes: 33400935, sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"),
        DictationAsset(name: "fa.tzf", bytes: 35815690, sha256: "88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f"),
        DictationAsset(name: "fr-de.tzf", bytes: 32274593, sha256: "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226"),
        DictationAsset(name: "gu-bn-pa-si-or-as.tzf", bytes: 38290793, sha256: "5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d"),
        DictationAsset(name: "he.tzf", bytes: 37799563, sha256: "dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365"),
        DictationAsset(name: "hi-mr-ur.tzf", bytes: 31845582, sha256: "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed"),
        DictationAsset(name: "hu-fi-et.tzf", bytes: 37774766, sha256: "1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353"),
        DictationAsset(name: "id-ms.tzf", bytes: 31307736, sha256: "5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac"),
        DictationAsset(name: "ja.tzf", bytes: 38764152, sha256: "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7"),
        DictationAsset(name: "ka-hy.tzf", bytes: 36813389, sha256: "28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b"),
        DictationAsset(name: "kk-ky.tzf", bytes: 37766858, sha256: "9af0bc3bb49824d7c5e02a9f81118b19d5d8984af75479a8ab18e8e0ccc7bd12"),
        DictationAsset(name: "ko.tzf", bytes: 37771646, sha256: "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0"),
        DictationAsset(name: "ku.tzf", bytes: 36787158, sha256: "142e1985f19571e75761fecd7d40d27d67f6c21090e4245cdebbb28205b08ae8"),
        DictationAsset(name: "lt-lv.tzf", bytes: 36807639, sha256: "908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991"),
        DictationAsset(name: "mn.tzf", bytes: 36715471, sha256: "4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295"),
        DictationAsset(name: "my.tzf", bytes: 35838550, sha256: "d0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce"),
        DictationAsset(name: "nl-sv-no-da-is-af.tzf", bytes: 38278216, sha256: "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234"),
        DictationAsset(name: "pl-cs-sk.tzf", bytes: 31813763, sha256: "66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd"),
        DictationAsset(name: "ro-sq.tzf", bytes: 36809390, sha256: "3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91"),
        DictationAsset(name: "ta-te-kn-ml.tzf", bytes: 38749394, sha256: "650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853"),
        DictationAsset(name: "tg.tzf", bytes: 36742394, sha256: "362f72d70df36b7c7dfeb78b440165d2c3035468dcb39eed0997aa371ebe2f69"),
        DictationAsset(name: "th-lo.tzf", bytes: 36804870, sha256: "0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8"),
        DictationAsset(name: "tk.tzf", bytes: 36778359, sha256: "17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967"),
        DictationAsset(name: "tr-az.tzf", bytes: 31313496, sha256: "8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78"),
        DictationAsset(name: "tt-ba.tzf", bytes: 37754681, sha256: "3417ec872ce7cd9fff0935534a01d788d05b66d5c3e1b6c84f2b46d020442052"),
        DictationAsset(name: "uz.tzf", bytes: 34192838, sha256: "28593eb4d94907077162a508c3953913e25ee1ae7e1c49888812e86e4a955546"),
        DictationAsset(name: "vi.tzf", bytes: 36794068, sha256: "57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe"),
        DictationAsset(name: "yue.tzf", bytes: 39728127, sha256: "8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e"),
        DictationAsset(name: "zh.tzf", bytes: 37248428, sha256: "533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59"),
    ]

    // A language in several models: the one the published benchmark measured.
    private static let preferred = ["en": "en-ru-uk"]
    // Keyboard codes the model files name differently.
    private static let aliases = ["nb": "no", "nn": "no"]

    // The languages this model is the one picked for: en-es-it-pt serves Spanish, Italian, Portuguese, not English.
    static func servedLanguages(_ model: DictationAsset) -> [String] {
        model.languages.filter { Self.model(for: $0) == model }
    }

    static func displayName(_ model: DictationAsset, locale: Locale = .current) -> String {
        let codes = servedLanguages(model)
        let names = (codes.isEmpty ? model.languages : codes).map { locale.localizedString(forLanguageCode: $0) ?? $0 }
        return names.formatted(.list(type: .and).locale(locale))
    }

    // Every model a language would use and that isn't downloaded yet, by language name, for Settings.
    static func available(excluding installed: Set<DictationAsset>, locale: Locale = .current) -> [DictationAsset] {
        models.filter { !installed.contains($0) && !servedLanguages($0).isEmpty }
            .map { ($0, displayName($0, locale: locale)) }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
            .map(\.0)
    }

    static func baseCode(_ language: String) -> String? {
        guard let code = Locale.Language(identifier: language).languageCode?.identifier.lowercased() else { return nil }
        return aliases[code] ?? code
    }

    static func model(for language: String) -> DictationAsset? {
        guard let code = baseCode(language) else { return nil }
        if let stem = preferred[code] { return models.first { $0.stem == stem } }
        return models.first { $0.stem == code } ?? models.first { $0.languages.contains(code) }
    }

    // The code to start a session with, among those the loaded model reports ("zh-Hans", "zh-Hant", "ja-Hira", …).
    static func sessionLanguage(for language: String, among available: [String]) -> String? {
        guard let code = baseCode(language) else { return nil }
        let wanted = Locale.Language(identifier: language)
        let lowered = available.map { $0.lowercased() }
        var candidates: [String] = []
        if let script = wanted.script?.identifier { candidates.append("\(code)-\(script)") }
        if code == "zh", let region = wanted.region?.identifier, ["TW", "HK", "MO"].contains(region) { candidates.append("zh-hant") }
        if let match = candidates.first(where: { lowered.contains($0.lowercased()) }) {
            return available[lowered.firstIndex(of: match.lowercased()) ?? 0]
        }
        if lowered.contains(code) || lowered.contains(where: { $0.hasPrefix(code + "-") }) { return code }
        return nil
    }
}

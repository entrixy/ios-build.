import Foundation
import Vision
import ImageIO

// Read-only foreground proof for simulator PNGs. This tool is not bundled in the app.
func normalized(_ value: String) -> String {
    let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru_RU"))
    return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
}

guard CommandLine.arguments.count >= 3 else { exit(2) }
do {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { exit(2) }
    let captureLanguages = ["ru":"ru-RU", "en":"en-US", "de":"de-DE", "es":"es-ES", "fr":"fr-FR", "pt":"pt-PT", "zh":"zh-Hans"]
    let language = captureLanguages[ProcessInfo.processInfo.environment["ENTRIXY_CAPTURE_LANG"] ?? "ru"] ?? "ru-RU"
    func recognize(region: CGRect? = nil) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = language == "en-US" ? [language] : [language, "en-US"]
        request.usesLanguageCorrection = false
        request.usesCPUOnly = true
        if let region {
            // Read only the original pixels around the small bottom labels.
            // Separating icons from labels avoids joining Chinese text to an icon.
            request.recognitionLanguages = [language]
            request.regionOfInterest = region
            request.minimumTextHeight = 0.005
        }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return normalized((request.results ?? []).map { $0.topCandidates(5).map(\.string).joined(separator: " ") }.joined(separator: " "))
    }
    let full = try recognize()
    var text = full
    var bottomLabels = ""
    func missingGroups() -> [String] {
        CommandLine.arguments.dropFirst(2).filter { group in
            !group.split(separator: "|").contains { text.contains(normalized(String($0))) }
        }
    }
    if !missingGroups().isEmpty {
        bottomLabels = try recognize(region: CGRect(x: 0, y: 0.035, width: 1, height: 0.04))
        text += bottomLabels
    }
    let missing = missingGroups()
    let result: [String: Any] = ["matched": missing.isEmpty, "missing": missing, "recognized": text,
        "recognized_full_image": full, "recognized_bottom_labels": bottomLabels, "original_image_unchanged": true]
    print(String(data: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), encoding: .utf8)!)
    exit(missing.isEmpty ? 0 : 1)
} catch {
    fputs("Capture text verification failed: \(error)\n", stderr)
    exit(2)
}

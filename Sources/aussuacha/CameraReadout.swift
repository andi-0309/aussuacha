import Foundation

/// Reads the existing compact metadata string. No cache migration or file access.
struct CameraReadout {
    let model: String
    private(set) var exposure = "–"
    private(set) var aperture = "–"
    private(set) var iso = "–"
    private(set) var focalLength = "–"
    var hasExposureData: Bool { exposure != "–" || aperture != "–" || iso != "–" || focalLength != "–" }

    // Fields can be absent, so identify them by their units rather than position.
    private static let fields = try! NSRegularExpression(
        pattern:
            #"(?:^|\s)(?:(\d+(?:[.,]\d+)?)\s*mm|[ƒf]/\s*(\d+(?:[.,]\d+)?)|(\d+(?:/\d+|[.,]\d+)?)\s*s|ISO\s*(\d+))(?=\s|$)"#,
        options: .caseInsensitive)

    init(_ info: CameraInfo) {
        let words = info.model.split(whereSeparator: \.isWhitespace)
        var name = words.joined(separator: " ")
        // Some EXIF writers provide both “NIKON CORPORATION” and “NIKON Z 6”.
        // Only drop a repeated manufacturer, never a repeated model number.
        if let first = words.first, first.contains(where: \.isLetter) {
            let suffixes = ["corporation", "corp.", "camera", "ag", "inc.", "co.", "ltd."]
            let tail = words.dropFirst().drop(while: { suffixes.contains($0.lowercased()) })
            if tail.first?.lowercased() == first.lowercased() { name = tail.joined(separator: " ") }
        }
        model = name.isEmpty ? "Kamera unbekannt" : name

        let text = info.details
        for match in Self.fields.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            for i in 1..<match.numberOfRanges {
                guard let range = Range(match.range(at: i), in: text) else { continue }
                let value = text[range].replacingOccurrences(of: ".", with: ",")
                guard
                    value.split(separator: "/").allSatisfy({
                        guard let n = Double($0.replacingOccurrences(of: ",", with: ".")) else { return false }
                        return n.isFinite && n > 0
                    })
                else { continue }
                switch i {
                case 1: focalLength = value + " mm"
                case 2: aperture = "ƒ/" + value
                case 3: exposure = value + " s"
                case 4: iso = value
                default: break
                }
            }
        }
    }
}

func runCameraReadoutTests(_ directory: URL) throws {
    func read(_ model: String, _ details: String) -> CameraReadout {
        CameraReadout(CameraInfo(model: model, serial: nil, date: nil, width: 0, height: 0, details: details))
    }
    func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw GalleryError.message("Kameradaten – " + message) }
    }
    let full = read("NIKON CORPORATION NIKON Z 6", "35 mm   ƒ/2,8   1/250 s   ISO 400")
    try check(full.model == "NIKON Z 6" && full.hasExposureData, "Modell und Daten")
    try check(full.exposure == "1/250 s" && full.aperture == "ƒ/2,8", "Zeit und Blende")
    try check(full.focalLength == "35 mm" && full.iso == "400", "Brennweite und ISO")
    let partial = read(" Fujifilm   FUJIFILM X100F ", "ISO 1600   0,5 s")
    try check(partial.model == "FUJIFILM X100F" && partial.exposure == "0,5 s", "Lange Belichtung")
    try check(partial.iso == "1600" && partial.aperture == "–" && partial.focalLength == "–", "Teilwerte")
    let single = read("Canon EOS 5D Mark III", "f/1.4")
    try check(
        single.hasExposureData && single.aperture == "ƒ/1,4" && single.model == "Canon EOS 5D Mark III",
        "Einzelwert")
    let empty = read("  ", "ISO 0   1/0 s   ƒ/0   0 mm")
    try check(!empty.hasExposureData && empty.model == "Kamera unbekannt", "Keine gültigen Daten")
    let missing = read("NIKON Z 6 II", "")
    try check(!missing.hasExposureData && missing.exposure == "–" && missing.iso == "–", "Leere Angaben")

    let token = UUID()
    let notice = ExposureNotice(
        exposure: PreviewExposure(ev: -0.5, clippedFraction: 0.01, addedFraction: 0),
        mode: DisplayMode(automatic: true, warnings: false), iso: 400, noise: nil)
    let reading = ImageReadout(selection: token, notice: notice, pending: true)
    try check(reading.forSelection(token)?.notice == notice, "Messwerte des aktuellen Bilds")
    try check(reading.forSelection(UUID()) == nil, "Messwerte der vorigen Aufnahme")
}

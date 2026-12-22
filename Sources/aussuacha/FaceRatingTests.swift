import Foundation

func runFaceRatingTests(_ directory: URL) throws {
    func check(_ ok: Bool, _ why: String) throws {
        if !ok { throw GalleryError.message("Gesichtsnote – " + why) }
    }
    func region(_ status: EyeStatus, _ eye: Double?, _ smile: Double? = nil, face: Bool = true) -> Region {
        Region(rect: .zero, face: face, sharpness: 0.8, eyes: status.rawValue, hint: "Test", eyeValue: eye, smile: smile)
    }
    try check(FaceRating.score([region(.open, 1, 1)]) == 9
              && FaceRating.score([region(.closed, 0)]) == 0, "Grenzen der Gesichtsnote")
    let open = region(.visibleOpen, 0.8)
    let happy = region(.visibleOpen, 0.8, 0.89)
    let closed = region(.closed, 0.08, 0.98)
    let mixed = region(.mixed, 0.5, 0.92)
    let unknown = region(.uncertain, 0.5, 0.9)
    let hidden = region(.unavailable, nil, nil)
    try check(FaceRating.score([]) == nil && FaceRating.score([hidden, unknown]) == nil,
              "Keine erfundene Wertung ohne zuverlässige Messung")
    try check(FaceRating.score([happy]) == FaceRating.score([unknown, happy, hidden])
              && FaceRating.eyeMean([happy, unknown]) == 0.8, "Fehlender Messwert mindert die Note")
    try check(FaceRating.detail([happy]) == "Gesicht · 9/9"
              && FaceRating.detail([happy, happy]) == "Gesichter · 9/9"
              && FaceRating.detail([unknown]) == "Gesicht –"
              && FaceRating.detail([unknown, happy]) == "Gesichter · 9/9 · 1 von 2",
              "Kurzfassung der Gesichtsnote")
    try check(PhotoNotes.extraHints(["Augen wohl offen", "Mögliches Lächeln", "Augen prüfen",
                                     "Mögliches Gegenlicht"]) == ["Mögliches Gegenlicht"],
              "Doppelte Gesichtshinweise aus gespeicherter Analyse")
    try check(FaceRating.score([happy])! > FaceRating.score([open])!, "Lächeln hat keinen Einfluss")
    try check(FaceRating.score([open]) == FaceRating.score([region(.visibleOpen, 0.8, 0.5)]),
              "Neutraler Mund wird abgewertet")
    try check((0...2).contains(FaceRating.score([closed])!)
              && (3...6).contains(FaceRating.score([mixed])!), "Lächeln verdeckt ein Blinzeln")
    try check(FaceRating.score([happy, closed]) == 5 && FaceRating.score([closed, happy]) == 5
              && FaceRating.detail([happy, closed]).contains("prüfen"), "Gruppe nicht gleich gewichtet")
    try check(FaceRating.score([happy, region(.closed, 0, face: false)]) == FaceRating.score([happy]),
              "Objekt als Gesicht gewertet")
    var soft = happy, sharp = happy, blink = closed, invisible = hidden
    soft.eyeSharpness = 0.18
    sharp.eyeSharpness = 0.92
    blink.eyeSharpness = 1
    invisible.eyeSharpness = 0
    try check(FaceRating.score([soft]) == 9 && FaceRating.score([sharp]) == 9
              && FaceRating.selectionQuality([soft])! < 0.3 && FaceRating.selectionQuality([sharp])! > 0.9
              && FaceRating.score([blink]) == FaceRating.score([closed])
              && FaceRating.score([invisible, sharp]) == FaceRating.score([sharp]),
              "Lächeln verdeckt Unschärfe oder Schärfe verdeckt Blinzeln")
    var squint = region(.closed, 0.178, 0.869)
    squint.eyeSharpness = 0.125
    squint.sharpness = 0.095
    try check(FaceRating.score([squint]) == 7 && Signal.face([squint]) == .good
              && Signal.focus(squint.sharpness).digits == "0" && Signal.focus(squint.sharpness).level == .warning
              && FaceRating.selectionQuality([squint])! < 0.3
              && FaceRating.score([region(.closed, 0.178, 0.5)])! < 3
              && FaceRating.score([region(.visibleClosed, 0.10, 1)])! < 3
              && FaceRating.score([region(.closed, nil, 1)])! < 3,
              "Schmale Augen beim Lächeln, Blinzeln und Schärfe verwechselt")
    for step in 0...10 {
        squint.eyeSharpness = Double(step) / 10
        squint.sharpness = Double(step) / 10
        try check(FaceRating.score([squint]) == 7, "Schärfe verändert den angezeigten Ausdruck")
    }
    let cache = try PropertyListEncoder().encode([sharp, soft])
    let pair = try PropertyListDecoder().decode([Region].self, from: cache)
    try check(pair.last?.eyeSharpness == 0.18 && FaceRating.score(pair) == 9,
              "Augenschärfe fehlt nach erneutem Laden")
    let text = try PropertyListEncoder().encode([happy, unknown, closed])
    let restored = try PropertyListDecoder().decode([Region].self, from: text)
    try check(restored[0].smile == happy.smile && restored[0].eyeValue == happy.eyeValue
              && FaceRating.score(restored) == 5, "Verlust beim Zwischenspeichern")
    let mouth = [CGPoint(x: 0, y: 0), CGPoint(x: 4, y: -3), CGPoint(x: 10, y: -3),
                 CGPoint(x: 20, y: 0), CGPoint(x: 15, y: -5), CGPoint(x: 10, y: -6)]
    let inside = [CGPoint(x: 4, y: -2), CGPoint(x: 9, y: -3), CGPoint(x: 16, y: -2), CGPoint(x: 9, y: -5)]
    let flat = (0...6).map { CGPoint(x: $0 * 4, y: 0) }
    func smile(_ outer: [CGPoint], _ inner: [CGPoint], _ yaw: Double = 0.9, _ roll: Double = 0,
               _ confidence: Float = 0.83) -> Double? {
        SmileAssessment.estimate(outer: outer, inner: inner, width: 70, roll: roll, yaw: yaw,
                                 confidence: confidence, confirmed: true)
    }
    let turn = CGAffineTransform(rotationAngle: 0.68)
    try check((smile(mouth, inside) ?? 0) >= 0.62
              && (smile(mouth.map { $0.applying(turn) }, inside.map { $0.applying(turn) }, -0.9, 0.68) ?? 0) >= 0.62,
              "Lächeln im gedrehten Profil")
    try check(smile(flat, flat) == 0.5 && smile(mouth, []) == nil && smile(mouth, inside, 1.4) == nil
              && smile(mouth, inside, 0.9, 0, 0.35) == nil, "Unzuverlässige Lippenmessung")
}

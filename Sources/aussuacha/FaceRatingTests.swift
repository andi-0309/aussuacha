import Foundation

func runFaceRatingTests(_ directory: URL) throws {
    func check(_ ok: Bool, _ why: String) throws {
        if !ok { throw GalleryError.message("Face score – " + why) }
    }
    func region(_ status: EyeStatus, _ eye: Double?, _ smile: Double? = nil, face: Bool = true) -> Region {
        Region(rect: .zero, face: face, sharpness: 0.8, eyes: status.rawValue, hint: "Test", eyeValue: eye, smile: smile)
    }
    try check(FaceRating.score([region(.open, 1, 1)]) == 9
              && FaceRating.score([region(.closed, 0)]) == 0, "Face score range")
    let open = region(.visibleOpen, 0.8)
    let happy = region(.visibleOpen, 0.8, 0.89)
    let closed = region(.closed, 0.08, 0.98)
    let mixed = region(.mixed, 0.5, 0.92)
    let unknown = region(.uncertain, 0.5, 0.9)
    let hidden = region(.unavailable, nil, nil)
    var oldFace = region(.open, 0.9)
    oldFace.eyes = "Augen wohl offen"
    oldFace.hint = "Fokus prüfen"
    var legacy = Analysis(regions: [oldFace], score: 0.5, features: [],
                          hints: ["Motiv scharf", "Mögliches Gegenlicht"], uncertain: false)
    legacy.translateLegacyHints()
    try check(legacy.regions[0].eyeStatus == .open && legacy.regions[0].hint == "Check focus"
              && legacy.hints == ["Subject in focus", "Possible backlighting"]
              && FaceRating.score(legacy.regions) == FaceRating.score([region(.open, 0.9)]),
              "Earlier cache entries must retain the eye score and display English hints")
    try check(FaceRating.score([]) == nil && FaceRating.score([hidden, unknown]) == nil,
              "A score requires a reliable measurement")
    try check(FaceRating.score([happy]) == FaceRating.score([unknown, happy, hidden])
              && FaceRating.eyeMean([happy, unknown]) == 0.8, "Missing measurement lowered the score")
    try check(FaceRating.detail([happy]) == "Face · 9/9"
              && FaceRating.detail([happy, happy]) == "Faces · 9/9"
              && FaceRating.detail([unknown]) == "Face –"
              && FaceRating.detail([unknown, happy]) == "Faces · 9/9 · 1 of 2",
              "Face score summary")
    try check(PhotoNotes.extraHints(["Eyes likely open", "Possible smile", "Check eyes",
                                     "Possible backlighting"]) == ["Possible backlighting"],
              "Duplicate face hints from the analysis cache")
    try check(FaceRating.score([happy])! > FaceRating.score([open])!, "Smile did not affect the score")
    try check(FaceRating.score([open]) == FaceRating.score([region(.visibleOpen, 0.8, 0.5)]),
              "Neutral expression penalized")
    try check((0...2).contains(FaceRating.score([closed])!)
              && (3...6).contains(FaceRating.score([mixed])!), "Smile masked a blink")
    try check(FaceRating.score([happy, closed]) == 5 && FaceRating.score([closed, happy]) == 5
              && FaceRating.detail([happy, closed]).contains("to review"), "Faces weighted unevenly")
    try check(FaceRating.score([happy, region(.closed, 0, face: false)]) == FaceRating.score([happy]),
              "Object counted as a face")
    var soft = happy, sharp = happy, blink = closed, invisible = hidden
    soft.eyeSharpness = 0.18
    sharp.eyeSharpness = 0.92
    blink.eyeSharpness = 1
    invisible.eyeSharpness = 0
    try check(FaceRating.score([soft]) == 9 && FaceRating.score([sharp]) == 9
              && FaceRating.selectionQuality([soft])! < 0.3 && FaceRating.selectionQuality([sharp])! > 0.9
              && FaceRating.score([blink]) == FaceRating.score([closed])
              && FaceRating.score([invisible, sharp]) == FaceRating.score([sharp]),
              "Smile masked blur or sharpness masked a blink")
    var squint = region(.closed, 0.178, 0.869)
    squint.eyeSharpness = 0.125
    squint.sharpness = 0.095
    try check(FaceRating.score([squint]) == 7 && Signal.face([squint]) == .good
              && Signal.focus(squint.sharpness).digits == "0" && Signal.focus(squint.sharpness).level == .warning
              && FaceRating.selectionQuality([squint])! < 0.3
              && FaceRating.score([region(.closed, 0.178, 0.5)])! < 3
              && FaceRating.score([region(.visibleClosed, 0.10, 1)])! < 3
              && FaceRating.score([region(.closed, nil, 1)])! < 3,
              "Squinting, blinking and sharpness confused")
    for step in 0...10 {
        squint.eyeSharpness = Double(step) / 10
        squint.sharpness = Double(step) / 10
        try check(FaceRating.score([squint]) == 7, "Sharpness affected the expression score")
    }
    let cache = try PropertyListEncoder().encode([sharp, soft])
    let pair = try PropertyListDecoder().decode([Region].self, from: cache)
    try check(pair.last?.eyeSharpness == 0.18 && FaceRating.score(pair) == 9,
              "Missing eye sharpness on reload")
    let text = try PropertyListEncoder().encode([happy, unknown, closed])
    let restored = try PropertyListDecoder().decode([Region].self, from: text)
    try check(restored[0].smile == happy.smile && restored[0].eyeValue == happy.eyeValue
              && FaceRating.score(restored) == 5, "Lost cached values")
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
              "Smile in a rotated profile")
    try check(smile(flat, flat) == 0.5 && smile(mouth, []) == nil && smile(mouth, inside, 1.4) == nil
              && smile(mouth, inside, 0.9, 0, 0.35) == nil, "Unreliable lip measurement")
}

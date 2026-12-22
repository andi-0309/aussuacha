import SwiftUI

/// Display only. The proposal and its uncertainty never change the XMP rating.
enum Signal: Equatable {
    case good, promising, check, warning, unavailable

    static func face(_ regions: [Region]) -> Signal {
        faceLevel(FaceRating.score(regions))
    }

    fileprivate static func faceLevel(_ score: Int?) -> Signal {
        guard let score else { return .unavailable }
        switch score {
        case 0...2: return .warning
        case 3...6: return .check
        case 7...9: return .good
        default: return .unavailable
        }
    }

    static func focus(_ value: Double) -> (level: Signal, digits: String) {
        guard let score = RatingScale.digit(value) else { return (.unavailable, "–") }
        return (score < 3 ? .warning : score < 5 ? .check : .good, String(score))
    }

    var background: Color {
        switch self {
        case .good: return Color(red: 0.20, green: 0.93, blue: 0.57)
        case .promising: return Color(red: 0.67, green: 0.89, blue: 0.69)
        case .check: return Color(red: 1.0, green: 0.82, blue: 0.14)
        case .warning: return Color(red: 0.84, green: 0.075, blue: 0.16)
        case .unavailable: return Color(red: 0.25, green: 0.28, blue: 0.34)
        }
    }

    var foreground: Color {
        self == .warning || self == .unavailable ? .white : Color(white: 0.025)
    }
}

/// One scale for the thumbnail, its tooltip and VoiceOver. Only a selected
/// photo earns the checkmark, even when the runner-up scores nine.
private struct SelectionSignal {
    enum Mark: Equatable {
        case digit(Int)
        case checkmark, ellipsis
    }

    let mark: Mark
    let level: Signal
    let help: String

    init(_ prediction: Prediction?) {
        guard let prediction, let score = prediction.selectionScore, (0...10).contains(score) else {
            mark = .ellipsis
            level = .unavailable
            help = "Noch keine KI-Bewertung verfügbar."
            return
        }
        mark = score == 10 ? .checkmark : .digit(score)
        switch score {
        case 0...2: level = .warning
        case 3...6: level = .check
        case 7...9: level = .promising
        default: level = .good
        }
        let label = prediction.keep ? "KI · 1 Stern · Behalten" : "KI \(score) · 0 Sterne · Keine Auswahl"
        help = label + (prediction.uncertain ? " · Unsicher, bitte prüfen" : "")
    }
}

private struct SignalCell<Content: View>: View {
    let level: Signal
    let help: String
    var width: CGFloat = 21
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .foregroundStyle(level.foreground)
            .frame(width: width, height: 21)
            .background(level.background)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(help))
            .help(Text(help))
    }
}

struct FaceScoreGlyph: View {
    let score: Int

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "faceid").font(.system(size: 11, weight: .bold))
            Text(String(score)).font(.system(size: 13, weight: .heavy, design: .rounded)).monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("Gesicht · \(score)/9")
    }
}

private struct FaceScoreCell: View {
    let regions: [Region]
    let score: Int

    var body: some View {
        SignalCell(level: .faceLevel(score), help: FaceRating.detail(regions), width: 29) {
            FaceScoreGlyph(score: score)
        }
    }
}

extension View {
    fileprivate func signalShape() -> some View {
        clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
    }
}

struct SignalPair: View {
    let shot: Shot
    var descriptionText: String {
        let suggestion = SelectionSignal(shot.prediction).help
        let regions = shot.analysis?.regions ?? []
        guard FaceRating.score(regions) != nil else { return suggestion }
        return suggestion + " · " + FaceRating.detail(regions)
    }

    var body: some View {
        let selection = SelectionSignal(shot.prediction)
        let regions = shot.analysis?.regions ?? []
        HStack(spacing: 0) {
            SignalCell(level: selection.level, help: selection.help, width: 24) {
                switch selection.mark {
                case .digit(let score):
                    Text(String(score)).font(.system(size: 15, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                case .checkmark:
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy))
                case .ellipsis:
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .heavy))
                }
            }
            if let score = FaceRating.score(regions) {
                SignalCell(level: .faceLevel(score), help: FaceRating.detail(regions), width: 24) {
                    Image(systemName: "faceid").font(.system(size: 13, weight: .bold))
                }
                .overlay(alignment: .leading) {
                    Rectangle().fill(.black.opacity(0.22)).frame(width: 1)
                }
            }
        }
        .fixedSize()
        .clipShape(Capsule())
        .compositingGroup()
        .shadow(color: .black.opacity(0.26), radius: 1.5, y: 1)
    }
}

struct RegionSignal: View {
    let region: Region

    private var focusHelp: String {
        let focus = Signal.focus(region.sharpness)
        return focus.level == .unavailable ? "Schärfe –" : "Schärfe \(focus.digits)/9"
    }

    var descriptionText: String {
        guard region.face else { return focusHelp }
        return FaceRating.detail([region]) + " · " + focusHelp
    }

    var body: some View {
        let focus = Signal.focus(region.sharpness)
        let score = FaceRating.score([region])
        VStack(spacing: 1) {
            if let score {
                FaceScoreCell(regions: [region], score: score)
            }
            SignalCell(level: focus.level, help: focusHelp, width: region.face ? 29 : 23) {
                HStack(spacing: 2) {
                    if region.face {
                        Image(systemName: "scope").font(.system(size: 10, weight: .bold))
                    }
                    Text(focus.digits).font(.system(size: 13, weight: .heavy, design: .rounded)).monospacedDigit()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            }
        }
        .fixedSize()
        .signalShape()
    }
}

func runSignalTests(_ directory: URL) throws {
    func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw GalleryError.message("Bildsignale – " + message) }
    }
    func region(_ status: EyeStatus, face: Bool = true) -> Region {
        Region(rect: .zero, face: face, sharpness: 0.75, eyes: status.rawValue, hint: "Klare Details")
    }
    let object = region(.unavailable, face: false)
    try check(Signal.face([]) == .unavailable && Signal.face([object]) == .unavailable, "Kein Gesicht")
    try check(
        Signal.face([region(.unavailable)]) == .unavailable && Signal.face([region(.uncertain)]) != .good
            && Signal.face([region(.mixed)]) != .good,
        "Ungeklärte Augen als grün markiert")
    try check(
        Signal.faceLevel(nil) == .unavailable && Signal.faceLevel(-1) == .unavailable
            && Signal.faceLevel(10) == .unavailable, "Fehlende oder ungültige Gesichtsnote")
    let faceLevels: [Signal] = [
        .warning, .warning, .warning, .check, .check, .check, .check, .good, .good, .good,
    ]
    for (number, level) in faceLevels.enumerated() {
        try check(Signal.faceLevel(number) == level, "Gesichtsampel für \(number) von 9")
    }
    var p = Prediction(stars: 1, best: true, keep: true, reason: "", generalStars: 1, generalBest: true)
    try check(
        SelectionSignal(nil).level == .unavailable && SelectionSignal(nil).mark == .ellipsis,
        "Fehlender Vorschlag")
    let keep = SelectionSignal(p)
    try check(
        keep.level == .good && keep.mark == .checkmark && keep.help == "KI · 1 Stern · Behalten",
        "Empfehlung als grüner Haken")
    p.uncertain = true
    let uncertain = SelectionSignal(p)
    try check(
        uncertain.level == .good && uncertain.mark == .checkmark && uncertain.help.contains("Unsicher"),
        "Unsicheres Behalten")
    p.keep = false
    p.stars = 0
    try check(SelectionSignal(p).mark == .ellipsis, "Fehlender Wert als Null angezeigt")
    p.alternativeScore = 9
    try check(
        SelectionSignal(p).level == .promising && SelectionSignal(p).help.contains("Unsicher"),
        "Unsicherheit ändert die Ampel")
    p.uncertain = false
    let levels: [Signal] = [
        .warning, .warning, .warning, .check, .check, .check, .check, .promising, .promising, .promising,
    ]
    for (score, expected) in levels.enumerated() {
        p.alternativeScore = score
        let value = SelectionSignal(p)
        try check(
            value.level == expected && value.mark == .digit(score)
                && value.help == "KI \(score) · 0 Sterne · Keine Auswahl",
            "KI-Ampel für \(score) von 9")
    }
    let scale = (0...100).compactMap { RatingScale.digit(Double($0) / 100) }
    try check(scale.count == 101 && scale == scale.sorted() && Set(scale) == Set(0...9),
              "Durchgängige Bewertung von 0 bis 9")
    try check(Signal.focus(0).digits == "0" && Signal.focus(1).digits == "9", "Schärfeskala")
    try check(Signal.focus(0.75).digits == "7" && Signal.focus(.nan).level == .unavailable, "Schärfewert")
    try check(
        Signal.focus(0.29).level == .warning && Signal.focus(0.3).level == .check
            && Signal.focus(0.5).level == .good, "Schärfeschwellen")
}

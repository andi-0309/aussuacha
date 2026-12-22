import Foundation

func runLearningTests(_ directory: URL) throws {
    let path = directory.appendingPathComponent("Lernprobe-" + UUID().uuidString)
    let learner = Learner(directory: path)
    func check(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw NSError(domain: "Lerntest", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
    func pair(_ folder: String, _ index: Int) -> [Sample] {
        let series = folder + "-" + String(index)
        return [
            Sample(id: series + "A", folder: folder, series: series, features: [0.87, 0.9, 0.15], score: 0.71),
            Sample(id: series + "B", folder: folder, series: series, features: [0.80, 0.9, 0.90], score: 0.65),
        ]
    }
    func decide(_ pair: [Sample]) throws {
        let p = learner.predict(pair)
        var actions: [String: Decision?] = [:]
        for (i, sample) in pair.enumerated() {
            actions[sample.id] = Decision(sample: sample, prediction: p[sample.id]!, verdict: .manual, stars: i)
        }
        try learner.update(actions)
    }
    let test = pair("Test", 1)
    let first = learner.predict(test)
    try check(first[test[0].id]?.best == true && first.count == 2, "Allgemeine Auswahl fehlt.")
    try check(
        first[test[0].id]?.stars == 1 && first[test[1].id]?.stars == 0,
        "Kalte Vorauswahl muss den Serienfavoriten bevorzugen.")
    try check(first[test[0].id]?.selectionScore == 10 && first[test[1].id]?.selectionScore == 8,
              "Abstand zum Serienfavoriten falsch.")
    let encoded = try JSONEncoder().encode(first)
    let restored = try JSONDecoder().decode([String: Prediction].self, from: encoded)
    try check(restored[test[1].id]?.selectionScore == 8, "Anzeigewert nach Neustart fehlt.")
    var tied = test
    tied[1].score = tied[0].score
    tied[1].features = tied[0].features
    let tie = learner.predict(tied).values.compactMap(\.selectionScore).sorted()
    try check(tie == [9, 10], "Gleichwertige Alternative erhielt einen zweiten Haken.")
    tied[1].score = 0.35
    try check(learner.predict(tied)[tied[1].id]?.selectionScore == 3, "Alternative allein wegen Rang rot.")
    tied[1].score = 0.12
    try check(learner.predict(tied)[tied[1].id]?.selectionScore == 0, "Schwache Aufnahme zu hoch.")
    var softPortraits = test
    for i in softPortraits.indices {
        softPortraits[i].bestFaceFocus = 0.23
        softPortraits[i].score = 0.90
    }
    try check(learner.predict(softPortraits).values.allSatisfy { !$0.keep && $0.generalStars == 0 },
              "Alle Gesichter unscharf, trotzdem Serienvorschlag.")
    try check(learner.predict([softPortraits[0]]).values.allSatisfy { !$0.keep },
              "Unscharfes Einzelporträt durch guten Bildaufbau ausgewählt.")
    softPortraits[1].bestFaceFocus = 0.75
    try check(learner.predict(softPortraits)[softPortraits[1].id]?.keep == true,
              "Scharfes Hauptmotiv ignoriert.")
    var lastScore = -1
    var previous = 0.0
    for i in 0...100 {
        let s = Sample(id: "Einzel", folder: "Start", series: "Einzel", features: [], score: Double(i) / 100)
        let p = learner.predict([s])[s.id]!
        try check(
            p.strength > previous && p.strength < 1 && p.strength == p.generalStrength,
            "Starke Bilder verlieren ihre Reihenfolge.")
        let score = p.selectionScore ?? -1
        try check((0...10).contains(score) && score >= lastScore && (score == 10) == p.keep,
                  "Skala und Auswahl widersprechen sich.")
        lastScore = score
        previous = p.strength
        try check(p.stars == (p.keep ? 1 : 0) && p.generalStars == p.stars, "Mehr als ein Stern vorgeschlagen.")
    }
    func burst(_ quality: Double) -> [Sample] {
        (0..<12).map { i in
            var f = [Double](repeating: 0.5, count: 26)
            f[1] = 0.95
            f[2] = 0.12
            f[8] = 1.0
            return Sample(id: String(i), folder: "Fest", series: "Serie", features: f, score: quality)
        }
    }
    var group = burst(0.94)
    let identical = learner.predict(group)
    try check(
        identical.values.filter(\.keep).count == 1 && identical["0"]?.keep == true,
        "Identische Zwölferserie muss genau einen Vorschlag ergeben.")
    try check(learner.predict(burst(0.19)).values.allSatisfy { !$0.keep }, "Schwache Serie aufgefüllt.")
    for i in 1...4 {
        group[i].score -= Double(i) * 0.02
        group[i].features[2] = 0.85
    }
    let expressions = learner.predict(group)
    try check(
        Set(expressions.filter { $0.value.keep }.keys) == ["0", "1"],
        "Zweiter Ausdruck fehlt oder mehr als zwei Bilder gewählt.")
    var alternatives = burst(0.86)
    for i in 1..<alternatives.count {
        alternatives[i].score = i == 1 ? 0.72 : 0.71
        alternatives[i].features[2] = 0.7
    }
    let selected = learner.predict(alternatives)
    try check(selected["0"]?.keep == true && selected["1"]?.keep == true && selected["2"]?.selectionScore == 9,
              "Nahezu gleiche Aufnahme der zweiten Variante abgewertet.")
    group = burst(0.85)
    for i in 10..<26 { group[3].features[i] = i.isMultiple(of: 2) ? 0.25 : 0.85 }
    for i in 10..<26 { group[1].features[i] = 0.75 }
    let layout = learner.predict(group)
    try check(
        Set(layout.filter { $0.value.keep }.keys) == ["0", "3"],
        "Andere Komposition mit Belichtungsreihe verwechselt.")
    group[3].score = 0.67
    try check(learner.predict(group).values.filter(\.keep).count == 1, "Schwache Zweitvariante übernommen.")
    try check(learner.decision(test[0].id) == nil, "Vorschlag fälschlich als Entscheidung gespeichert.")

    for i in 0..<12 { try decide(pair("Training", i)) }
    let later = learner.predict(test)
    try check(
        later[test[1].id]?.best == true && later[test[1].id]?.generalBest == false,
        "Übertragung der Ausdruckspräferenz auf den nächsten Ordner fehlt.")
    try decide(test)
    try check(learner.summary.contains("persönlich 1 von 1"), "Vergleich mit eingefrorenem Modell fehlt.")
    try check(learner.summary.contains("Auswahl allgemein 2, persönlich 0"), "Auswahlfehler falsch gezählt.")
    try check(learner.summary.contains("zu wenig"), "Kleine Stichprobe nicht markiert.")
    let loaded = Learner(directory: path)
    try check(
        loaded.decision(test[1].id)?.stars == 1 && loaded.summary == learner.summary, "Lernspeicher weicht ab.")

    let blank = Sample(id: "Null", folder: "Test", series: "einzeln", features: [], score: 0.1)
    let p = learner.predict([blank])[blank.id]!
    try check(p.stars == 0 && !p.keep && !p.best, "Null-Stern-Vorschlag fehlt.")
    let accept = Decision(sample: blank, prediction: p, verdict: .confirmed, stars: 0)
    try learner.update([blank.id: accept])
    try check(learner.decision(blank.id)?.stars == 0, "Bestätigte Null fehlt.")
    let decline = Decision(sample: blank, prediction: p, verdict: .rejected, stars: -1)
    try learner.update([blank.id: decline])
    try check(learner.predict([blank])[blank.id]?.uncertain == true, "Ablehnung nicht berücksichtigt.")
    try learner.update([blank.id: nil, test[1].id: nil])
    try check(
        learner.decision(blank.id) == nil && learner.predict([blank])[blank.id]?.uncertain == false,
        "Rückgängig entfernt Ablehnung nicht.")
    try check(!learner.summary.contains("Serientreffer allgemein"), "Unvollständige Serie zählt zum Test.")
    try learner.reset()
    let fresh = Learner(directory: path)
    try check(
        fresh.decision(test[0].id) == nil && fresh.predict(test)[test[0].id]?.best == true, "Reset unvollständig."
    )

    // A manually marked highlight still counts as a keep, even when a
    // 1-star suggestion is promoted to 2 or 3 for the wedding couple.
    let ref = Sample(id: "Start", folder: "Start", series: "Start", features: [], score: 0.60)
    let start = fresh.predict([ref])[ref.id]!
    try fresh.update([ref.id: Decision(sample: ref, prediction: start, verdict: .manual, stars: 1)])
    var actions: [String: Decision?] = [:]
    for n in 1...5 {
        let s = Sample(id: "H-\(n)", folder: "Hochzeit", series: "H-\(n)", features: [], score: 0.76)
        let p = fresh.predict([s])[s.id]!
        actions[s.id] = Decision(sample: s, prediction: p, verdict: .manual, stars: n)
    }
    try fresh.update(actions)
    try check(
        fresh.summary.contains("Auswahl allgemein 0, persönlich 0"),
        "Höhere Sterne falsch verglichen.")
    try check(fresh.predict([ref])[ref.id]!.strength > start.strength, "Positive Entscheidung wirkungslos.")
    let reopened = Learner(directory: path)
    try check(
        reopened.decision("H-3")?.stars == 3 && reopened.decision("H-2")?.prediction.stars == 1
            && reopened.summary == fresh.summary, "Hochzeitsbewertungen nach Neustart falsch.")
    try fresh.reset()
    for i in 0..<12 {
        let group = pair("Highlight", i)
        let p = fresh.predict(group)
        try fresh.update([
            group[0].id: Decision(sample: group[0], prediction: p[group[0].id]!, verdict: .manual, stars: 1),
            group[1].id: Decision(sample: group[1], prediction: p[group[1].id]!, verdict: .manual, stars: 3),
        ])
    }
    let highlights = fresh.predict(test)
    try check(
        highlights[test[1].id]?.best == true && highlights.values.allSatisfy { $0.stars <= 1 },
        "Highlight als schwaches Signal für die Reihenfolge fehlt.")

    // Completing a folder can produce many implicit negatives, while even
    // the only positive may be a confirmation rather than a manual digit.
    try fresh.reset()
    let subject = Sample(id: "Solo", folder: "Fest", series: "Solo", features: [], score: 0.82)
    let base = fresh.predict([subject])[subject.id]!
    let accepted = Decision(sample: subject, prediction: base, verdict: .confirmed, stars: 1)
    var selection = [subject.id: accepted]
    for i in 0..<1000 {
        var sample = subject
        sample.id = "Bild-\(i)"
        sample.series = sample.id
        selection[sample.id] = Decision(sample: sample, prediction: base, verdict: .unselected, stars: 0)
    }
    let ids = Set(selection.keys)
    try fresh.applySelection(selection, folder: "Fest", considered: ids)
    let after = fresh.predict([subject])[subject.id]!
    try check(after.strength > base.strength, "Nichtauswahl überstimmt den bestätigten Favoriten.")
    try check(fresh.summary.contains("1000 gesehen und nicht ausgewählt"), "Nichtauswahl fehlt im Bericht.")
    let batch = Learner(directory: path)
    try check(batch.summary == fresh.summary, "Ordnerauswahl nach Neustart verändert.")
    var changed = accepted
    changed.prediction.reason = "Neue Prognose"
    changed.prediction.stars = 0
    changed.prediction.keep = false
    func select(_ decision: Decision) throws {
        try batch.applySelection([subject.id: decision], folder: "Fest", considered: [subject.id])
    }
    try select(changed)
    try check(batch.decision(subject.id)?.prediction.stars == 1, "Neue Prognose hat die alte überschrieben.")
    changed.prediction.seriesSize = 2
    try select(changed)
    try check(batch.decision(subject.id)?.prediction.seriesSize == 2, "Neue Seriengröße übergangen.")
    changed.sample.series = "Andere Serie"
    try select(changed)
    try check(batch.decision(subject.id)?.sample.series == "Andere Serie", "Neue Zuordnung übergangen.")
    changed.verdict = .manual
    try select(changed)
    try check(batch.decision(subject.id)?.verdict == .manual, "Manuelle Bewertung übergangen.")
    changed.stars = 3
    try select(changed)
    try check(batch.decision(subject.id)?.stars == 3, "Neue Sterne übergangen.")
    changed.verdict = .rejected
    changed.stars = -1
    try select(changed)
    changed.prediction.stars = 1
    try select(changed)
    try check(batch.decision(subject.id)?.prediction.stars == 1, "Geänderte Ablehnung übergangen.")
    try batch.applySelection([:], folder: "Fremd", considered: ids)
    try check(batch.decision(subject.id) != nil, "Fremder Ordner gelöscht.")
    try batch.applySelection([subject.id: accepted], folder: "Fest", considered: ["Bild-0"])
    try check(
        batch.decision("Bild-0") == nil && batch.decision(subject.id)?.verdict == .rejected
            && batch.decision("Bild-1")?.verdict == .unselected, "Teilmenge falsch abgeglichen.")
    changed = accepted
    changed.verdict = .unselected
    var refused = false
    do {
        try batch.applySelection([subject.id: changed], folder: "Fest", considered: [subject.id, "Bild-1"])
    } catch { refused = true }
    try check(refused && batch.decision("Bild-1") != nil, "Ungültige Nichtauswahl teilweise gespeichert.")
    try batch.applySelection([:], folder: "Fest", considered: ids)
    let empty = Learner(directory: path)
    try check(
        ids.allSatisfy { empty.decision($0) == nil }
            && empty.predict([subject])[subject.id]?.strength == base.strength,
        "Entfernte Auswahl wirkt weiter.")

    // Historical labels are complete series. Keep a prior local decision,
    // skip incomplete or ambiguous sets, and freeze one model per folder.
    let archive = pair("Archiv", 1)
    let incomplete = pair("Archiv", 2)
    let conflict = pair("Archiv", 3)
    let second = pair("Archiv", 4)
    var labels = [archive[0].id: 0, archive[1].id: 3, incomplete[0].id: 1]
    let count = try empty.importHistorical([archive, incomplete, archive], ratings: labels)
    try check(
        count == 2 && empty.decision(archive[1].id)?.stars == 3
            && empty.decision(archive[0].id)?.verdict == .unselected
            && empty.decision(incomplete[0].id) == nil, "Unvollständiger oder doppelter Import.")
    let stale = Learner(directory: path)
    let local = Decision(
        sample: conflict[0], prediction: empty.predict(conflict)[conflict[0].id]!, verdict: .manual, stars: 4)
    try empty.update([conflict[0].id: local])
    for pair in [archive, conflict, second] {
        labels[pair[0].id] = 1
        labels[pair[1].id] = 0
    }
    labels[incomplete[1].id] = -1
    refused = false
    do {
        _ = try stale.importHistorical([second, conflict], ratings: labels)
    } catch { refused = true }
    let current = Learner(directory: path)
    try check(
        refused && current.decision(conflict[0].id)?.stars == 4 && current.decision(second[0].id) == nil,
        "Paralleler Import hat lokale Bewertungen überschrieben oder einen Teilimport hinterlassen.")
    let more = try current.importHistorical([archive, incomplete, conflict, second], ratings: labels)
    try check(
        more == 2 && current.decision(archive[1].id)?.stars == 3 && current.decision(conflict[1].id) == nil
            && current.decision(incomplete[0].id) == nil && current.decision(second[1].id)?.stars == 0,
        "Historischer Import hat eine vorhandene oder ungültige Serie aufgenommen.")
    try check(
        current.decision(second[0].id)?.prediction.strength
            == current.decision(archive[0].id)?.prediction.strength,
        "Nachimport nutzt einen anderen Lernstand desselben Ordners.")
    let saved = Learner(directory: path)
    let repeated = try saved.importHistorical([archive, second], ratings: labels)
    try check(repeated == 0 && saved.summary == current.summary, "Wiederholter Import nach Neustart.")
    var correction = saved.decision(archive[0].id)!
    correction.verdict = .manual
    correction.stars = 2
    try saved.applySelection([archive[0].id: correction], folder: "Archiv", considered: [archive[0].id])
    try check(saved.decision(archive[0].id)?.stars == 2, "Eigene Korrektur nach Import nicht übernommen.")

    // Complete historical bursts, with the three alternatives deliberately
    // shuffled on input. Filters and UI sort order must not become features.
    let seriesPath = directory.appendingPathComponent("Serienlernen-" + UUID().uuidString)
    let style = Learner(directory: seriesPath)
    func sequence(_ n: Int, _ folder: String) -> [Sample] {
        let series = "Trio-\(n)"
        return (0...2).map { i in
            var features = Array(repeating: 0.5, count: 26)
            features[8] = 1
            features[2] = i == 0 ? 0.85 : 0.45
            features[4] = i == 1 ? 0.92 : 0.42
            return Sample(
                id: series + "-\(i)", folder: folder, series: series,
                features: features, score: i == 0 ? 0.754 : 0.75)
        }
    }
    let trios = (0..<215).map { sequence($0, "Alt") }
    let probe = sequence(999, "Neu")
    let prior = style.predict(probe)
    try check(
        prior[probe[0].id]?.best == true && prior.values.filter(\.keep).count == 2,
        "Allgemeine Vergleichsauswahl passt nicht.")
    var reference = [String: Int]()
    for group in trios {
        for item in group { reference[item.id] = item.features[4] > 0.8 ? 1 : 0 }
    }
    let styleCount = try style.importHistorical(trios, ratings: reference)
    let new = style.predict(Array(probe.reversed()))
    try check(
        styleCount == 645 && new[probe[1].id]?.best == true && new[probe[0].id]?.generalBest == true
            && new.values.filter(\.keep).count == 1,
        "Erlernte Bildpräferenz oder Zahl der Varianten falsch.")
    try check(
        style.summary.contains("645") && !style.summary.contains("Test mit"),
        "Historische Trainingsbilder werden als unabhängige Folgeauswahl gemeldet.")
    let reversedTraining = Learner(directory: directory.appendingPathComponent("Umgekehrte-Auswahl"))
    _ = try reversedTraining.importHistorical(trios.map { Array($0.reversed()) }, ratings: reference)
    for order in [probe, Array(probe.reversed()), [probe[1], probe[2], probe[0]]] {
        for trained in [style, reversedTraining] {
            let comparison = trained.predict(order)
            for item in probe {
                let a = new[item.id]!, b = comparison[item.id]!
                try check(a.selectionScore == b.selectionScore && a.best == b.best && a.stars == b.stars
                          && abs(a.strength - b.strength) < 1e-10,
                          "Aufnahmefolge beeinflusst Training oder Auswahl.")
            }
        }
    }
    let noPosition = try JSONSerialization.jsonObject(with: JSONEncoder().encode(probe[0])) as? [String: Any]
    try check(noPosition?["sequence"] == nil, "Aufnahmeposition im Lernspeicher.")
    let withoutStyle = style.predict(probe, personalized: false)
    try check(
        withoutStyle[probe[0].id]?.best == true && withoutStyle.values.filter(\.keep).count == 2
            && style.predict(probe)[probe[1].id]?.best == true, "Vergleich hat Lernstand verändert.")
    let again = Learner(directory: seriesPath)
    try check(
        again.predict(probe)[probe[1].id]?.best == true,
        "Serienpräferenz nach Neustart fehlt.")
    var siblings = probe
    for i in siblings.indices {
        siblings[i].features = probe[1].features
        siblings[i].score = 0.75
        siblings[i].features[1] = i == 1 ? 0.801 : 0.799
    }
    let near = again.predict(siblings)
    try check(near.values.compactMap(\.selectionScore).sorted() == [9, 9, 10],
              "Serienposition oder minimale Augenänderung dominiert nahezu gleiche Bilder.")
    let strengths = near.values.map(\.strength)
    try check(strengths.max()! - strengths.min()! < 0.02, "Haken verfälscht Ähnlichkeit.")
    var weak = probe
    weak[1].score = 0.12
    try check(again.predict(weak)[weak[1].id]?.keep == false, "Reihenfolge verdeckt schweren Qualitätsmangel.")
    // Delete these decisions like a changed selection, including their
    // training contribution. A new prediction must match the cold model.
    try again.applySelection([:], folder: "Alt", considered: Set(reference.keys))
    let cleaned = again.predict(probe)
    try check(
        cleaned[probe[0].id]?.best == true && cleaned.values.filter(\.keep).count == 2
            && !again.summary.contains("645"), "Entfernte Serien wirken weiter.")

    // Typical singleton decisions should not be drowned out by unrelated
    // series preferences. Repeated returns are weaker than manual ratings.
    let oneOff = Learner(directory: directory.appendingPathComponent("Einzel-" + UUID().uuidString))
    var isolated = [[Sample]]()
    var marks = [String: Int]()
    for i in 0..<90 {
        let id = "Solo-\(i)"
        var features = Array(repeating: 0.5, count: 26)
        features[4] = i < 15 ? 0.95 : 0.12
        let single = Sample(id: id, folder: "Einzeln", series: id, features: features, score: 0.64)
        isolated.append([single])
        marks[id] = i < 15 ? 1 : 0
    }
    let soloCount = try oneOff.importHistorical(isolated, ratings: marks)
    let liked = isolated[0]
    let disliked = isolated[89]
    try check(
        soloCount == 90 && oneOff.predict(liked)[liked[0].id]?.keep == true
            && oneOff.predict(disliked)[disliked[0].id]?.keep == false, "Lernen an Einzelbildern fehlt.")
    let singleStrength = oneOff.predict(liked)[liked[0].id]!.strength
    _ = try oneOff.importHistorical(trios, ratings: reference)
    try check(
        oneOff.predict(liked)[liked[0].id]!.strength == singleStrength
            && oneOff.predict(disliked)[disliked[0].id]?.keep == false, "Serien verändern die Einzelbildgrenze.")
}

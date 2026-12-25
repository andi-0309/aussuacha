import AppKit

extension Shot {
    // All face indices (tiles, overlays, hover and keyboard zoom) refer to
    // the same ordered list. Other detected regions only guide initial pan.
    var faceRegions: [Region] { analysis?.regions.filter(\.face) ?? [] }
    var hasFaces: Bool { analysis?.regions.contains(where: \.face) == true }
}

extension Session {
    func focusAfterSelection(_ shot: Shot) {
        hoveredRegion = nil
        if zoom == 0 { manual = nil }
        if manual == nil { trackSubject(shot) }
        sideManual = false
        chooseInspector(for: shot)
    }
    func focusAfterAnalysis(_ shot: Shot) {
        guard selected === shot else { return }
        revealMarks()
        if manual == nil { trackSubject(shot) }
        if !sideManual || sideCenter == nil { chooseInspector(for: shot) }
    }
    // A detected profile still belongs in the face grid even if its eye
    // score is unavailable. Leave a deliberately hidden pane closed.
    private func chooseInspector(for shot: Shot) {
        sideCenter = shot.hasFaces ? nil : subjectPoint(shot)
        sideZoom = 1
        hoveredRegion = nil
    }
    func showFaceGrid() {
        guard selected?.hasFaces == true else { return }
        sideManual = true
        sideCenter = nil
        hoveredRegion = nil
    }
    // Within a group the face order stays spatial. Only the initial jump
    // uses apparent size and proximity to the middle of the frame.
    private func primarySubject(_ shot: Shot) -> (index: Int, point: CGPoint) {
        let faces = shot.faceRegions
        func score(_ r: CGRect) -> CGFloat {
            r.width * r.height * (1 - 0.6 * hypot(r.midX - 0.5, r.midY - 0.5))
        }
        let index = faces.indices.max { score(faces[$0].rect) < score(faces[$1].rect) } ?? 0
        let rect = faces.isEmpty ? shot.analysis?.regions.first?.rect : faces[index].rect
        guard let rect else { return (0, CGPoint(x: 0.5, y: 0.5)) }
        return (index, CGPoint(x: rect.midX, y: rect.midY))
    }
    func subjectPoint(_ shot: Shot) -> CGPoint { primarySubject(shot).point }
    private func trackSubject(_ shot: Shot) {
        let subject = primarySubject(shot)
        regionIndex = subject.index
        center = subject.point
    }
    func focus(_ index: Int) {
        guard let regions = selected?.faceRegions, !regions.isEmpty else { return }
        regionIndex = (index % regions.count + regions.count) % regions.count
        let r = regions[regionIndex].rect
        manual = nil
        center = CGPoint(x: r.midX, y: r.midY)
        if zoom == 0 { zoom = preset }
    }
    func startZoom(auto: Bool, factor: CGFloat) {
        if auto, let s = selected {
            manual = nil
            trackSubject(s)
        } else {
            center = CGPoint(x: 0.5, y: 0.5)
            manual = center
        }
        zoom = factor
    }
    func toggleZoom(auto: Bool = true) {
        if zoom > 0 { zoom = 0 } else { startZoom(auto: auto, factor: preset) }
    }
    func pressSpace(_ time: TimeInterval) {
        // React on key-down. Holding the key only temporarily enters detail.
        momentary = zoom == 0
        spaceDown = time
        toggleZoom()
    }
    func releaseSpace(_ time: TimeInterval) {
        if let down = spaceDown, momentary, time - down >= 0.3 { zoom = 0 }
        spaceDown = nil
        momentary = false
    }
    func resizeDetails(_ newWidth: CGFloat) { detailWidth = min(1800, max(188, newWidth)) }
    func toggleFaces() {
        guard selected?.hasFaces == true else {
            toggleSidePan()
            return
        }
        if inspector && sideCenter == nil {
            inspector = false
        } else {
            inspector = true
            showFaceGrid()
        }
        hoveredRegion = nil
    }
    func toggleSidePan() {
        guard let shot = selected else { return }
        if !shot.hasFaces {
            // Hiding the only available pane must not discard a manual crop
            // or switch back to object tiles while the analysis is pending.
            inspector.toggle()
            if sideCenter == nil { chooseInspector(for: shot) }
        } else if inspector && sideCenter != nil {
            inspector = false
            sideCenter = nil
        } else {
            inspector = true
            sideManual = true
            sideCenter = subjectPoint(shot)
            sideZoom = 1
        }
        hoveredRegion = nil
    }
    func openDetail(at point: CGPoint) {
        inspector = true
        sideCenter = point
        sideZoom = 1
        hoveredRegion = nil
        sideManual = true
    }
    static let zoomSteps: [CGFloat] = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8]
    func stepZoom(_ step: Int) {
        if zoom == 0 {
            startZoom(auto: true, factor: step > 0 ? preset : 0.5)
            return
        }
        if step > 0 {
            zoom = Self.zoomSteps.first { $0 > zoom + 0.001 } ?? 8
        } else {
            zoom = Self.zoomSteps.last { $0 < zoom - 0.001 } ?? 0
        }
    }
}

func runZoomTests(_ directory: URL) throws {
    func check(_ condition: Bool, _ why: String) throws {
        if !condition { throw GalleryError.message("Zoom – " + why) }
    }
    let suite = "de.aussuacha.test." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let test = Session(
        paths: Paths(support: directory.appending(path: "Test"), cache: directory.appending(path: "Cache")),
        prefs: prefs)
    let url = directory.appending(path: "Test.jpg")
    let source = Source(
        root: directory, url: url, sidecar: url.appendingPathExtension("xmp"), id: "test", stamp: "", issue: nil)
    let info = CameraInfo(model: "", date: nil, width: 6000, height: 4000, details: "")
    let regions = [
        CGRect(x: 0.1, y: 0.2, width: 0.07, height: 0.1), CGRect(x: 0.5, y: 0.3, width: 0.2, height: 0.3),
    ].map { Region(rect: $0, face: true, sharpness: 0.6, eyes: "", hint: "") }
    let analysis = Analysis(regions: regions, score: 1, features: [], hints: [], uncertain: false)
    let shot = Shot(Record(source: source, info: info, xmp: XMPState(), analysis: analysis, issue: nil))
    test.selected = shot
    try check(test.showsFilmstrip && test.showsFacePanel && !test.showsPanPanel && test.zoomIs(0),
              "Initial display checks")
    test.photoOnly = true
    try check(!test.showsFilmstrip && !test.showsInspector && !test.showsFacePanel,
              "Hidden panels still appear checked")
    test.photoOnly = false
    test.immersive = true
    try check(!test.showsFilmstrip && test.showsFacePanel, "Full-screen display checks")
    test.pressSpace(2)
    test.releaseSpace(2.1)
    try check(test.zoom == 1 && test.regionIndex == 1, "Main face")
    try check(!test.showsInspector && test.zoomIs(1) && !test.zoomIs(0), "Actual size in full screen")
    test.immersive = false
    test.stepZoom(1)
    test.focus(test.regionIndex + 1)
    try check(test.zoom == 1.5 && test.regionIndex == 0, "Switch faces at a fixed zoom level")
    test.toggleZoom()
    test.pressSpace(5)
    test.releaseSpace(5.4)
    try check(test.zoom == 0, "Hold to zoom")
    let point = CGPoint(x: 0.81, y: 0.24)
    test.openDetail(at: point)
    try check(!test.showsFacePanel && test.showsPanPanel, "Manual crop must check Pan view")
    test.toggleZoom(auto: false)
    try check(test.sideCenter == point && test.center == CGPoint(x: 0.5, y: 0.5), "Independent crops")
    test.manual = point
    test.center = point
    test.focusAfterSelection(shot)
    try check(test.zoom == 1 && test.center == point, "Manual crop while browsing")
    try check(test.inspector && test.sideCenter == nil && test.zoom == 1, "Return to the face list")
    let next = Shot(Record(source: source, info: info, xmp: XMPState(), analysis: nil, issue: nil))
    test.selected = next
    test.focusAfterSelection(next)
    try check(test.sideCenter == CGPoint(x: 0.5, y: 0.5), "Analysis pending")
    try check(test.showsPanPanel && !test.showsFacePanel, "Pending analysis must check Pan view")
    var object = regions[0]
    object.face = false
    var background = object
    background.rect = CGRect(x: 0.3, y: 0.0, width: 0.7, height: 0.9)
    var detail = object
    detail.rect = CGRect(x: 0.6, y: 0.7, width: 0.2, height: 0.1)
    var withoutFaces = analysis
    withoutFaces.regions = [object, background, detail]
    next.analysis = withoutFaces
    test.focusAfterAnalysis(next)
    let target = CGPoint(x: object.rect.midX, y: object.rect.midY)
    try check(!next.hasFaces && next.faceRegions.isEmpty && test.sideCenter == target,
              "Object detection produced face tiles or showed the wrong subject")
    test.startZoom(auto: true, factor: 1)
    test.focus(1)
    try check(test.center == target, "Arrow key jumped to a background object")
    test.showFaceGrid()
    try check(test.sideCenter == target, "Return to the subject view without faces")
    test.toggleFaces()
    try check(!test.inspector, "Period key did not hide the subject panel")
    test.toggleFaces()
    try check(test.inspector && test.sideCenter == target, "Period key opened object tiles")
    test.toggleSidePan()
    try check(!test.inspector, "⌘. did not hide the subject panel")
    test.toggleSidePan()
    try check(test.inspector && test.sideCenter == target, "⌘. opened object tiles")
    next.analysis = analysis
    test.focusAfterAnalysis(next)
    try check(test.sideCenter == nil, "Delayed face detection without an eye score")
    try check(test.showsFacePanel && !test.showsPanPanel, "Face detection must update checkmarks")
    test.openDetail(at: point)
    test.focusAfterAnalysis(next)
    try check(test.sideCenter == point, "Manual crop overwritten")
    test.toggleFaces()
    try check(test.inspector && test.sideCenter == nil, "Manual switch to face list")
    test.toggleFaces()
    next.analysis = withoutFaces
    test.focusAfterSelection(next)
    try check(!test.inspector && test.sideCenter != nil, "Hidden sidebar reopened")
    test.focusAfterAnalysis(shot)
    try check(test.sideCenter != nil, "Analysis of a previous photo changed the view")
    test.openDetail(at: point)
    test.sideZoom = 2
    test.toggleSidePan()
    test.toggleFaces()
    test.showFaceGrid()
    try check(test.inspector && test.sideCenter == point && test.sideZoom == 2,
              "Toggling the panel lost the selected crop")
    var mixed = analysis
    mixed.regions = [background, regions[0], detail, regions[1]]
    next.analysis = mixed
    test.focusAfterAnalysis(next)
    try check(test.sideCenter == point && test.sideZoom == 2, "Delayed analysis overrode manual panning")
    test.toggleFaces()
    try check(next.hasFaces && next.faceRegions.map(\.rect) == regions.map(\.rect) && test.sideCenter == nil,
              "Face and object numbering mismatch")
    test.startZoom(auto: true, factor: 1)
    try check(test.regionIndex == 1 && test.center == test.subjectPoint(shot), "Focused on background instead of main face")
    test.focus(0)
    try check(test.center == target, "Face tile and zoom target differ")
}

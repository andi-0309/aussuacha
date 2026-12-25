import AppKit
import SwiftUI

extension Session {
    func revealMarks() {
        fadeTask?.cancel()
        fadeTask = nil
        if marksHidden { marksHidden = false }
        guard faceMarks, fadeMarks, !photoOnly, selected?.hasFaces == true || comparison?.shot.hasFaces == true else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.fadeTask = nil
            withAnimation(.easeOut(duration: 0.25)) { self.marksHidden = true }
        }
        fadeTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: task)
    }

    func reviewKey(_ time: TimeInterval) {
        if let previous = previousReviewKey, time - previous < 1.4 {
            NSCursor.setHiddenUntilMouseMoves(true)
        }
        previousReviewKey = time
    }

    func endKeyboardReview() {
        if spaceDown != nil { releaseSpace(.infinity) }
        originalKey = nil
        endComparison()
        if previousReviewKey != nil { NSCursor.setHiddenUntilMouseMoves(false) }
        previousReviewKey = nil
        fadeTask?.cancel()
        fadeTask = nil
        marksHidden = false
    }

    func show(_ pass: ReviewPass) {
        if pass == .quality && !query.isCheck {
            beforeCheck = (query, selected?.id)
        }
        if pass != .quality { beforeCheck = nil }
        query.use(pass)
    }

    func toggleCheck() {
        if query.isCheck {
            let previous = beforeCheck
            beforeCheck = nil
            query = previous?.query ?? Query(sort: query.sort, reverse: query.reverse)
            // Restore the starting frame when it still satisfies the old filters.
            if let id = previous?.photo, let original = shots.first(where: { $0.id == id }) {
                updateList(prefer: original)
            }
        } else {
            show(.quality)
        }
    }
}

extension Query {
    var isCheck: Bool { review != .all && review != .missing }
    var viewName: String {
        if review != .all { return review.rawValue }
        return pass?.rawValue ?? "Custom filters"
    }
}

struct ReviewViews: View {
    let model: Session

    var body: some View {
        ForEach(ReviewPass.allCases, id: \.self) { pass in
            if pass == .missing { Divider() }
            Button {
                model.show(pass)
            } label: {
                Label(pass.rawValue, systemImage: model.query.pass == pass ? "checkmark" : pass.symbol)
            }
        }
        Menu("Check by issue") {
            ForEach([ReviewScope.duplicates, .sharper, .eyes, .technical], id: \.self) { scope in
                Button {
                    model.show(.quality)
                    model.query.review = scope
                } label: {
                    if model.query.review == scope { Label(scope.rawValue, systemImage: "checkmark") }
                    else { Text(scope.rawValue) }
                }
            }
        }
        if model.query.isCheck {
            Divider()
            Button("Leave quality check") { model.toggleCheck() }
        }
    }
}

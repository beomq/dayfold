import SwiftUI
import UIKit
import XCTest
@testable import Dayfold

final class AdaptiveHomeTests: XCTestCase {
    func testHomeReadsOnceAcrossInitialActivationAndTemporaryInterruptions() {
        var refresh = HomeRefreshState()
        let initial = refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true)
        XCTAssertTrue(initial.readLocal)
        XCTAssertFalse(initial.refreshCalendar, "The initial month query is already attached to the view")
        for _ in 0..<10 {
            let next = refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true)
            XCTAssertFalse(next.readLocal)
            XCTAssertFalse(next.refreshCalendar)
        }
        refresh.enterBackground()
        let returned = refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true)
        XCTAssertTrue(returned.readLocal)
        XCTAssertTrue(returned.refreshCalendar)
    }

    func testHomeRetriesProtectedDataAndHandlesCalendarChangesWhileInactive() {
        var refresh = HomeRefreshState()
        XCTAssertFalse(refresh.activate(unlocked: false, calendarAccess: true, calendarsSelected: true).readLocal)
        XCTAssertTrue(refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true).readLocal)
        let revoked = refresh.activate(unlocked: true, calendarAccess: false, calendarsSelected: true)
        XCTAssertTrue(revoked.refreshCalendar)
        XCTAssertFalse(revoked.readLocal)
        refresh.calendarChanged = true
        XCTAssertTrue(refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: true).refreshCalendar)
        refresh.enterBackground()
        XCTAssertFalse(refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: false).refreshCalendar)
        refresh.localChanged = true
        XCTAssertTrue(refresh.activate(unlocked: true, calendarAccess: true, calendarsSelected: false).readLocal)
    }

    @MainActor
    func testFoldingKeepsActiveNoteAndInsertionPoint() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let container = UIViewController()
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousKeyWindow?.makeKey()
        }

        let start = Date()
        let event = DayEvent(id: "adaptive-home-note", title: "책 읽기", category: .personal,
                             start: start, end: start.addingTimeInterval(1800), allDay: false,
                             location: "", notes: "책갈피")
        var hasTrailingToolbar = false
        let home = UIHostingController(rootView: AdaptiveTestHome(event: event) { hasTrailingToolbar = $0 })
        container.addChild(home)
        home.traitOverrides.horizontalSizeClass = .regular
        home.view.frame = CGRect(x: 0, y: 0, width: 850, height: 780)
        container.view.addSubview(home.view)
        home.didMove(toParent: container)

        var noteControl: (UIView & UITextInput)?
        try await waitUntil("넓은 홈의 오른쪽 편집 영역에 메모가 나타난다") {
            home.view.layoutIfNeeded()
            noteControl = self.textControl(in: home.view, showing: event.notes)
            guard let noteControl else { return false }
            return noteControl.convert(noteControl.bounds, to: home.view).midX > home.view.bounds.midX
        }
        let note = try XCTUnwrap(noteControl)
        XCTAssertTrue(note.becomeFirstResponder())
        let end = note.endOfDocument
        note.selectedTextRange = note.textRange(from: end, to: end)
        note.insertText("ABC")
        let caret = try XCTUnwrap(note.position(from: note.beginningOfDocument, offset: event.notes.utf16.count + 1))
        note.selectedTextRange = note.textRange(from: caret, to: caret)

        for sizeClass in [UIUserInterfaceSizeClass.compact, .regular] {
            let compact = sizeClass == .compact
            home.traitOverrides.horizontalSizeClass = sizeClass
            home.view.frame.size.width = compact ? 390 : 850
            home.view.setNeedsLayout()
            let direction = compact ? "접힘" : "펼침"
            var geometry = ""
            try await waitUntil("\(direction) 편집 폼 위치 오류. \(geometry)") {
                home.view.layoutIfNeeded()
                geometry = "홈 \(home.view.bounds), 메모 연결 \(note.isDescendant(of: home.view)), 포커스 \(note.isFirstResponder)"
                guard note.isDescendant(of: home.view),
                      let form = sequence(first: note as UIView, next: { $0.superview }).first(where: { $0 is UICollectionView })
                else { return false }
                let formFrame = form.convert(form.bounds, to: home.view)
                let noteFrame = note.convert(note.bounds, to: home.view)
                let expectedLeading = compact ? home.view.safeAreaLayoutGuide.layoutFrame.minX : home.view.bounds.midX
                geometry += ", 폼 \(formFrame), 메모 \(noteFrame), 예상 시작 \(expectedLeading)"
                return abs(formFrame.minX - expectedLeading) <= 2 &&
                    (formFrame.minX...formFrame.maxX).contains(noteFrame.midX)
            }
            let form = try XCTUnwrap(sequence(first: note as UIView, next: { $0.superview }).first { $0 is UICollectionView })
            let formFrame = form.convert(form.bounds, to: home.view)
            if compact && !hasTrailingToolbar {
                XCTAssertLessThan(home.view.bounds.maxX - formFrame.maxX, 44, "시스템 오른쪽 열이 없는 좁은 화면에서는 편집기가 전체 폭을 사용한다")
            } else {
                let noteFrame = note.convert(note.bounds, to: home.view)
                let lastEditableX = home.view.bounds.maxX - 44
                XCTAssertLessThanOrEqual(noteFrame.maxX, lastEditableX,
                                         "메모 \(noteFrame), 허용 오른쪽 끝 \(lastEditableX), 폼 \(formFrame), 안전 영역 \(home.view.safeAreaInsets)")
            }
            XCTAssertTrue(note.isFirstResponder)
            XCTAssertEqual(text(in: note), event.notes + "ABC")
            let selection = try XCTUnwrap(note.selectedTextRange)
            XCTAssertTrue(selection.isEmpty)
            XCTAssertEqual(note.offset(from: note.beginningOfDocument, to: selection.start), event.notes.utf16.count + 1)
        }

        note.insertText("!")
        XCTAssertEqual(text(in: note), event.notes + "A!BC")
    }

    @MainActor
    private func text(in control: UITextInput) -> String? {
        guard let range = control.textRange(from: control.beginningOfDocument, to: control.endOfDocument) else { return nil }
        return control.text(in: range)
    }

    @MainActor
    private func textControl(in view: UIView, showing value: String) -> (UIView & UITextInput)? {
        if let control = view as? (UIView & UITextInput), control.canBecomeFirstResponder, text(in: control) == value {
            return control
        }
        for child in view.subviews {
            if let control = textControl(in: child, showing: value) { return control }
        }
        return nil
    }

    @MainActor
    private func waitUntil(_ description: @autoclosure () -> String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard .now < deadline else {
                XCTFail(description())
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(25))
        }
    }
}

private struct AdaptiveTestHome: View {
    let event: DayEvent
    let reportTrailingToolbar: (Bool) -> Void
    @Environment(\.self) private var environment

    private var hasTrailingToolbar: Bool {
        if #available(iOS 27.1, *) { return environment.toolbarVerticalEdge == .trailing }
        return false
    }

    var body: some View {
        DayfoldHome(editing: event)
            .onChange(of: hasTrailingToolbar, initial: true) { _, trailing in reportTrailingToolbar(trailing) }
    }
}

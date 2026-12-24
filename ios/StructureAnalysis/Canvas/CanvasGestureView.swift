import SwiftUI
import UIKit

/// 畫布的手勢層。用 UIKit 辨識器才能可靠區分單指、雙指與同時縮放平移。
struct CanvasGestureView: UIViewRepresentable {
    let editor: EditorState
    let reduceMotion: Bool
    let accessibilityLabel: String
    let accessibilityValue: String

    func makeUIView(context: Context) -> CanvasTouchView { CanvasTouchView(editor: editor) }

    func updateUIView(_ view: CanvasTouchView, context: Context) {
        view.editor = editor
        view.reduceMotion = reduceMotion
        view.accessibilityLabel = accessibilityLabel
        view.accessibilityValue = accessibilityValue
        // 點兩下符合視窗只在不會新增東西的情況下辨識，其他工具的單點才不會被當成一組。
        view.doubleTap.isEnabled = editor.isResults || editor.tool == .select
    }
}

final class CanvasTouchView: UIView, UIGestureRecognizerDelegate {
    var editor: EditorState
    var reduceMotion = false
    let doubleTap = UITapGestureRecognizer()
    private let twoFingerPan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let oneFingerPan = UIPanGestureRecognizer()
    /// 單指拖曳上一次的位置。由按下的瞬間開始，因為辨識器要移動一段距離才會啟動，那時已經離開節點了。
    private var lastLocation = CGPoint.zero

    init(editor: EditorState) {
        self.editor = editor
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityIdentifier = "canvas"

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.addTarget(self, action: #selector(handleDoubleTap))
        oneFingerPan.addTarget(self, action: #selector(handlePan))
        oneFingerPan.maximumNumberOfTouches = 1
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.allowedScrollTypesMask = .all
        twoFingerPan.addTarget(self, action: #selector(handleTwoFingerPan))
        pinch.addTarget(self, action: #selector(handlePinch))
        for recognizer in [tap, doubleTap, oneFingerPan, twoFingerPan, pinch] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if recognizer === oneFingerPan, recognizer.numberOfTouches == 0 { lastLocation = touch.location(in: self) }
        return true
    }

    func gestureRecognizer(_ first: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
        let pair = [first, second]
        if pair.contains(pinch), pair.contains(twoFingerPan) { return true }
        // 第一下立即生效，不必等點兩下逾時。
        return first is UITapGestureRecognizer && second is UITapGestureRecognizer
    }

    // MARK: 第一回應者：接收搖晃、三指滑動還原與鍵盤

    override var canBecomeFirstResponder: Bool { true }
    override var undoManager: UndoManager? { editor.canEdit ? editor.undoManager : nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }

    override var keyCommands: [UIKeyCommand]? {
        let inputs = [
            UIKeyCommand.inputDelete, "\u{8}", UIKeyCommand.inputEscape, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow,
            UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow,
        ]
        return inputs.map {
            let command = UIKeyCommand(input: $0, modifierFlags: [], action: #selector(handleKey))
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    @objc private func handleKey(_ command: UIKeyCommand) {
        switch command.input {
        case UIKeyCommand.inputDelete, "\u{8}": if let selection = editor.selection { editor.delete(selection) }
        case UIKeyCommand.inputEscape: editor.cancel()
        case UIKeyCommand.inputUpArrow: editor.nudge(dx: 0, dy: 1)
        case UIKeyCommand.inputDownArrow: editor.nudge(dx: 0, dy: -1)
        case UIKeyCommand.inputLeftArrow: editor.nudge(dx: -1, dy: 0)
        case UIKeyCommand.inputRightArrow: editor.nudge(dx: 1, dy: 0)
        default: break
        }
    }

    // MARK: 手勢

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        // 先收鍵盤，讓編輯中的欄位提交。
        becomeFirstResponder()
        editor.tap(at: recognizer.location(in: self))
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard editor.viewport.hitTest(recognizer.location(in: self), in: editor.model) == nil else { return }
        if reduceMotion { editor.zoomToFit() } else { withAnimation(.easeInOut(duration: 0.25)) { editor.zoomToFit() } }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            becomeFirstResponder()
            editor.beginDrag(at: lastLocation)
            fallthrough
        case .changed:
            editor.updateDrag(to: location, delta: CGSize(width: location.x - lastLocation.x, height: location.y - lastLocation.y))
            lastLocation = location
        case .ended: editor.endDrag(cancelled: false)
        case .cancelled, .failed: editor.endDrag(cancelled: true)
        default: break
        }
    }

    @objc private func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        editor.pan(by: CGSize(width: translation.x, height: translation.y))
        recognizer.setTranslation(.zero, in: self)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        editor.zoom(by: recognizer.scale, around: recognizer.location(in: self))
        recognizer.scale = 1
    }

    /// VoiceOver 在畫布空白處點兩下時不要憑空新增節點；新增節點請用「輸入座標」。
    override func accessibilityActivate() -> Bool { true }
}

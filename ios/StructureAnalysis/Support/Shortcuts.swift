import UIKit

extension UIApplication {
    /// 有對話框蓋住時，SwiftUI 仍會觸發後面畫面的快速鍵，所以快速鍵的動作都要先檢查。
    var isShowingModal: Bool {
        connectedScenes.contains { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController != nil }
    }

    func performUnlessModal(_ action: () -> Void) {
        if !isShowingModal { action() }
    }
}

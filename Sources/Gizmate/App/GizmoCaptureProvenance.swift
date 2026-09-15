import CoreGraphics
import CryptoKit
import Foundation

/// Captured pixel bytes retain their original display geometry when imported
/// into managed artifact directories. Supplied files have no inferred display.
@MainActor
final class GizmoCaptureProvenance {
    private let capacity: Int
    private var frames: [String: CGRect] = [:]
    private var order: [String] = []
    init(capacity: Int = 64) { self.capacity = max(1, capacity) }

    func remember(image: Data, screenFrame: CGRect) {
        guard screenFrame.origin.x.isFinite, screenFrame.origin.y.isFinite,
              screenFrame.width.isFinite, screenFrame.height.isFinite,
              screenFrame.width > 0, screenFrame.height > 0 else { return }
        let key = digest(image)
        frames[key] = screenFrame
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > capacity { frames.removeValue(forKey: order.removeFirst()) }
    }

    func screenFrame(for image: Data) -> CGRect? { frames[digest(image)] }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

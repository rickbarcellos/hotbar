import Foundation

extension Dismissal {
    public func keepsFileCard(in mode: StayOpen) -> Bool {
        switch self {
        case .outsideClick(inDockBand: false, _): mode.closesOnOutsideClick
        case .pointerLeft: mode.closesWhenPointerLeaves
        case .launch: mode.closesOnLaunch
        default: false
        }
    }
}

public struct TrayLayout: Sendable {
    public static let rowSize = CGSize(width: 544, height: 52)
    public static let cardSize = CGSize(width: 240, height: 52)
    public static let cardIcon = CGRect(x: 42, y: 12, width: 22, height: 28)
    public static let titleGap: CGFloat = 11
    private static let leading: CGFloat = 10
    private static let trailing: CGFloat = 8
    private static let minimumTitle: CGFloat = 96
    public let icon: CGRect
    public let clearX: CGFloat
    public let hintX: CGFloat
    public let titleEnd: CGFloat

    public init(dropX: CGFloat, clearWidth: CGFloat, hintWidth: CGFloat) {
        let width = Self.rowSize.width
        let controlsFirst = dropX > width / 2
        clearX = controlsFirst ? 12 : width - 12 - clearWidth
        hintX = controlsFirst ? clearX + clearWidth + 16 : clearX - 16 - hintWidth
        titleEnd = controlsFirst ? width - Self.trailing : hintX - 12
        let start = controlsFirst ? hintX + hintWidth + 12 : Self.leading
        let end = titleEnd - Self.minimumTitle - Self.titleGap - Self.cardIcon.width
        let x = dropX.rounded() - Self.cardSize.width / 2 + Self.cardIcon.minX
        icon = CGRect(origin: CGPoint(x: min(max(x, start), end), y: Self.cardIcon.minY), size: Self.cardIcon.size)
    }

    public static func rowFrame(attachedTo shelf: CGRect, in visible: CGRect) -> CGRect {
        let left = cardIcon.minX - leading
        let right = cardSize.width - cardIcon.maxX - titleGap - minimumTitle - trailing
        let minX = visible.minX + left
        let maxX = visible.maxX - rowSize.width - right
        let x = minX <= maxX ? min(max(shelf.midX - rowSize.width / 2, minX), maxX) : visible.midX - rowSize.width / 2
        let below = shelf.minY - rowSize.height
        let y = below >= visible.minY ? below : shelf.maxY
        return CGRect(origin: CGPoint(x: x, y: y), size: rowSize)
    }

    public func cardFrame(from row: CGRect, in visible: CGRect) -> CGRect {
        let x = row.minX + icon.minX - Self.cardIcon.minX
        let origin = CGPoint(x: min(max(x, visible.minX), visible.maxX - Self.cardSize.width),
                             y: min(max(row.minY, visible.minY), visible.maxY - Self.cardSize.height))
        return CGRect(origin: origin, size: Self.cardSize)
    }

    public struct Press: Sendable {
        private let start: CGPoint
        private let image: CGRect

        public init(icon: CGRect, point: CGPoint, screenPoint: CGPoint) {
            start = screenPoint
            let grab = icon.contains(point) ? point : CGPoint(x: icon.midX, y: icon.midY)
            image = icon.offsetBy(dx: -grab.x, dy: -grab.y)
        }

        public func lift(at point: CGPoint, screenPoint: CGPoint, threshold: CGFloat) -> CGRect? {
            guard hypot(screenPoint.x - start.x, screenPoint.y - start.y) > threshold else { return nil }
            return image.offsetBy(dx: point.x, dy: point.y)
        }
    }
}

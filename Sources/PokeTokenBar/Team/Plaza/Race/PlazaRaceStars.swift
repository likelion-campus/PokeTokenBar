import Foundation

/// Three stars that circle over the head of a runner who was hit. They are the plaza's own tackle star, drawn at the
/// course's size. Scene coordinates (y up).
@MainActor final class PlazaRaceStars {
    static let turnsPerSecond = 1.5, starShare: CGFloat = 0.3, radiusX: CGFloat = 0.45, radiusY: CGFloat = 0.12
    /// One texture for every race.
    private static let texture = PlazaTexture(PlazaEmoteArt.impactImage(scale: 2))

    let root = PlazaNode()
    private let sprites: [PlazaSprite]

    init() {
        sprites = (0..<3).map { _ in PlazaSprite(texture: Self.texture, size: PlazaEmoteArt.impactSize) }
        for sprite in sprites { root.addChild(sprite) }
        root.isHidden = true
    }

    /// `head` is the middle of the orbit, `width` the runner's width; the stars turn `turnsPerSecond` unless `spins` is false.
    func place(head: CGPoint, width: CGFloat, z: CGFloat, clock: TimeInterval, spins: Bool) {
        root.isHidden = false
        let size = PlazaEmoteArt.impactSize
        let starWidth = width * Self.starShare
        let turn = spins ? Self.turnsPerSecond * clock : 0
        for (i, sprite) in sprites.enumerated() {
            let angle = 2 * Double.pi * (turn + Double(i) / 3)
            sprite.size = CGSize(width: starWidth, height: starWidth * size.height / size.width)
            sprite.position = CGPoint(x: head.x + width * Self.radiusX * CGFloat(cos(angle)),
                                      y: head.y + width * Self.radiusY * CGFloat(sin(angle)))
            sprite.zPosition = sin(angle) > 0 ? z - 0.0005 : z + 0.0005   // the far side of the orbit is behind the head
        }
    }

    func hide() { root.isHidden = true }
}

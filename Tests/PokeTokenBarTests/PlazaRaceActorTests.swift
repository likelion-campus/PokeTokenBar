import XCTest
@testable import PokeTokenBar

@MainActor
final class PlazaRaceActorTests: XCTestCase {
    private let context = PlazaActorContext(worldHeight: 640, cameraPosition: .zero, zoom: 2, backing: 2, viewport: CGSize(width: 960, height: 640))

    private func actor(width: Int = 20, height: Int = 30) -> PlazaActor {
        let a = PlazaActor(name: "A", color: PlazaColor(hex: 0xFFFFFF))
        let image = characterTestImage(width: width, height: height, opaque: [(2, 2)])
        a.setFrames(PlazaCharacterFrames(front: [PlazaFrame(image: image, delay: 0.1)], back: [PlazaFrame(image: image, delay: 0.1)]))
        return a
    }

    private func swim(_ a: PlazaActor, sink: CGFloat) {
        a.place(foot: CGPoint(x: 100, y: 100), pose: PlazaSpriteChoice(useBack: false, flipped: false, bob: 0), in: context,
                swimSink: sink, waterRect: CGRect(x: 0, y: 0, width: 400, height: 400))
    }

    func testAnActorWithoutABoxIsDrawnAsBefore() async {
        let a = actor()
        XCTAssertEqual(a.characterSize, CGSize(width: 30, height: 45))
        XCTAssertEqual(a.fullSpriteHeight, 45)
    }

    func testAFittedActorFillsItsBox() async {
        let a = actor()
        a.fitted = CGSize(width: 64, height: 80)
        XCTAssertEqual(a.characterSize.width, 160.0 / 3, accuracy: 0.01)
        XCTAssertEqual(a.characterSize.height, 80, accuracy: 0.01)
        XCTAssertEqual(a.cameraLift, 40, accuracy: 0.01)
        let shadow = a.groundShadowSize.width
        a.fitted = CGSize(width: 32, height: 40)
        XCTAssertEqual(a.characterSize.height, 40, accuracy: 0.01)
        XCTAssertLessThan(a.groundShadowSize.width, shadow, "the shadow follows the box")
        let wide = actor(width: 60, height: 30)
        wide.fitted = CGSize(width: 64, height: 80)
        XCTAssertEqual(wide.characterSize.width, 64, accuracy: 0.01)
        XCTAssertEqual(wide.characterSize.height, 32, accuracy: 0.01)
        a.fitted = nil
        XCTAssertEqual(a.characterSize, CGSize(width: 30, height: 45))
    }

    func testAFittedActorThatSwimsShowsTheSameShareAsAnUnfittedOne() async {
        let plain = actor(), fitted = actor()
        fitted.fitted = CGSize(width: 60, height: 90)   // twice the plaza's size
        swim(plain, sink: 15); swim(fitted, sink: 30)
        XCTAssertEqual(fitted.visibleSpriteHeight / fitted.fullSpriteHeight, plain.visibleSpriteHeight / plain.fullSpriteHeight, accuracy: 0.001)
    }

    func testAPitShowsNoRipple() async {
        let a = actor()
        a.showsSwimRing = false
        swim(a, sink: 15)
        XCTAssertFalse(a.isSwimRingVisible)
        XCTAssertLessThan(a.visibleSpriteHeight, a.fullSpriteHeight, "the body is still cut")
        let b = actor()
        swim(b, sink: 15)
        XCTAssertTrue(b.isSwimRingVisible)
    }

    func testThreeStarsCircleTheHead() async {
        let stars = PlazaRaceStars()
        XCTAssertTrue(stars.root.isHidden)
        let head = CGPoint(x: 200, y: 300)
        stars.place(head: head, width: 100, z: 5, clock: 0, spins: true)
        XCTAssertFalse(stars.root.isHidden)
        let first = stars.root.children.map(\.position)
        XCTAssertEqual(first.count, 3)
        XCTAssertEqual(first[0].x, 245, accuracy: 0.01)
        XCTAssertEqual(first[1].x, 200 - 22.5, accuracy: 0.01)   // 120 degrees
        XCTAssertEqual(first[1].y, 300 + 12 * sin(2 * .pi / 3), accuracy: 0.01)
        stars.place(head: head, width: 100, z: 5, clock: 1.0 / 6, spins: true)
        let later = stars.root.children.map(\.position)
        XCTAssertEqual(later[0].x, 200, accuracy: 0.01)         // a quarter turn: straight above, at the back
        XCTAssertEqual(later[0].y, 312, accuracy: 0.01)
        XCTAssertLessThan(stars.root.children[0].zPosition, 5)
        XCTAssertGreaterThan(stars.root.children[2].zPosition, 5)   // the third is at 330 degrees: in front
        XCTAssertEqual(try? XCTUnwrap(stars.root.children[0] as? PlazaSprite).size.width ?? 0, 30)
        stars.place(head: head, width: 100, z: 5, clock: 7, spins: false)
        let a = stars.root.children.map(\.position)
        stars.place(head: head, width: 100, z: 5, clock: 9, spins: false)
        XCTAssertEqual(a, stars.root.children.map(\.position))
        stars.hide()
        XCTAssertTrue(stars.root.isHidden)
    }
}

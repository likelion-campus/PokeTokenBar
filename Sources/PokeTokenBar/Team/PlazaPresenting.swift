import Foundation

/// What `TeamRuntime` asks of the plaza window. The shared `PlazaWindowController` conforms (its window is the platform's
/// `PlazaWindowShell`); the shared runtime holds only this protocol.
@MainActor protocol PlazaPresenting: AnyObject {
    var onFocusEnd: ((PlazaFocusEnd) -> Void)? { get set }
    var isFocusing: Bool { get }
    func stopDance(memberID: String)
    func showTackle(from sender: String, on target: String?, tiles: Int)
    func showMimicTackle(from sender: String, on target: String?)
    func showMimicFound(from sender: String, finder: String?)
    func showSnowball(from sender: String, on target: String?, tiles: Int, direction: PlazaDirection?)
    func showJump(memberID: String, iceBreak b: PlazaIceBreak?)
    func showGroupPhoto(from memberID: String)
    func showPickup(from memberID: String, slot: Int)
    func showFirework(memberID: String, style: String?)
    func showDance(memberID: String, style: String?, since: Date?)
    func showDecoyFound(from sender: String, copied: String?)
    func showDecoyTackle(from sender: String, on target: String?)
    func showPull(from sender: String, on target: String?)
    func showDrag(from sender: String, on target: String?, tiles: Int)
    func showTreeShake(from sender: String, level: Int, drop: ItemKind?)
    func showFortune(memberID: String, draw: PlazaFortuneDraw)
    func showDecoyJump(from sender: String)
    func showPray(memberID: String)
    func showEmote(memberID: String, kind: TeamEmoteKind, alsoOver other: String?, overDecoy: Bool)
    func showChat(memberID: String, text: String, isLoud: Bool)
    func showDraw(from sender: String, _ draw: TeamDraw)
    func showRace(from sender: String, _ signal: PlazaRaceSignal)
    func showPaint(from sender: String, _ note: PlazaPaintNote)
    func showBigEvent(_ e: TeamEvent)
    func applySchedule()
    func endFocusSilently()
    func closeIfOpen()
    func endFocusIfDue()
}

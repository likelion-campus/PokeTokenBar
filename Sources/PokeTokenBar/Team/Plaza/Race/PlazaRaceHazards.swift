import Foundation

extension PlazaRace {
    static let logEvery = 3000, logSpeed = 3.5, logGap = 5, logWidth = 3   // ms, tiles a second, columns, columns
    static let ballEvery = 2000, ballSpeed = 8.0
    static let doorEvery = 2500, doorWarning = 500
    static let rollSpeed = 6.0, rollRows = 12   // tiles a second, rows
}

/// Where the moving hazards are, as functions of the time since the start (ms) alone, so every PC agrees.
enum PlazaRaceHazards {
    struct LogRow: Equatable { var y: Double; var gap: Int }
    /// A wave of a hill: the hill's index in `course.logHills` and the wave's number.
    struct LogWave: Hashable, Sendable { var hill: Int; var wave: Int }
    enum Hit: Equatable { case log(hill: Int, wave: Int), ball(PlazaDirection) }
    /// A big log rolled by a runner: its top is on `row` at `start` (ms on my own clock).
    struct Roll: Equatable, Sendable { var start: Int; var row: Int; var columns: ClosedRange<Int> }

    /// The big log a runner on `tile` rolls at `ms`: it leaves the row right behind free and covers the whole lane from two rows below.
    static func bigLog(from tile: TilePoint, at ms: Int) -> Roll {
        Roll(start: ms, row: tile.y + 2, columns: 0...PlazaRace.columns - 1)
    }

    /// A roll's top in rows, or nil before it starts, `rollRows` rows on, or past the course's `rows`.
    static func rollY(_ r: Roll, at ms: Int, rows: Int) -> Double? {
        guard ms >= r.start else { return nil }
        let y = Double(r.row) + Double(ms - r.start) * PlazaRace.rollSpeed / 1000
        return y < Double(r.row + PlazaRace.rollRows) && y < Double(rows) ? y : nil
    }

    // MARK: where things are

    /// Every wave on its hill at `ms`, oldest first. Wave `w` enters at `phase + logEvery·w` with `gaps[w mod 8]`.
    static func logs(_ hill: PlazaRaceCourse.LogHill, at ms: Int) -> [LogRow] {
        let newest = floorDiv(ms - hill.phase, PlazaRace.logEvery)
        let rollMs = Int(ceil(Double(hill.rows.count) / PlazaRace.logSpeed * 1000))   // how long a wave stays on the hill
        let oldest = floorDiv(ms - hill.phase - rollMs, PlazaRace.logEvery) + 1
        return stride(from: oldest, through: newest, by: 1).compactMap { w in
            let y = Double(hill.rows.lowerBound) + Double(ms - hill.phase - PlazaRace.logEvery * w) * PlazaRace.logSpeed / 1000
            return y < Double(hill.rows.upperBound) ? LogRow(y: y, gap: hill.gaps[floorMod(w, hill.gaps.count)]) : nil
        }
    }

    /// The ball's centre in columns, or nil between shots. It leaves the cannon's tile centre and is gone once the centre is off the lane.
    static func ball(_ cannon: PlazaRaceCourse.Cannon, at ms: Int) -> Double? {
        let age = floorMod(ms - cannon.phase, PlazaRace.ballEvery)
        let x = Double(cannon.tile.x) + 0.5 + sign(cannon) * Double(age) * PlazaRace.ballSpeed / 1000
        return x >= 0 && x < Double(PlazaRace.columns) ? x : nil
    }

    static func openDoors(_ gate: PlazaRaceCourse.Gate, at ms: Int) -> Set<Int> {
        gate.openings[floorMod(floorDiv(ms + gate.phase, PlazaRace.doorEvery), gate.openings.count)]
    }

    /// True in the last `doorWarning` ms of each opening.
    static func doorsAboutToChange(_ gate: PlazaRaceCourse.Gate, at ms: Int) -> Bool {
        floorMod(ms + gate.phase, PlazaRace.doorEvery) >= PlazaRace.doorEvery - PlazaRace.doorWarning
    }

    static func isClosedDoor(_ course: PlazaRaceCourse, _ p: TilePoint, at ms: Int) -> Bool {
        course.gates.contains { gate in
            gate.row == p.y && (0...2).contains { door in
                PlazaRaceCourse.doorColumns(door).contains(p.x) && !openDoors(gate, at: ms).contains(door)
            }
        }
    }

    // MARK: what they hit

    /// Whether wave `w` has rolled off its hill by `ms`.
    static func hasLeft(_ w: LogWave, course: PlazaRaceCourse, at ms: Int) -> Bool {
        let hill = course.logHills[w.hill]
        return ms >= hill.phase + PlazaRace.logEvery * w.wave + Int(ceil(Double(hill.rows.count) / PlazaRace.logSpeed * 1000))
    }

    /// What reached `tile` after `from` and up to `to`, apart from the waves in `skipping` (those a runner in the air cleared). Swept, so a
    /// slow frame lets nothing pass through a runner.
    static func hit(_ course: PlazaRaceCourse, tile: TilePoint, from: Int, to: Int, skipping: Set<LogWave> = []) -> Hit? {
        let lo = max(from + 1, 0)           // nothing moves before the start
        guard lo <= to else { return nil }
        for (index, hill) in course.logHills.enumerated() where hill.rows.contains(tile.y) {
            let ages = ageSpan(from: Double(tile.y - hill.rows.lowerBound), to: Double(tile.y + 1 - hill.rows.lowerBound), speed: PlazaRace.logSpeed)
            let waves = waveRange(every: PlazaRace.logEvery, phase: hill.phase, ages: ages, lo: lo, hi: to)
            let byWave = waves.first { w in
                let gap = hill.gaps[floorMod(w, hill.gaps.count)]
                return !(gap..<gap + PlazaRace.logGap).contains(tile.x) && !skipping.contains(LogWave(hill: index, wave: w))
            }
            if let w = byWave { return .log(hill: index, wave: w) }
        }
        for cannon in course.cannons where cannon.tile.y == tile.y && cannon.tile != tile && (0..<PlazaRace.columns).contains(tile.x) {
            // The ball is in column `tile.x` while its centre is in [x, x + 1).
            let c = Double(cannon.tile.x) + 0.5, s = sign(cannon)
            let a = (Double(tile.x) - c) * s, b = (Double(tile.x + 1) - c) * s   // distance travelled when entering and leaving the column
            let near = min(a, b), far = max(a, b)
            let ages: ClosedRange<Int>
            if s > 0 {
                ages = Int(ceil(near * 1000 / PlazaRace.ballSpeed))...Int(ceil(far * 1000 / PlazaRace.ballSpeed)) - 1
            } else {
                ages = Int(floor(near * 1000 / PlazaRace.ballSpeed)) + 1...Int(floor(far * 1000 / PlazaRace.ballSpeed))
            }
            if ages.upperBound >= 0 {
                let clamped = max(ages.lowerBound, 0)...ages.upperBound
                if !waveRange(every: PlazaRace.ballEvery, phase: cannon.phase, ages: clamped, lo: lo, hi: to).isEmpty {
                    return .ball(cannon.direction)
                }
            }
        }
        return nil
    }

    /// The first ms after `from` at which wave `w` of hill `hill` overlaps `tile` (the contact), for a wave `hit` found in that window.
    static func logContact(_ course: PlazaRaceCourse, hill: Int, wave w: Int, tile: TilePoint, from: Int) -> Int {
        let h = course.logHills[hill]
        let ages = ageSpan(from: Double(tile.y - h.rows.lowerBound), to: Double(tile.y + 1 - h.rows.lowerBound), speed: PlazaRace.logSpeed)
        return max(max(from + 1, 0), h.phase + PlazaRace.logEvery * w + ages.lowerBound)
    }

    /// The first ms after `from` at which `roll` overlaps `tile`, for a roll `rollHit` found in that window.
    static func rollContact(_ roll: Roll, tile: TilePoint, from: Int) -> Int {
        let ages = ageSpan(from: Double(tile.y - roll.row), to: Double(tile.y + 1 - roll.row), speed: PlazaRace.rollSpeed)
        return max(max(from + 1, 0), roll.start + ages.lowerBound)
    }

    /// The big log that reached `tile` after `from` and up to `to` (the first of `rolls` that did), or nil.
    static func rollHit(_ course: PlazaRaceCourse, tile: TilePoint, from: Int, to: Int, rolls: [Roll]) -> Roll? {
        let lo = max(from + 1, 0)
        guard lo <= to else { return nil }
        return rolls.first { r in
            guard r.columns.contains(tile.x), (0..<PlazaRace.rollRows).contains(tile.y - r.row), tile.y < course.rows else { return false }
            let ages = ageSpan(from: Double(tile.y - r.row), to: Double(tile.y + 1 - r.row), speed: PlazaRace.rollSpeed)
            return ages.upperBound + r.start >= lo && ages.lowerBound + r.start <= to
        }
    }

    // MARK: helpers

    private static func sign(_ cannon: PlazaRaceCourse.Cannon) -> Double { cannon.direction == .left ? -1 : 1 }

    /// The whole ages (ms since a wave entered) at which something moving `speed` tiles a second is in the stretch of `from..<to` tiles.
    private static func ageSpan(from: Double, to: Double, speed: Double) -> ClosedRange<Int> {
        Int(ceil(from * 1000 / speed))...Int(ceil(to * 1000 / speed)) - 1
    }

    /// The waves (any integer) that are inside `ages` at some whole ms of `lo...hi`.
    private static func waveRange(every: Int, phase: Int, ages: ClosedRange<Int>, lo: Int, hi: Int) -> Range<Int> {
        let first = ceilDiv(lo - phase - ages.upperBound, every)
        return first..<max(first, floorDiv(hi - phase - ages.lowerBound, every) + 1)   // empty when no wave fits
    }

    private static func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }
    private static func ceilDiv(_ a: Int, _ b: Int) -> Int { -floorDiv(-a, b) }
    private static func floorMod(_ a: Int, _ b: Int) -> Int { ((a % b) + b) % b }
}

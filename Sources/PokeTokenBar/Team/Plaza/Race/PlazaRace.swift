import Foundation

/// The obstacle race's fixed sizes. A course is `columns` wide; rows count from the finish at the top (row 0) down to the start.
enum PlazaRace {
    static let columns = 14, finishRows = 8, startRows = 6, flagRows = 3, sectionRows = 13, waterRows = 11, sections = 5
    /// A runner on this row or above it has finished.
    static let finishLine = 7
    /// Where the item boxes stand on a flag band's middle row.
    static let boxColumns = [1, 3, 5, 8, 10, 12]
    /// Courses that fail the can-be-finished check are made again this many times, then the bare course is used.
    static let maxTries = 20
}

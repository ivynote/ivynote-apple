import Foundation

/// Password-protected notes (guide 8.4): the body is one ```ivy-encrypted
/// fence, sealed by the editor page. The app never decrypts it; it keeps it
/// out of search, the agenda and reminders.
public enum NoteLock {
    public static func isEncrypted(_ body: String) -> Bool {
        let start = body.drop(while: { $0.isWhitespace })
        guard start.hasPrefix("```ivy-encrypted") else { return false }
        let end = body.reversed().drop(while: { $0.isWhitespace })
        // One fence: it opens the body and its closing line ends it.
        guard String(end.prefix(3)) == "```" else { return false }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        let fences = lines.filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        return fences.count == 2
    }
}

/// Tasks with dates (guide 9.4), as the web client's `markdown/tasks.ts`:
/// `- [ ] 交房租 📅 2026-11-15 09:00 🔁 every month`. Dates are local.
public enum Tasks {
    public struct Due: Equatable, Sendable {
        public var year: Int, month: Int, day: Int
        /// Hour and minute; nil for the whole day.
        public var hour: Int?, minute: Int?

        public init(year: Int, month: Int, day: Int, hour: Int? = nil, minute: Int? = nil) {
            self.year = year; self.month = month; self.day = day; self.hour = hour; self.minute = minute
        }

        /// A local date as a whole day.
        public init(date: Date, calendar: Calendar = .current) {
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
        }

        public var dateText: String { String(format: "%04d-%02d-%02d", year, month, day) }
        public var timeText: String { hour.map { String(format: "%02d:%02d", $0, minute ?? 0) } ?? "" }

        public func day(in calendar: Calendar = .current) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: day))
        }

        /// When it reminds: its time, or `allDay` on the day; nil when it does not.
        public func fireDate(allDay: (hour: Int, minute: Int)?, calendar: Calendar = .current) -> Date? {
            let h = hour ?? allDay?.hour
            let m = hour != nil ? (minute ?? 0) : allDay?.minute
            guard let h, let m else { return nil }
            return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: h, minute: m))
        }
    }

    public struct Repeat: Equatable, Sendable {
        public var every: Int
        public var unit: String
        public var text: String
    }

    public struct Task: Equatable, Sendable {
        public var line: Int
        public var text: String
        public var done: Bool
        public var due: Due?
        public var `repeat`: Repeat?
        public var raw: String
    }

    static func validDate(_ s: Substring) -> (Int, Int, Int)? {
        let parts = s.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let cal = Calendar(identifier: .gregorian)
        guard let d = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        let c = cal.dateComponents([.year, .month, .day], from: d)
        guard c.year == parts[0], c.month == parts[1], c.day == parts[2] else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    public static func parseRepeat(_ text: String) -> Repeat? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        if t == "every weekday" { return Repeat(every: 1, unit: "weekday", text: text.trimmingCharacters(in: .whitespaces)) }
        guard let m = t.wholeMatch(of: /every\s+(?:(\d{1,3})\s+)?(day|week|month|year)s?/) else { return nil }
        let n = m.1.flatMap { Int($0) } ?? 1
        guard n >= 1 else { return nil }
        return Repeat(every: n, unit: String(m.2), text: text.trimmingCharacters(in: .whitespaces))
    }

    // A task line, also inside block quotes (`> - [ ] x`).
    nonisolated(unsafe) private static let taskLine = /^(\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\]\s?)(.*)$/
    nonisolated(unsafe) private static let dueMark = /📅\s*(\d{4}-\d{2}-\d{2})(?:[ T](\d{1,2}):(\d{2}))?/
    nonisolated(unsafe) private static let doneMark = /\s*✅\s*(\d{4}-\d{2}-\d{2})/
    nonisolated(unsafe) private static let repeatMark = /🔁\s*([^📅✅⏳🛫➕⏫🔼🔽🔺⏬\n]*)/

    /// The task lines of a body, skipping code.
    public static func parse(_ body: String) -> [Task] {
        var out: [Task] = []
        var inFence = false
        for (i, line) in body.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle() }
            if inFence { continue }
            guard let m = line.wholeMatch(of: taskLine) else { continue }
            let rest = String(m.4)
            var due: Due?
            if let d = rest.firstMatch(of: dueMark), let ymd = validDate(d.1) {
                var hour: Int?
                var minute: Int?
                if let hs = d.2, let ms = d.3, let h = Int(hs), let mi = Int(ms), (0...23).contains(h), (0...59).contains(mi) {
                    hour = h
                    minute = mi
                }
                due = Due(year: ymd.0, month: ymd.1, day: ymd.2, hour: hour, minute: minute)
            }
            let rep = rest.firstMatch(of: repeatMark).flatMap { parseRepeat(String($0.1)) }
            var text = rest.replacing(dueMark, with: "")
            text = text.replacing(doneMark, with: "")
            text = text.replacing(repeatMark, with: "")
            text = text.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
            out.append(Task(line: i, text: text, done: m.2 != " ", due: due, repeat: rep, raw: String(line)))
        }
        return out
    }

    private static func live(_ n: Note) -> Bool {
        !n.deleted && n.trashedAt == 0 && n.body.contains("📅") && !NoteLock.isEncrypted(n.body)
    }

    public struct Reminder: Equatable, Sendable {
        public var key: String
        public var noteId: String
        public var noteTitle: String
        public var text: String
        public var line: Int
        public var at: Date
    }

    /// Reminders that fire in [from, to). `allDay` is when a task with a date
    /// but no time reminds; nil: such tasks do not remind.
    public static func reminders(_ notes: some Sequence<Note>, from: Date, to: Date, allDay: (hour: Int, minute: Int)?, calendar: Calendar = .current) -> [Reminder] {
        var out: [Reminder] = []
        for n in notes where live(n) {
            for t in parse(n.body) where !t.done {
                guard let due = t.due, let at = due.fireDate(allDay: allDay, calendar: calendar), at >= from, at < to else { continue }
                let key = "\(n.id):\(stableHash(t.text)):\(due.dateText)\(due.timeText)"
                out.append(Reminder(key: key, noteId: n.id, noteTitle: n.title, text: t.text, line: t.line, at: at))
            }
        }
        return out.sorted { $0.at < $1.at }
    }

    public struct AgendaItem: Equatable, Sendable {
        public var noteId: String
        public var noteTitle: String
        public var task: Task
        /// Days from today to the due date (negative when overdue).
        public var days: Int
    }

    /// Open dated tasks across notes, soonest first (overdue at the top).
    public static func agenda(_ notes: some Sequence<Note>, today: Date = Date(), calendar: Calendar = .current) -> [AgendaItem] {
        let start = calendar.startOfDay(for: today)
        var out: [AgendaItem] = []
        for n in notes where live(n) {
            for t in parse(n.body) where !t.done {
                guard let due = t.due, let day = due.day(in: calendar) else { continue }
                let days = calendar.dateComponents([.day], from: start, to: day).day ?? 0
                out.append(AgendaItem(noteId: n.id, noteTitle: n.title, task: t, days: days))
            }
        }
        return out.sorted { a, b in
            let ka = (a.task.due!.dateText, a.task.due!.hour.map { String(format: "%02d:%02d", $0, a.task.due!.minute ?? 0) } ?? "99:99")
            let kb = (b.task.due!.dateText, b.task.due!.hour.map { String(format: "%02d:%02d", $0, b.task.due!.minute ?? 0) } ?? "99:99")
            if ka != kb { return ka < kb }
            if a.noteTitle != b.noteTitle { return a.noteTitle < b.noteTitle }
            return a.task.line < b.task.line
        }
    }

    /// A branch of the agenda tree: overdue, a day of the coming week, or a month.
    public struct AgendaNode: Sendable, Identifiable {
        public enum Kind: Sendable { case overdue, today, tomorrow, day, month }
        /// Stable expansion key: `overdue`, `d:YYYY-MM-DD`, `m:YYYY-MM`.
        public var key: String
        public var kind: Kind
        /// The day (today, tomorrow, day) or the first of the month (month).
        public var date: Due?
        public var items: [AgendaItem]
        public var id: String { key }
        /// Overdue, today and tomorrow start open; the rest start folded.
        public var openByDefault: Bool { kind == .overdue || kind == .today || kind == .tomorrow }
    }

    /// Days within this many days get a branch each; later ones group by month (as the web).
    public static let agendaDays = 7

    /// The agenda as a tree (guide 11.8), in the web client's order.
    public static func agendaTree(_ items: [AgendaItem]) -> [AgendaNode] {
        var out: [AgendaNode] = []
        var index: [String: Int] = [:]
        for it in items {
            guard let due = it.task.due else { continue }
            let key: String
            let kind: AgendaNode.Kind
            var date = Due(year: due.year, month: due.month, day: due.day, hour: nil, minute: nil)
            if it.days < 0 { key = "overdue"; kind = .overdue }
            else if it.days == 0 { key = "d:" + date.dateText; kind = .today }
            else if it.days == 1 { key = "d:" + date.dateText; kind = .tomorrow }
            else if it.days < agendaDays { key = "d:" + date.dateText; kind = .day }
            else {
                date.day = 1
                key = "m:" + String(format: "%04d-%02d", due.year, due.month)
                kind = .month
            }
            if let i = index[key] {
                out[i].items.append(it)
            } else {
                index[key] = out.count
                out.append(AgendaNode(key: key, kind: kind, date: kind == .overdue ? nil : date, items: [it]))
            }
        }
        func rank(_ n: AgendaNode) -> String {
            if n.kind == .overdue { return "0" }
            // A month sorts after the days it shares with the coming week.
            return "1" + String(n.key.dropFirst(2)) + (n.kind == .month ? "-99" : "")
        }
        return out.sorted { rank($0) < rank($1) }
    }

    static func nextDate(_ due: Due, _ rule: Repeat, calendar: Calendar = Calendar(identifier: .gregorian)) -> Due {
        guard let day = due.day(in: calendar) else { return due }
        var next: Date?
        switch rule.unit {
        case "day": next = calendar.date(byAdding: .day, value: rule.every, to: day)
        case "week": next = calendar.date(byAdding: .day, value: 7 * rule.every, to: day)
        case "month": next = calendar.date(byAdding: .month, value: rule.every, to: day)
        case "year": next = calendar.date(byAdding: .year, value: rule.every, to: day)
        default:
            var d = calendar.date(byAdding: .day, value: 1, to: day)
            while let x = d, calendar.isDateInWeekend(x) { d = calendar.date(byAdding: .day, value: 1, to: x) }
            next = d
        }
        guard let n = next else { return due }
        let c = calendar.dateComponents([.year, .month, .day], from: n)
        return Due(year: c.year ?? due.year, month: c.month ?? due.month, day: c.day ?? due.day, hour: due.hour, minute: due.minute)
    }

    /// Checks or unchecks the task on a 0-based line, as the editor does: a
    /// dated task gets ✅ and the day, a repeating one its next occurrence on
    /// the line above.
    public static func toggle(_ body: String, line lineNo: Int, today: Date = Date(), calendar: Calendar = .current) -> String {
        var lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lineNo >= 0, lineNo < lines.count, let m = lines[lineNo].wholeMatch(of: taskLine) else { return body }
        let open = String(m.1), close = String(m.3), rest = String(m.4)
        if m.2 != " " {
            var s = open + " " + close + rest.replacing(doneMark, with: "")
            while s.last == " " { s.removeLast() }
            lines[lineNo] = s
            return lines.joined(separator: "\n")
        }
        guard let t = parse(lines[lineNo]).first else { return body }
        if t.due == nil && t.repeat == nil {
            lines[lineNo] = open + "x" + close + rest
            return lines.joined(separator: "\n")
        }
        var clean = rest.replacing(doneMark, with: "")
        while clean.last == " " { clean.removeLast() }
        let c = calendar.dateComponents([.year, .month, .day], from: today)
        lines[lineNo] = open + "x" + close + clean + String(format: " ✅ %04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        if let rule = t.repeat, let due = t.due {
            let next = nextDate(due, rule)
            let marker = "📅 " + next.dateText + (next.hour != nil ? " " + next.timeText : "")
            lines.insert(open + " " + close + clean.replacing(dueMark, with: marker), at: lineNo)
        }
        return lines.joined(separator: "\n")
    }

    /// Toggles the task numbered `index` in the render AST (spec §2.4.7), as a
    /// click on a rendered checkbox does. Finds the task by its source line, not
    /// by counting task-looking lines. Preserves due/repeat completion logic.
    public static func toggleByIndex(_ body: String, index: Int, today: Date = Date(), calendar: Calendar = .current) -> String {
        let lines = MarkdownParser.taskLines(body)
        guard index >= 0, index < lines.count, lines[index] >= 0 else { return body }
        return toggle(body, line: lines[index], today: today, calendar: calendar)
    }

    /// Parses a `YYYY-MM-DD` date string (and optional `HH:MM` time) into a `Due`.
    public static func parseDue(date: String, time: String? = nil) -> Due? {
        guard let ymd = validDate(Substring(date)) else { return nil }
        var hour: Int?
        var minute: Int?
        if let time, !time.isEmpty {
            let parts = time.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) {
                hour = parts[0]
                minute = parts[1]
            }
        }
        return Due(year: ymd.0, month: ymd.1, day: ymd.2, hour: hour, minute: minute)
    }

    /// A hash that stays the same across launches (Swift's `hashValue` does not).
    static func stableHash(_ s: String) -> String {
        var h: UInt32 = 2_166_136_261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return String(h, radix: 36)
    }
}

import CoreGraphics

/// REQ-BEH-14: how likely the pet is to do each thing by itself, set with the
/// sliders in Settings ▸ Actions. All values are percentages.
struct ActionMix: Codable, Equatable {
    /// Share of each activity whenever one starts. Kept adding up to 100.
    private(set) var activities: [String: Double]
    /// Chance of each little moment after a walk or a hop; otherwise it rests.
    private(set) var moments: [String: Double]

    /// Little moments that happen by themselves.
    static let momentKinds: [OneShotBehavior] = [.cute, .wave, .review]
    static let momentLimit: Double = 30
    /// At night a nap counts this many times over: with equal shares it is
    /// chosen six times in ten.
    static let nightNapBoost: Double = 7.5

    init() {
        activities = Dictionary(uniqueKeysWithValues: Activity.allCases.map {
            ($0.rawValue, 100 / Double(Activity.allCases.count))
        })
        moments = ["cute": 7, "wave": 4, "review": 1]
    }

    private enum CodingKeys: String, CodingKey { case activities, moments }

    /// Missing or out-of-range values never stop settings from loading.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let saved = try c.decodeIfPresent([String: Double].self, forKey: .activities) {
            for a in Activity.allCases { activities[a.rawValue] = min(100, max(0, saved[a.rawValue] ?? 0)) }
            if activities.values.reduce(0, +) <= 0 { activities = ActionMix().activities }
        }
        for (name, value) in try c.decodeIfPresent([String: Double].self, forKey: .moments) ?? [:]
        where moments[name] != nil {
            moments[name] = min(Self.momentLimit, max(0, value))
        }
    }

    // MARK: activities

    /// Chance (0...100) that `a` is the next activity, out of those the pet has.
    func share(of a: Activity, among all: [Activity] = Activity.allCases, isNight: Bool = false) -> Double {
        func weight(_ x: Activity) -> Double {
            (activities[x.rawValue] ?? 0) * (isNight && x == .sleep ? Self.nightNapBoost : 1)
        }
        let total = all.reduce(0) { $0 + weight($1) }
        return total > 0 && all.contains(a) ? weight(a) / total * 100 : 0
    }

    /// Gives `a` exactly `percent`; the others share the rest in the same
    /// proportions as before.
    mutating func setShare(of a: Activity, to percent: Double, among all: [Activity] = Activity.allCases) {
        let others = all.filter { $0 != a }
        guard all.contains(a), !others.isEmpty else { return }
        let value = min(100, max(0, percent)), rest = 100 - value
        let before = others.reduce(0) { $0 + (activities[$1.rawValue] ?? 0) }
        for o in others {
            let part = before > 0 ? (activities[o.rawValue] ?? 0) / before : 1 / Double(others.count)
            activities[o.rawValue] = rest * part
        }
        activities[a.rawValue] = value
    }

    func pickActivity(from all: [Activity], isNight: Bool, roll: CGFloat) -> Activity? {
        var left = Double(roll) * 100
        var last: Activity?
        for a in all {
            let s = share(of: a, among: all, isNight: isNight)
            guard s > 0 else { continue }
            if left < s { return a }
            left -= s
            last = a
        }
        return last   // rounding at the very top of the range
    }

    // MARK: little moments

    func chance(of m: OneShotBehavior) -> Double { moments["\(m)"] ?? 0 }

    mutating func setChance(of m: OneShotBehavior, to percent: Double) {
        guard Self.momentKinds.contains(m) else { return }
        moments["\(m)"] = min(Self.momentLimit, max(0, percent))
    }

    var restChance: Double { 100 - Self.momentKinds.reduce(0) { $0 + chance(of: $1) } }

    /// What follows a walk, a landing or another little moment.
    func restRoll(_ roll: CGFloat) -> Behavior {
        var left = Double(roll) * 100 - restChance
        guard left >= 0 else { return .idle }
        for m in Self.momentKinds {
            if left < chance(of: m) { return .oneShot(m) }
            left -= chance(of: m)
        }
        return .idle
    }
}

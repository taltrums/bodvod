import Foundation

/// The quick choices in Settings → Equipment. Anything else is "Custom".
public enum EquipmentPreset: String, CaseIterable, Sendable, Hashable {
    case fullGym = "full_gym"
    case homeGym = "home_gym"
    case bodyweight

    public var displayName: String {
        switch self {
        case .fullGym: "Full gym"
        case .homeGym: "Home gym"
        case .bodyweight: "Bodyweight only"
        }
    }

    public var summary: String {
        switch self {
        case .fullGym: "Everything a commercial gym has, machines included"
        case .homeGym: "Dumbbells, a bench, a pull-up bar, bands, and a kettlebell"
        case .bodyweight: "Nothing but you and the floor"
        }
    }

    public var equipment: Set<Equipment> {
        switch self {
        case .fullGym: Equipment.fullGym
        case .homeGym: Equipment.homeGym
        case .bodyweight: Equipment.bodyweightOnly
        }
    }

    /// The preset whose equipment is exactly `available`, or `nil` for a custom set.
    ///
    /// "No equipment" is ignored on both sides: it is what bodyweight exercises
    /// require, so it is always available whether or not a stored set lists it.
    public static func matching(_ available: Set<Equipment>) -> EquipmentPreset? {
        let owned = available.subtracting([.none])
        return allCases.first { $0.equipment.subtracting([.none]) == owned }
    }
}

extension EquipmentProfile {
    /// Standard loading for a gym that works in these units: kilogram plates and
    /// 2.5 kg dumbbell steps, or pound plates and 5 lb steps.
    public static func standard(for units: UnitSystem) -> EquipmentProfile {
        switch units {
        case .metric:
            EquipmentProfile()
        case .imperial:
            EquipmentProfile(
                barbellKg: Mass.kg(fromPounds: 45),
                plates: standardImperialPlates,
                dumbbellIncrementKg: Mass.kg(fromPounds: 5),
                dumbbellMaxKg: Mass.kg(fromPounds: 100)
            )
        }
    }

    /// The same profile with different equipment available.
    ///
    /// Everything else — bar weight, plates, dumbbell range — is kept, except where
    /// it would make the new equipment unusable: a bodyweight-only profile has no
    /// plates and zero dumbbell increments, so switching barbells or dumbbells back
    /// on restores standard loading from `defaults` instead of leaving every weight
    /// unloadable.
    public func with(
        available: Set<Equipment>,
        restoringFrom defaults: EquipmentProfile = EquipmentProfile()
    ) -> EquipmentProfile {
        var updated = self
        updated.available = available

        let loadsPlates = !available.isDisjoint(with: [.barbell, .ezBar, .trapBar, .weightPlate])
        if loadsPlates, updated.plates.allSatisfy({ $0.countPerSide == 0 }) {
            updated.plates = defaults.plates
        }
        if available.contains(.dumbbell) {
            if updated.dumbbellIncrementKg <= 0 {
                updated.dumbbellIncrementKg = defaults.dumbbellIncrementKg
            }
            if updated.dumbbellMaxKg <= 0 {
                updated.dumbbellMaxKg = defaults.dumbbellMaxKg
            }
        }
        return updated
    }
}

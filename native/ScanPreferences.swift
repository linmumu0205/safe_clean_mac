import Foundation

struct ScanPreferences {
    let defaults: UserDefaults
    private let key = "excludedScanAreas.v1"

    var excludedAreas: Set<String> {
        get { Set(defaults.stringArray(forKey: key) ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: key) }
    }

    func includes(_ area: ScanArea) -> Bool {
        !excludedAreas.contains(area.id)
    }

    func validatedExcludedAreas() throws -> Set<String> {
        guard let value = defaults.object(forKey: key) else { return [] }
        guard let strings = value as? [String] else { throw IgnoreError.corrupt }
        return Set(strings)
    }
}

import Foundation

/// Which locations a map shows, by ``LocationGroup``: everything, only some categories
/// ("just the WCs") or locations ("just my favorites"), or everything but some categories
/// ("no assemblies").
public enum LocationFilter: Hashable, Sendable {
    /// Everything c3nav labels.
    case all
    /// Only locations in at least one of these groups, or with one of these IDs, including
    /// ones c3nav doesn't label (like most WCs), at any zoom.
    case only(groupIDs: Set<Int>, locationIDs: Set<Int> = [])
    /// Everything c3nav labels, except locations whose groups are all among these. A
    /// location in several groups stays as long as one of them is still shown: hiding
    /// "WC for Men" keeps the WCs that are also for all genders. Only
    /// ``LocationCatalog/filterGroups`` count; locations in none of them are never hidden.
    case hiding(groupIDs: Set<Int>)

    public static func only(_ groups: LocationGroup...) -> LocationFilter {
        .only(groupIDs: Set(groups.map(\.id)))
    }

    /// Only these locations, e.g. favorites.
    public static func only(locationIDs: Set<Int>) -> LocationFilter {
        .only(groupIDs: [], locationIDs: locationIDs)
    }

    /// Only these locations, e.g. favorites.
    public static func only(_ locations: Location...) -> LocationFilter {
        .only(locationIDs: Set(locations.map(\.id)))
    }

    public static func hiding(_ groups: LocationGroup...) -> LocationFilter {
        .hiding(groupIDs: Set(groups.map(\.id)))
    }

    /// Whether the filter lets a location of the catalog through.
    public func includes(_ location: Location, in catalog: LocationCatalog) -> Bool {
        switch self {
        case .all:
            return true
        case .only(let groupIDs, let locationIDs):
            return locationIDs.contains(location.id) || !groupIDs.isDisjoint(with: location.groupIDs)
        case .hiding(let groupIDs):
            let filterGroupIDs = location.groupIDs.filter(catalog.isFilterGroup(id:))
            return filterGroupIDs.isEmpty || !groupIDs.isSuperset(of: filterGroupIDs)
        }
    }

    /// Whether locations of the group are shown: for building toggles.
    public func shows(_ group: LocationGroup) -> Bool {
        switch self {
        case .all: true
        case .only(let groupIDs, _): groupIDs.contains(group.id)
        case .hiding(let groupIDs): !groupIDs.contains(group.id)
        }
    }

    /// Whether a location is shown: for building toggles. Same as
    /// ``includes(_:in:)``.
    public func shows(_ location: Location, in catalog: LocationCatalog) -> Bool {
        includes(location, in: catalog)
    }

    /// The filter with a group hidden or shown again, for a list of toggles: hiding adds
    /// to (and showing removes from) the hidden groups, or the shown ones of ``only(groupIDs:locationIDs:)``.
    public func setting(_ group: LocationGroup, shown: Bool) -> LocationFilter {
        switch self {
        case .all:
            return shown ? .all : .hiding(groupIDs: [group.id])
        case .only(var groupIDs, let locationIDs):
            if shown { groupIDs.insert(group.id) } else { groupIDs.remove(group.id) }
            return .only(groupIDs: groupIDs, locationIDs: locationIDs)
        case .hiding(var groupIDs):
            if shown { groupIDs.remove(group.id) } else { groupIDs.insert(group.id) }
            return groupIDs.isEmpty ? .all : .hiding(groupIDs: groupIDs)
        }
    }

    /// The filter with a location added to or removed from ``only(groupIDs:locationIDs:)``'s
    /// locations. Single locations can't be hidden, so other filters stay as they are.
    public func setting(_ location: Location, shown: Bool) -> LocationFilter {
        guard case .only(let groupIDs, var locationIDs) = self else { return self }
        if shown { locationIDs.insert(location.id) } else { locationIDs.remove(location.id) }
        return .only(groupIDs: groupIDs, locationIDs: locationIDs)
    }
}

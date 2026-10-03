import Foundation

/// Which locations a map shows, by ``LocationGroup``: everything, only some categories
/// ("just the WCs"), or everything but some ("no assemblies").
public enum LocationFilter: Hashable, Sendable {
    /// Everything c3nav labels.
    case all
    /// Only locations in at least one of these groups, including ones c3nav doesn't
    /// label (like most WCs), at any zoom.
    case only(groupIDs: Set<Int>)
    /// Everything c3nav labels, except locations whose groups are all among these. A
    /// location in several groups stays as long as one of them is still shown: hiding
    /// "WC for Men" keeps the WCs that are also for all genders. Only
    /// ``LocationCatalog/filterGroups`` count; locations in none of them are never hidden.
    case hiding(groupIDs: Set<Int>)

    public static func only(_ groups: LocationGroup...) -> LocationFilter {
        .only(groupIDs: Set(groups.map(\.id)))
    }

    public static func hiding(_ groups: LocationGroup...) -> LocationFilter {
        .hiding(groupIDs: Set(groups.map(\.id)))
    }

    /// Whether the filter lets a location of the catalog through.
    public func includes(_ location: Location, in catalog: LocationCatalog) -> Bool {
        switch self {
        case .all:
            return true
        case .only(let groupIDs):
            return !groupIDs.isDisjoint(with: location.groupIDs)
        case .hiding(let groupIDs):
            let filterGroupIDs = location.groupIDs.filter(catalog.isFilterGroup(id:))
            return filterGroupIDs.isEmpty || !groupIDs.isSuperset(of: filterGroupIDs)
        }
    }

    /// Whether locations of the group are shown: for building toggles.
    public func shows(_ group: LocationGroup) -> Bool {
        switch self {
        case .all: true
        case .only(let groupIDs): groupIDs.contains(group.id)
        case .hiding(let groupIDs): !groupIDs.contains(group.id)
        }
    }

    /// The filter with a group hidden or shown again, for a list of toggles: hiding adds
    /// to (and showing removes from) the hidden groups, or the shown ones of ``only(groupIDs:)``.
    public func setting(_ group: LocationGroup, shown: Bool) -> LocationFilter {
        switch self {
        case .all:
            return shown ? .all : .hiding(groupIDs: [group.id])
        case .only(var groupIDs):
            if shown { groupIDs.insert(group.id) } else { groupIDs.remove(group.id) }
            return .only(groupIDs: groupIDs)
        case .hiding(var groupIDs):
            if shown { groupIDs.remove(group.id) } else { groupIDs.insert(group.id) }
            return groupIDs.isEmpty ? .all : .hiding(groupIDs: groupIDs)
        }
    }
}

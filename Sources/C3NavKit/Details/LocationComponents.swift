import C3NavCore
import SwiftUI

/// A location's round, colored icon, exactly like its pin on the map. Use it in headers,
/// lists or search results. Follows ``MarkerStyle`` (see ``SwiftUICore/View/c3navMarkerStyle(_:)``).
public struct C3NavLocationIcon: View {
    let marker: MapMarker?
    let size: CGFloat
    @Environment(\.c3navMarkerStyle) private var style

    public init(marker: MapMarker?, size: CGFloat = 32) {
        self.marker = marker
        self.size = size
    }

    public init(location: Location, model: C3NavMapModel, size: CGFloat = 32) {
        self.init(marker: model.marker(for: location), size: size)
    }

    /// The icon of a group, e.g. for a list of categories to filter by.
    public init(group: LocationGroup, size: CGFloat = 32) {
        self.init(
            marker: MapMarker(
                id: group.id,
                levelID: 0,
                point: .zero,
                title: group.title,
                icon: group.icon,
                groupColor: group.color,
                groupPriority: group.priority
            ),
            size: size
        )
    }

    public var body: some View {
        if let marker {
            MarkerIcon(symbolName: style.symbolName(marker), color: style.color(marker), diameter: size, badge: style.badge(marker))
        } else {
            MarkerIcon(symbolName: "mappin", color: Color(rgb: MarkerStyle.defaultPinColor), diameter: size)
        }
    }
}

/// A location's icon, title and subtitle (its kind and whereabouts, including the level),
/// e.g. for the top of a detail view.
public struct C3NavLocationHeader: View {
    let location: Location
    let model: C3NavMapModel
    let iconSize: CGFloat

    public init(location: Location, model: C3NavMapModel, iconSize: CGFloat = 44) {
        self.location = location
        self.model = model
        self.iconSize = iconSize
    }

    public var body: some View {
        HStack(spacing: 12) {
            C3NavLocationIcon(location: location, model: model, size: iconSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(location.title)
                    .font(.title3.bold())
                if !location.subtitle.isEmpty {
                    Text(location.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The rows of a location's details as `LabeledContent`, for a `List` or `Form` section.
/// Technical and empty rows are hidden unless `showsTechnicalRows` is set. Linked
/// locations (e.g. the space an area is in) are buttons calling `onSelectLocation`.
public struct C3NavLocationDetailRows: View {
    let details: LocationDetails
    let showsTechnicalRows: Bool
    let onSelectLocation: ((LocationDetails.Reference) -> Void)?

    public init(
        details: LocationDetails,
        showsTechnicalRows: Bool = false,
        onSelectLocation: ((LocationDetails.Reference) -> Void)? = nil
    ) {
        self.details = details
        self.showsTechnicalRows = showsTechnicalRows
        self.onSelectLocation = onSelectLocation
    }

    public var body: some View {
        ForEach(showsTechnicalRows ? details.rows : details.visibleRows) { row in
            LabeledContent {
                value(row.value)
            } label: {
                Text(row.title)
            }
        }
    }

    @ViewBuilder
    private func value(_ value: LocationDetails.Value) -> some View {
        switch value {
        case .text(let text):
            Text(text)
                .textSelection(.enabled)
        case .location(let reference):
            link(to: reference)
        case .locations(let references):
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(references) { link(to: $0) }
            }
        case .empty:
            Text(verbatim: "–")
        }
    }

    @ViewBuilder
    private func link(to reference: LocationDetails.Reference) -> some View {
        if let onSelectLocation, reference.canSearch {
            Button(reference.title) {
                onSelectLocation(reference)
            }
            .buttonStyle(.borderless)
        } else {
            Text(reference.title)
        }
    }
}

/// Shares a location's page on the c3nav website through the system share sheet.
public struct C3NavLocationShareLink: View {
    let location: Location
    let model: C3NavMapModel

    public init(location: Location, model: C3NavMapModel) {
        self.location = location
        self.model = model
    }

    public var body: some View {
        ShareLink(
            item: model.shareURL(for: location),
            subject: Text(location.title),
            message: Text(location.title),
            preview: SharePreview(location.title)
        ) {
            Label {
                Text("Share", bundle: .module)
            } icon: {
                Image(systemName: "square.and.arrow.up")
            }
        }
    }
}

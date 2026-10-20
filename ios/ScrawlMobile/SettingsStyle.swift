import SwiftUI

/// The monochrome tile at the start of a settings row. Icons stay one color so the readiness
/// card and the coral actions are the only color on the screen.
struct IconTile: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Palette.ink2)
            .frame(width: 30, height: 30)
            .background(Palette.fill3, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Icon tile, title, and an optional second line under the title.
struct RowLabel: View {
    let title: String
    let icon: String
    var detail: String?

    var body: some View {
        HStack(spacing: 14) {
            IconTile(systemName: icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .foregroundStyle(Palette.ink)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Palette.ink2)
                }
            }
        }
    }
}

/// A row that pushes a page, with its current value on the right.
struct ValueRow<Destination: View>: View {
    let title: String
    let icon: String
    let value: String
    var valueColor = Palette.ink2
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            LabeledContent {
                Text(value)
                    .foregroundStyle(valueColor)
            } label: {
                RowLabel(title: title, icon: icon)
            }
        }
    }
}

extension View {
    /// The warm grouped background behind a List or Form. Sections set their own row color with
    /// `warmRows()`, since SwiftUI has no list-wide row background.
    func warmGroupedBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Palette.background)
            .toolbarBackground(Palette.background, for: .navigationBar)
    }

    func warmRows() -> some View {
        listRowBackground(Palette.surface)
    }
}

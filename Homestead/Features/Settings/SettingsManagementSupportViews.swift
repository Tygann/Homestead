import SwiftUI
import UIKit

private struct SettingsRowIcon: View {
    let systemImage: String
    let tint: Color

    var body: some View {
        Image(systemName: filledSystemImage)
            .resizable()
            .symbolRenderingMode(.monochrome)
            .scaledToFit()
            .foregroundStyle(.white)
            .frame(width: 18, height: 16)
            .frame(width: 28, height: 28)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }

    private var filledSystemImage: String {
        let filledName = "\(systemImage).fill"
        return UIImage(systemName: filledName) == nil ? systemImage : filledName
    }
}

struct SettingsNavigationRowLabel<Title: View>: View {
    let systemImage: String
    let tint: Color
    @ViewBuilder let title: () -> Title

    init(_ title: String, systemImage: String, tint: Color) where Title == Text {
        self.systemImage = systemImage
        self.tint = tint
        self.title = { Text(title) }
    }

    init(
        systemImage: String,
        tint: Color,
        @ViewBuilder title: @escaping () -> Title
    ) {
        self.systemImage = systemImage
        self.tint = tint
        self.title = title
    }

    var body: some View {
        Label {
            title()
                .foregroundStyle(.primary)
        } icon: {
            SettingsRowIcon(systemImage: systemImage, tint: tint)
        }
    }
}

struct SettingsManagementOverviewRow: View {
    let title: String
    let subtitle: String
    let systemImage: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.vertical, AppSpacing.xSmall)
        } icon: {
            SettingsRowIcon(systemImage: systemImage, tint: .accentColor)
        }
    }
}

struct SettingsFeaturePlaceholderView: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        SettingsManagementPlaceholderView(
            title: title,
            systemImage: systemImage,
            message: message
        )
    }
}

struct SettingsManagementPlaceholderView: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(title)
        .toolbarTitleDisplayMode(.inline)
    }
}

import SwiftUI

struct DevicesView: View {
    @Binding var searchPresented: Bool
    @State private var query = ""

    var body: some View {
        EntityBrowserList(
            hiddenEntityIDs: [],
            emptyTitle: "No Devices",
            emptySystemImage: "square.grid.2x2",
            searchText: $query,
            groupingPersistenceKey: "homestead.browse.grouping",
            showsSearchField: false,
            initialGrouping: .name,
            rowAction: { _ in },
            rowDestination: { entityBox in
                AnyView(EntityDetailDestinationView(destination: EntityDetailDestination(
                    entityID: entityBox.entityID
                )))
            },
            accessory: { entityBox in
                DeviceEntityStateAccessory(entityBox: entityBox)
            }
        )
        .navigationTitle("Browse")
        .toolbarTitleDisplayMode(.inlineLarge)
        .searchable(text: $query, isPresented: $searchPresented, placement: .navigationBarDrawer)
        .searchPresentationToolbarBehavior(.avoidHidingContent)
    }
}

#if DEBUG
#Preview {
    @Previewable @State var searchPresented = false
    NavigationStack {
        DevicesView(searchPresented: $searchPresented)
    }
    .withPreviewEnvironment()
}
#endif

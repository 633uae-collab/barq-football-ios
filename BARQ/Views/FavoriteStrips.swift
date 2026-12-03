import SwiftUI

struct FavoriteClubStrip: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        if !store.favTeams.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "فرقي", symbol: "star.fill")
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(store.favTeams) { club in
                            NavigationLink(value: Route.team(club.id)) {
                                VStack(spacing: 4) {
                                    RemoteImage(url: club.logo, size: 36)
                                    Text(verbatim: club.label).font(.caption).lineLimit(2)
                                }.frame(width: 78)
                            }.buttonStyle(.plain).accessibilityIdentifier("live-favorite-\(club.id)")
                        }
                    }
                }.scrollIndicators(.hidden)
            }
        }
    }
}

struct FavoriteCompetitionStrip: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: Route.leagues) {
                Label("دورياتي وبطولاتي", systemImage: "trophy").font(.headline)
            }.accessibilityIdentifier("favorite-competitions")
            if store.favLeagues.isEmpty {
                Text("اختر الدوريات والبطولات من المفضلة").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(store.favLeagues, id: \.self) { id in
                            let meta = store.competitionsByID[id]
                            NavigationLink(value: Route.league(id)) {
                                VStack(spacing: 4) {
                                    RemoteImage(url: meta?.logo, fallback: "trophy", size: 34)
                                    Text(verbatim: (store.lang == "en" ? meta?.name : meta?.displayName) ?? "#\(id)")
                                        .font(.caption).lineLimit(2)
                                }.frame(width: 92)
                            }.buttonStyle(.plain).accessibilityIdentifier("favorite-competition-\(id)")
                        }
                    }
                }.scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: store.favLeagues) {
            guard store.favLeagues.contains(where: { store.competitionsByID[$0] == nil }) else { return }
            if let response: CatalogResponse = try? await API.shared.get("/api/catalog", maxAge: 3600) {
                store.rememberCompetitions(response.leagues)
            }
        }
    }
}

import SafariServices
import SwiftUI
import ParcelKit

/// Safari obsługuje sesję gościa. Adresy nie zawierają danych kont ani przesyłek.
private enum IdeasDestination: String, Identifiable {
    case suggest = "/feedback/features?openFeedback=true"
    case vote = "/feedback"
    case roadmap = "/roadmap"

    var id: String { rawValue }
    var url: URL { URL(string: "https://homelabs.userjot.com" + rawValue)! }
}

struct FeatureIdeasPage: View {
    @State private var destination: IdeasDestination?

    var body: some View {
        Form {
            Section {
                Button {
                    destination = .suggest
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Zaproponuj funkcję"))
                                .font(DSFont.rowTitle)
                            Text(L("Bez logowania i podawania e-maila"))
                                .font(DSFont.secondary)
                                .foregroundStyle(DS.text2)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "square.and.pencil")
                            .foregroundStyle(DS.accent)
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("ideas-submit")
            } header: {
                DSSectionLabel(title: "UserJot")
            } footer: {
                Text(L("Wpisy są publiczne. Pomiń dane osobowe, numery przesyłek i kody odbioru."))
            }
            .dsFormRow()

            Section {
                Button {
                    destination = .vote
                } label: {
                    Label(L("Przeglądaj pomysły i głosuj"), systemImage: "hand.thumbsup")
                }
                .accessibilityIdentifier("ideas-board")
                Button {
                    destination = .roadmap
                } label: {
                    Label(L("Zobacz, nad czym pracujemy"), systemImage: "list.bullet.clipboard")
                }
                .accessibilityIdentifier("ideas-roadmap")
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.ideas.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $destination) { page in
            IdeasBrowser(url: page.url).ignoresSafeArea()
        }
    }
}

private struct IdeasBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

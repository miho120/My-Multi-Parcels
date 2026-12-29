import SafariServices
import SwiftUI

/// Strony informacyjne otwieramy w Safari w aplikacji, poza sesjami logowania przewoźników.
struct InAppBrowserLink<Label: View>: View {
    let destination: URL
    @ViewBuilder let label: () -> Label
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: { label() }
            .accessibilityRemoveTraits(.isButton)
            .accessibilityAddTraits(.isLink)
            .sheet(isPresented: $isPresented) {
                BrowserPage(url: destination).ignoresSafeArea()
            }
    }
}

private struct BrowserPage: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

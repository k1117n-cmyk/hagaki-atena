import SwiftUI

@main
struct AddressBookApp: App {
    @StateObject private var book = BookModel()
    @StateObject private var postalDirectory = PostalDirectory(
        cacheURL: try? Store.localURL().deletingLastPathComponent().appendingPathComponent("PostalCodes.zip")
    )

    var body: some Scene {
        Window("はがき宛名印刷", id: "address-book") {
            BookView(book: book, postalDirectory: postalDirectory)
                .task { await postalDirectory.load() }
        }
        .defaultSize(width: 1100, height: 700)
        Settings { PostalSettings(directory: postalDirectory) }
    }
}

import SwiftUI

@main
struct AddressBookApp: App {
    @StateObject private var book = BookModel()

    var body: some Scene {
        Window("はがき宛名印刷", id: "address-book") {
            BookView(book: book)
        }
        .defaultSize(width: 1100, height: 700)
    }
}

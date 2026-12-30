import Foundation
import Combine

@MainActor
final class AccountStore: ObservableObject {
    @Published private(set) var username: String?
    @Published private(set) var votedIDs: Set<Int>
    @Published private(set) var isBusy = false
    @Published var errorMessage: String?

    private let client: HNWebsiteClient

    init(client: HNWebsiteClient = HNWebsiteClient()) {
        self.client = client
        username = UserDefaults.standard.string(forKey: "native.hnUser")
        votedIDs = Set(UserDefaults.standard.array(forKey: "native.votedIDs") as? [Int] ?? [])
    }

    var isSignedIn: Bool { username != nil }

    func restoreSession() async {
        guard username != nil else { return }
        do {
            let name = try await client.whoAmI()
            username = name
            UserDefaults.standard.set(name, forKey: "native.hnUser")
        } catch {
            guard let appError = error as? NativeAppError,
                  case .accountMessage(let message) = appError,
                  message == "Hacker News session has expired." else { return }
            username = nil
            UserDefaults.standard.removeObject(forKey: "native.hnUser")
        }
    }

    func signIn(username: String, password: String) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let name = try await client.login(username: username, password: password)
            self.username = name
            UserDefaults.standard.set(name, forKey: "native.hnUser")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() async {
        isBusy = true
        defer { isBusy = false }
        await client.logout()
        username = nil
        votedIDs = []
        UserDefaults.standard.removeObject(forKey: "native.hnUser")
        UserDefaults.standard.removeObject(forKey: "native.votedIDs")
    }

    func toggleVote(itemID: Int) async throws -> Bool {
        guard isSignedIn else { throw NativeAppError.account("Sign in to vote.") }
        let voted = try await client.vote(itemID: itemID, wantUpvoted: !votedIDs.contains(itemID))
        if voted { votedIDs.insert(itemID) } else { votedIDs.remove(itemID) }
        UserDefaults.standard.set(Array(votedIDs), forKey: "native.votedIDs")
        return voted
    }

    func postComment(parentID: Int, text: String, isReply: Bool) async throws {
        guard isSignedIn else { throw NativeAppError.account("Sign in to comment.") }
        try await client.postComment(parentID: parentID, text: text, isReply: isReply)
    }

    func submitStory(title: String, url: String, text: String) async throws {
        guard isSignedIn else { throw NativeAppError.account("Sign in to submit a story.") }
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NativeAppError.account("Enter a story title.")
        }
        if url.isEmpty {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw NativeAppError.account("Enter the text for your post.")
            }
        } else {
            guard let components = URLComponents(string: url),
                  let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = components.host, !host.isEmpty else {
                throw NativeAppError.account("Enter a valid http or https URL.")
            }
        }
        try await client.submitStory(title: title, url: url, text: text)
    }
}

import SwiftUI

struct AccountView: View {
    @EnvironmentObject private var account: AccountStore
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        Form {
            if let signedInAs = account.username {
                Section("Signed in") {
                    HStack {
                        Text("Hacker News user")
                        Spacer()
                        Text(signedInAs).foregroundColor(.secondary)
                    }
                    Button("Sign out", role: .destructive) { Task { await account.signOut() } }
                        .disabled(account.isBusy)
                }
            } else {
                Section("Hacker News account") {
                    TextField("Username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                    Button {
                        Task { await account.signIn(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password) }
                    } label: {
                        if account.isBusy { ProgressView() } else { Text("Sign in") }
                    }
                    .disabled(account.isBusy || username.isEmpty || password.isEmpty)
                }
                Section {
                    Text("Your password is sent to Hacker News over HTTPS and is not saved by this app.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            if let error = account.errorMessage {
                Section { Text(error).foregroundColor(.red) }
            }
        }
        .navigationTitle("Account")
    }
}

struct SubmitStoryView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var url = ""
    @State private var text = ""
    @State private var isTextPost = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            if !account.isSignedIn {
                Section {
                    Text("Sign in to submit a story.").foregroundColor(.secondary)
                    NavigationLink("Sign in to Hacker News") { AccountView() }
                }
            } else {
                Section {
                    TextField("Title", text: $title)
                    Toggle("Text post", isOn: $isTextPost)
                    if isTextPost {
                        TextEditor(text: $text).frame(minHeight: 160)
                    } else {
                        TextField("https://example.com", text: $url)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                if let validationMessage {
                    Section { Text(validationMessage).foregroundColor(.red) }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundColor(.red) }
                }
                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        if isSubmitting { ProgressView() } else { Text("Submit to Hacker News") }
                    }
                    .disabled(isSubmitting || validationMessage != nil)
                }
            }
        }
        .navigationTitle("Submit Story")
        .toolbar { ToolbarItem(placement: .navigationBarLeading) { Button("Cancel") { dismiss() } } }
    }

    @MainActor
    private func submit() async {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            try await account.submitStory(title: title.trimmingCharacters(in: .whitespacesAndNewlines), url: isTextPost ? "" : url.trimmingCharacters(in: .whitespacesAndNewlines), text: isTextPost ? text : "")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var validationMessage: String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a story title." }
        if isTextPost {
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Enter the text for your post." : nil
        }
        let value = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else {
            return "Enter a valid http or https URL."
        }
        return nil
    }
}

struct CommentComposerView: View {
    let parentID: Int
    let isReply: Bool
    let onPosted: (String) async -> Void

    @EnvironmentObject private var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isPosting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextEditor(text: $text).frame(minHeight: 180)
                }
                if let errorMessage { Section { Text(errorMessage).foregroundColor(.red) } }
            }
            .navigationTitle(isReply ? "Reply" : "Add Comment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(isPosting ? "Posting…" : "Post") { Task { await post() } }
                        .disabled(isPosting || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    @MainActor
    private func post() async {
        isPosting = true
        errorMessage = nil
        defer { isPosting = false }
        do {
            let postedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            try await account.postComment(parentID: parentID, text: postedText, isReply: isReply)
            await onPosted(postedText)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

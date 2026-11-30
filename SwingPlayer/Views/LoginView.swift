import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var app

    /// Presented as a sheet to add another account (shows a Cancel button).
    var isSheet = false

    @State private var url = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var error: String?

    private var canSubmit: Bool {
        !url.trimmingCharacters(in: .whitespaces).isEmpty && !username.isEmpty && !password.isEmpty && !isLoading
    }

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.98, green: 0.36, blue: 0.45),
                                                  Color(red: 0.98, green: 0.18, blue: 0.33)],
                                         startPoint: .top, endPoint: .bottom))
                Image(systemName: "music.note")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 92, height: 92)
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)

            VStack(spacing: 6) {
                Text("SwingPlayer").font(.largeTitle.bold())
                Text(isSheet ? "Aggiungi un altro server Navidrome." : "Accedi al tuo server Navidrome per ascoltare la tua musica.")
                    .foregroundStyle(.secondary)
            }

            Form {
                TextField("Server", text: $url, prompt: Text("https://musica.esempio.it"))
                    .textContentType(.URL)
                TextField("Utente", text: $username)
                    .textContentType(.username)
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .onSubmit(submit)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(width: 440, height: 170)

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .frame(maxWidth: 420)
            }

            Button(action: submit) {
                HStack {
                    if isLoading { ProgressView().controlSize(.small) }
                    Text("Accedi")
                }
                .frame(width: 180)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)

            if isSheet {
                Button("Annulla") { app.isAddingAccount = false }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func submit() {
        guard canSubmit else { return }
        isLoading = true
        error = nil
        Task {
            do {
                try await app.login(ServerConfig(url: url, username: username, password: password))
            } catch {
                if !error.isCancellation { self.error = error.localizedDescription }
            }
            isLoading = false
        }
    }
}

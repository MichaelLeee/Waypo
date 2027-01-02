import SwiftUI
import UniformTypeIdentifiers

private struct BackupDocument: FileDocument {
    static let readableContentTypes = [UTType.data]
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct BackupView: View {
    var controller: TunnelController
    @State private var password = ""
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var message = ""

    var body: some View {
        Form {
            Section("Password") {
                SecureField("At least \(Backup.minimumPasswordLength) characters", text: $password)
                Text("The file holds your server passwords. Without this password it cannot be restored.")
                    .font(.footnote)
                    .foregroundStyle(Palette.neutral)
            }
            Section {
                Button("Back Up All Profiles…") {
                    do {
                        document = BackupDocument(data: try controller.backup(password: password))
                        exporting = true
                    } catch {
                        message = error.localizedDescription
                    }
                }
                .disabled(password.count < Backup.minimumPasswordLength)
                Button("Restore From File…") { importing = true }
                    .disabled(password.isEmpty)
                Text(message).font(.footnote)
            }
        }
        .formStyle(.grouped)
        .fileExporter(isPresented: $exporting, document: document, contentType: .data,
                      defaultFilename: "Waypo.waypobackup") { result in
            if case .success = result { message = "Backup saved." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let count = try controller.restore(Data(contentsOf: url), password: password)
                message = "Added \(count) profiles. Your current ones are unchanged."
            } catch {
                message = "Could not restore. Check the password and the file."
            }
        }
    }
}

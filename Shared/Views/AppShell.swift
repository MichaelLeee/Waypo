import SwiftUI

extension EnvironmentValues {
    /// True when a screen is a page of the app and not a sheet.
    @Entry var isPage = false
}

/// A sheet's Done button, absent when the screen is a page.
struct DoneButton: View {
    @Environment(\.isPage) private var isPage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if !isPage {
            Button("Done") { dismiss() }
        }
    }
}

enum AppPage: String, CaseIterable, Identifiable {
    case home, servers, rules, activity, profiles, settings
    var id: Self { self }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .home: "house"
        case .servers: "server.rack"
        case .rules: "arrow.triangle.branch"
        case .activity: "waveform.path.ecg"
        case .profiles: "square.stack"
        case .settings: "gearshape"
        }
    }
}

/// A sidebar on the Mac, tabs on iPhone and iPad.
struct AppShell: View {
    var controller: TunnelController
    var service: ScriptService
    @Binding var selection: TunnelServer.ID?
    @State private var page: AppPage? = .home
    @State private var importing = false

    var body: some View {
#if os(macOS)
        NavigationSplitView {
            List(AppPage.allCases, selection: $page) { item in
                Label(item.title, systemImage: item.symbol).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            content(page ?? .home)
                .environment(\.isPage, true)
                .navigationTitle((page ?? .home).title)
        }
#else
        TabView {
            ForEach([AppPage.home, .rules, .activity, .settings]) { item in
                Tab(item.title, systemImage: item.symbol) {
                    content(item).environment(\.isPage, true)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
#endif
    }

    @ViewBuilder
    private func content(_ page: AppPage) -> some View {
        switch page {
        case .home:
#if os(macOS)
            HStack(spacing: 0) {
                HomeView(controller: controller)
                Divider()
                HomeServerList(controller: controller).frame(width: 280)
            }
            .toolbar {
                Button("Import", systemImage: "square.and.arrow.down") { importing = true }
            }
            .sheet(isPresented: $importing) {
                ImportView(controller: controller)
                    .environment(\.isPage, false)
                    .panelSize()
            }
#else
            ServerListView(controller: controller, service: service, selection: $selection,
                           showsConnectionRow: true)
#endif
        case .servers:
#if os(macOS)
            HStack(spacing: 0) {
                servers.frame(width: 340)
                Divider()
                if let server = controller.configuration.servers.first(where: { $0.id == selection })
                    ?? controller.configuration.servers.first {
                    ServerDetail(controller: controller, server: server)
                } else {
                    ContentUnavailableView("No Server", systemImage: "server.rack")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
#else
            servers
#endif
        case .rules: RulesView(controller: controller)
        case .activity: ConnectionsView(controller: controller)
        case .profiles: ProfilesPage(controller: controller)
        case .settings: SettingsPage(controller: controller, service: service)
        }
    }

    private var servers: some View {
        ServerListView(controller: controller, service: service, selection: $selection)
    }
}

private struct ProfilesPage: View {
    var controller: TunnelController
    @State private var name = ""
    @State private var confirmingDelete = false

    var body: some View {
        Form {
            Section("Profiles") {
                ForEach(controller.profiles) { profile in
                    Button {
                        controller.switchProfile(to: profile.id)
                    } label: {
                        HStack {
                            Label(profile.name, systemImage: "square.stack")
                            Spacer()
                            if profile.id == controller.activeProfileID {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Palette.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Section("New Profile") {
                HStack {
                    TextField("Name", text: $name)
                    Button("Add") {
                        controller.addProfile(named: name)
                        name = ""
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section {
                Button("Delete Current Profile", role: .destructive) {
                    confirmingDelete = true
                }
                .disabled(controller.profiles.count < 2)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete this profile and its servers?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { controller.deleteActiveProfile() }
        }
    }
}

/// The tool screens shown in place, so their toolbar buttons belong to the
/// window and there is nothing to close.
private struct SettingsPage: View {
    enum Panel: String, CaseIterable, Identifiable {
        case groups = "Groups", dns = "DNS", scripts = "Scripts", logs = "Logs", backup = "Backup"
        var id: Self { self }
    }

    var controller: TunnelController
    var service: ScriptService
    @State private var panel = Panel.groups

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $panel) {
                ForEach(Panel.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 420)
            .padding()

            Group {
                switch panel {
                case .groups: GroupsView(controller: controller)
                case .dns: DNSSettingsView(controller: controller)
                case .scripts: ScriptListView(service: service)
                case .logs: LogView(controller: controller)
                case .backup: BackupView(controller: controller)
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

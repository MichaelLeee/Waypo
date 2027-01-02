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
                servers.frame(width: 320)
            }
#else
            ServerListView(controller: controller, service: service, selection: $selection,
                           showsConnectionRow: true)
#endif
        case .servers: servers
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

    var body: some View {
        List {
            ForEach(controller.profiles) { profile in
                Button {
                    controller.switchProfile(to: profile.id)
                } label: {
                    HStack {
                        Text(profile.name)
                        Spacer()
                        if profile.id == controller.activeProfileID {
                            Image(systemName: "checkmark")
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack {
                TextField("New profile name", text: $name)
                Button("Add") {
                    controller.addProfile(named: name)
                    name = ""
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Button("Delete Current Profile", role: .destructive) {
                controller.deleteActiveProfile()
            }
            .disabled(controller.profiles.count < 2)
        }
    }
}

private struct SettingsPage: View {
    enum Panel: String, CaseIterable, Identifiable {
        case groups = "Groups", dns = "DNS", scripts = "Scripts", logs = "Engine Logs"
        var id: Self { self }
    }

    var controller: TunnelController
    var service: ScriptService
    @State private var panel: Panel?

    var body: some View {
        List(Panel.allCases) { item in
            Button(item.rawValue) { panel = item }
        }
        .sheet(item: $panel) { item in
            Group {
                switch item {
                case .groups: GroupsView(controller: controller)
                case .dns: DNSSettingsView(controller: controller)
                case .scripts: ScriptListView(service: service)
                case .logs: LogView(controller: controller)
                }
            }
            .environment(\.isPage, false)
            .panelSize()
        }
    }
}

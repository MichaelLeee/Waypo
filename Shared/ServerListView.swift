import SwiftUI

struct ServerListView: View {
    var controller: TunnelController
    var service: ScriptService
    @Binding var selection: TunnelServer.ID?
    var showsConnectionRow = false

    @State private var search = ""
    @AppStorage("sortByLatency") private var sortByLatency = false

    @State private var editingServer: TunnelServer?
    @State private var showingNewServer = false
    @State private var showingImport = false
    @State private var showingLogs = false
    @State private var showingGroups = false
    @State private var showingConnections = false
    @State private var showingDNS = false
    @State private var showingRules = false
    @State private var showingScripts = false
    @State private var showingNewProfile = false
    @State private var newProfileName = ""
#if os(macOS)
    @State private var systemMode = SystemModeController.shared
#endif

    var body: some View {
        Group {
#if os(macOS)
            list
#else
            NavigationStack { list }
#endif
        }
        .sheet(item: $editingServer) { server in
            ServerEditorView(controller: controller, mode: .edit(server))
        }
        .sheet(isPresented: $showingNewServer) {
            ServerEditorView(controller: controller, mode: .new)
        }
        .sheet(isPresented: $showingImport) {
            ImportView(controller: controller)
        }
        .sheet(isPresented: $showingLogs) {
            LogView(controller: controller)
        }
        .sheet(isPresented: $showingGroups) {
            GroupsView(controller: controller)
        }
        .sheet(isPresented: $showingConnections) {
            ConnectionsView(controller: controller)
        }
        .sheet(isPresented: $showingDNS) {
            DNSSettingsView(controller: controller)
        }
        .sheet(isPresented: $showingRules) {
            RulesView(controller: controller)
        }
        .sheet(isPresented: $showingScripts) {
            ScriptListView(service: service)
        }
        .alert("New Profile", isPresented: $showingNewProfile) {
            TextField("Name", text: $newProfileName)
            Button("Create") {
                controller.addProfile(named: newProfileName)
                newProfileName = ""
            }
            Button("Cancel", role: .cancel) { newProfileName = "" }
        } message: {
            Text("Each profile has its own server list.")
        }
    }

    private var list: some View {
        content
#if os(macOS)
            .toolbar { profileToolbar; systemModeToolbar; toolbarContent }
#else
            .navigationTitle("Servers")
            .toolbar { profileToolbar; toolbarContent }
#endif
            .inlineTitleOnIOS()
            .searchable(text: $search, prompt: "Search servers")
    }

    private var shownServers: [TunnelServer] {
        let matches = controller.configuration.servers.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                || $0.host.localizedCaseInsensitiveContains(search)
        }
        guard sortByLatency else { return matches }
        // Untested and failed servers go last.
        func rank(_ server: TunnelServer) -> Double {
            guard let value = controller.latencies[server.id], value >= 0 else { return .infinity }
            return value
        }
        return matches.sorted { rank($0) < rank($1) }
    }

    @ViewBuilder
    private var content: some View {
        if controller.configuration.servers.isEmpty {
            VStack(spacing: 12) {
                WaypoEmptyState("No Servers",
                                systemImage: "server.rack",
                                message: "Paste a link, URL or JSON to get started.")
                Button("Paste or Import…") { showingImport = true }
                    .buttonStyle(.borderedProminent)
                Button("Add Manually") { showingNewServer = true }
            }
        } else {
#if os(macOS)
            List(selection: $selection) {
                subscriptionSection
                rows
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                systemModeFooter
            }
#else
            List {
                if showsConnectionRow {
                    Section("Tunnel") {
                        ConnectionStatusRow(controller: controller)
                        if let error = controller.lastError {
                            ErrorText(error, alignment: .leading)
                        }
                    }
                }
                subscriptionSection
                Section("Servers") {
                    rows
                }
            }
#endif
        }
    }

    /// Present only when the profile on screen came from a remote source. This
    /// is where the account reading lives once the import sheet is closed —
    /// without it, a source that reports a quota would only ever show it once.
    @ViewBuilder
    private var subscriptionSection: some View {
        if let subscription = controller.activeProfile?.subscription {
            Section("Subscription") {
                SubscriptionSummary(userInfo: subscription.userInfo,
                                    lastUpdated: subscription.lastUpdated,
                                    lastError: subscription.lastError)
                Button {
                    Task {
                        await controller.refreshSubscription(for: controller.activeProfileID,
                                                              force: true)
                    }
                } label: {
                    Label("Refresh Now", systemImage: "arrow.clockwise")
                }
                .disabled(controller.isRefreshingSubscription)
                if controller.isRefreshingSubscription {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Checking the source…")
                            .foregroundStyle(Palette.neutral)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var rows: some View {
        ForEach(shownServers, id: \.id) { server in
            ServerRow(
                server: server,
                isActive: controller.isActiveServer(server.id),
                latency: controller.latencies[server.id]
            )
#if os(macOS)
                .tag(server.id)
                .contextMenu {
                    rowMenu(server)
                }
#else
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        controller.deleteServer(server.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    Button {
                        controller.setActiveServer(server.id)
                    } label: {
                        Label("Activate", systemImage: "checkmark.circle")
                    }
                    .tint(.blue)
                }
                .contextMenu {
                    rowMenu(server)
                }
#endif
        }
    }

    @ViewBuilder
    private func rowMenu(_ server: TunnelServer) -> some View {
        Button {
            Task { await controller.checkLatency(for: server.id) }
        } label: {
            Label("Test Latency", systemImage: "antenna.radiowaves.left.and.right")
        }
        Button("Set as Active") {
            controller.setActiveServer(server.id)
        }
        Button("Edit…") {
            editingServer = server
        }
        Divider()
        Button("Delete", role: .destructive) {
            controller.deleteServer(server.id)
        }
    }

    private var profileToolbar: some ToolbarContent {
        ToolbarItem {
            Menu {
                ForEach(controller.profiles) { profile in
                    Button {
                        controller.switchProfile(to: profile.id)
                    } label: {
                        if profile.id == controller.activeProfileID {
                            Label(profile.name, systemImage: "checkmark")
                        } else {
                            Text(profile.name)
                        }
                    }
                }
                Divider()
                Button {
                    showingNewProfile = true
                } label: {
                    Label("New Profile…", systemImage: "plus")
                }
                if controller.profiles.count > 1 {
                    Button(role: .destructive) {
                        controller.deleteActiveProfile()
                    } label: {
                        Label("Delete Active Profile", systemImage: "trash")
                    }
                }
            } label: {
                Label(controller.activeProfile?.name ?? "Profile", systemImage: "square.stack.3d.up")
            }
        }
    }

#if os(macOS)
    private var systemModeToolbar: some ToolbarContent {
        ToolbarItem {
            Button {
                systemMode.toggle(configuration: controller.configuration)
            } label: {
                if systemMode.isRunning {
                    Label("Stop System Mode", systemImage: "stop.circle")
                } else {
                    Label("System Mode", systemImage: "globe")
                }
            }
            .disabled(systemMode.isBusy || controller.configuration.servers.isEmpty)
        }
    }

    private var systemModeFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(systemMode.isRunning ? Palette.positive : Palette.neutral)
                    .frame(width: 8, height: 8)
                Text(systemMode.isRunning
                     ? "Connected · \(controller.configuration.servers.first?.name ?? "")"
                     : "Not connected")
                    .lineLimit(1)
                Spacer()
                Button(systemMode.isRunning ? "Stop" : "Start") {
                    systemMode.toggle(configuration: controller.configuration)
                }
                .buttonStyle(.borderedProminent)
                .disabled(systemMode.isBusy)
            }
            if let error = systemMode.lastError {
                ErrorText(error, alignment: .leading)
                Text(hint(for: error))
                    .font(.footnote)
                    .foregroundStyle(Palette.neutral)
            } else if systemMode.isRunning, let traffic = systemMode.traffic {
                Text("\(byteCount(traffic.bytesIn)) in · \(byteCount(traffic.bytesOut)) out")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Palette.neutral)
            }
        }
        .padding(10)
        .background(.bar)
    }

    private func hint(for error: String) -> String {
        if error.contains("engine library") { return "Rebuild the app with the engine linked." }
        if error.contains("-128") { return "The admin prompt was cancelled. Try again and approve it." }
        return "Check the server's address, password and method, or try another server."
    }

    private func byteCount(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
    }
#endif

    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup {
            Toggle(isOn: $sortByLatency) {
                Label("Sort by Latency", systemImage: "arrow.up.arrow.down")
            }
            Button {
                showingNewServer = true
            } label: {
                Label("Add Server", systemImage: "plus")
            }
            Button {
                showingImport = true
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }
#if os(macOS)
            // Nine buttons do not fit a window toolbar, so the panel screens
            // live behind one menu.
            Menu {
                panelsMenuItems
            } label: {
                Label("Panels", systemImage: "ellipsis.circle")
            }
#else
            Button {
                showingGroups = true
            } label: {
                Label("Groups", systemImage: "rectangle.stack")
            }
            Button {
                showingConnections = true
            } label: {
                Label("Connections", systemImage: "point.3.connected.trianglepath.dotted")
            }
            Button {
                showingDNS = true
            } label: {
                Label("DNS", systemImage: "arrow.triangle.branch")
            }
            Button {
                showingRules = true
            } label: {
                Label("Rules", systemImage: "arrow.3.trianglepath")
            }
            Button {
                showingLogs = true
            } label: {
                Label("Engine Logs", systemImage: "doc.text")
            }
            Button {
                showingScripts = true
            } label: {
                Label("Scripts", systemImage: "curlybraces")
            }
#endif
            Button {
                Task { await controller.checkAllLatencies() }
            } label: {
                Label("Test Latency", systemImage: "antenna.radiowaves.left.and.right")
            }
            .disabled(controller.isTestingLatency)
            Button {
                if let id = selection,
                   let server = controller.configuration.servers.first(where: { $0.id == id }) {
                    editingServer = server
                }
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .disabled(selection == nil)
        }
    }

    @ViewBuilder
    private var panelsMenuItems: some View {
        Button {
            showingGroups = true
        } label: {
            Label("Groups", systemImage: "rectangle.stack")
        }
        Button {
            showingConnections = true
        } label: {
            Label("Connections", systemImage: "point.3.connected.trianglepath.dotted")
        }
        Button {
            showingDNS = true
        } label: {
            Label("DNS", systemImage: "arrow.triangle.branch")
        }
        Button {
            showingRules = true
        } label: {
            Label("Rules", systemImage: "arrow.3.trianglepath")
        }
        Button {
            showingLogs = true
        } label: {
            Label("Engine Logs", systemImage: "doc.text")
        }
        Button {
            showingScripts = true
        } label: {
            Label("Scripts", systemImage: "curlybraces")
        }
    }
}

struct ServerRow: View {
    var server: TunnelServer
    var isActive: Bool
    var latency: Double?

    @ScaledMetric(relativeTo: .body) private var iconSize = Metrics.rowIconSize

    var body: some View {
        HStack(spacing: 10) {
            glyph
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                Text(verbatim: "\(server.host):\(server.port)")
                    .font(.footnote)
                    .foregroundStyle(Palette.neutral)
            }
            Spacer()
            if let latency {
                Text(LatencyLevel.label(milliseconds: latency))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(LatencyLevel(milliseconds: latency).color)
                    .contentTransition(.numericText())
                    .animation(.default, value: latency)
            }
            if isActive {
                StatusPill("In Use", tone: .positive)
            }
        }
    }

    @ViewBuilder
    private var glyph: some View {
        if let custom = server.icon?.trimmingCharacters(in: .whitespaces), !custom.isEmpty {
            Text(custom)
                .font(.title3)
                .frame(width: iconSize)
        } else {
            Image(systemName: TransportStyle.symbol(for: server.transport))
                .foregroundStyle(Palette.accent)
                .frame(width: iconSize)
        }
    }
}

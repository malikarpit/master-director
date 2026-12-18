import SwiftUI
import AudioRouterCore

public enum ActiveViewTab: String, CaseIterable, Identifiable {
    case mixer = "Mixer"
    case matrix = "Matrix"
    case graph = "Graph"

    public var id: String { rawValue }
}

/// The primary day-to-day AudioRouter control surface: a professional mixer window.
public struct MixerView: View {
    @ObservedObject public var viewModel: MixerViewModel
    @ObservedObject public var graphViewModel: GraphViewModel
    @ObservedObject private var onboardingState: OnboardingState = .shared
    @State private var activeTab: ActiveViewTab = .mixer
    @State private var routePickerSource: MixerChannel? = nil
    @State private var showOnlyActiveSources: Bool = true
    @State private var isPermissionBannerDismissed: Bool = false

    public init(viewModel: MixerViewModel, graphViewModel: GraphViewModel? = nil) {
        self.viewModel = viewModel
        self.graphViewModel = graphViewModel ?? GraphViewModel(engine: viewModel.engine)
    }

    private var displayedChannels: [MixerChannel] {
        if !showOnlyActiveSources {
            return viewModel.channels
        }
        let activeOrRouted = viewModel.channels.filter { $0.availability.isAvailable || !$0.activeRoutes.isEmpty }
        if !activeOrRouted.isEmpty {
            return activeOrRouted
        }
        let userApps = viewModel.channels.filter { channel in
            let id = channel.bundleIdentifier ?? ""
            let isDaemon = id.hasPrefix("com.apple.avconferenced") ||
                           id.hasPrefix("com.apple.assistantd") ||
                           id.hasPrefix("com.apple.accessibility") ||
                           id.hasPrefix("com.apple.cmio") ||
                           id.hasPrefix("com.apple.cloudpaird") ||
                           id.hasPrefix("com.apple.CoreSpeech") ||
                           id.hasPrefix("com.apple.universalaccessd") ||
                           id.hasPrefix("com.apple.SiriSetup") ||
                           id.hasPrefix("com.apple.audiomxd") ||
                           id.hasPrefix("systemsoundserverd") ||
                           channel.title.isEmpty
            return !isDaemon
        }
        return userApps.isEmpty ? viewModel.channels : userApps
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top Toolbar Chassis
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AppColorTokens.accentCyan)
                    Text("AudioRouter")
                        .font(AppTypography.title)
                        .foregroundColor(AppColorTokens.textPrimary)
                }

                StatusBadge(state: viewModel.executionState)

                ProfileToolbarView(
                    activeProfile: viewModel.activeProfile,
                    availableProfiles: viewModel.availableProfiles,
                    onSelectProfile: { id in
                        Task { await viewModel.activateProfile(id) }
                    },
                    onSaveAsNew: { name in
                        Task { await viewModel.saveCurrentAsProfile(name: name) }
                    },
                    onDeleteProfile: { id in
                        Task { await viewModel.deleteProfile(id) }
                    }
                )

                Spacer()

                // Unified Tab Switcher (Mixer vs Matrix vs Graph)
                Picker("", selection: $activeTab) {
                    ForEach(ActiveViewTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 200)

                // Active Sources Filter Toggle (Mixer Mode)
                if activeTab == .mixer {
                    Button(action: { showOnlyActiveSources.toggle() }) {
                        HStack(spacing: 4) {
                            Image(systemName: showOnlyActiveSources ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                .font(.system(size: 11))
                            Text(showOnlyActiveSources ? "Active" : "All")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(showOnlyActiveSources ? AppColorTokens.accentCyan : AppColorTokens.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(showOnlyActiveSources ? AppColorTokens.accentCyan.opacity(0.12) : Color.white.opacity(0.04))
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Toggle between active audio applications and dormant background daemons")
                }

                Button(action: {
                    Task { await viewModel.refresh() }
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(AppColorTokens.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Refresh Audio Devices & Processes")

                Button(action: {
                    onboardingState.presentOnboarding()
                }) {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(AppColorTokens.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Onboarding & Setup Guide")
                .accessibilityIdentifier("OpenOnboardingButton")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(AppColorTokens.surfaceGraphite)
            .overlay(
                Divider().background(AppColorTokens.cardBorder),
                alignment: .bottom
            )

            // Permission Warning Banner (if not authorized and not dismissed)
            if onboardingState.permissionStatus != .authorized && !isPermissionBannerDismissed {
                PermissionBannerView(
                    status: onboardingState.permissionStatus,
                    onOpenSettings: { onboardingState.openSystemSettings() },
                    onDismiss: { isPermissionBannerDismissed = true }
                )
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            // Main Body Content
            ZStack {
                AppColorTokens.backgroundDark.ignoresSafeArea()

                switch activeTab {
                case .mixer:
                    mixerContent
                case .matrix:
                    RoutingMatrixView(
                        sources: viewModel.channels,
                        destinations: viewModel.destinations,
                        onToggleRoute: { sourceID, destID, existingRouteID in
                            Task {
                                if let rID = existingRouteID {
                                    await viewModel.deleteRoute(routeID: rID)
                                } else {
                                    await viewModel.createRoute(sourceID: sourceID, destinationID: destID)
                                }
                            }
                        }
                    )
                case .graph:
                    GraphView(viewModel: graphViewModel)
                }
            }
        }
        .frame(minWidth: 700, minHeight: 480)
        .sheet(isPresented: $onboardingState.showOnboardingSheet) {
            OnboardingWelcomeView(
                onboardingState: onboardingState,
                onGetStarted: {
                    onboardingState.completeOnboarding()
                }
            )
        }
        .sheet(item: $routePickerSource) { source in
            RoutePicker(
                sourceChannel: source,
                destinations: viewModel.destinations,
                onSelectDestination: { destID in
                    routePickerSource = nil
                    Task {
                        await viewModel.createRoute(sourceID: source.id, destinationID: destID)
                    }
                },
                onDismiss: {
                    routePickerSource = nil
                }
            )
            .padding(16)
        }
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }

    @ViewBuilder
    private var mixerContent: some View {
        if viewModel.channels.isEmpty && viewModel.destinations.isEmpty {
            EmptyStateView()
        } else {
            VStack(spacing: 0) {
                // Filter Bar Chip (if dormant sources are hidden)
                if showOnlyActiveSources && displayedChannels.count < viewModel.channels.count {
                    HStack(spacing: 6) {
                        Text("Showing \(displayedChannels.count) active apps")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(AppColorTokens.textSecondary)
                        Text("•")
                            .font(.system(size: 10))
                            .foregroundColor(AppColorTokens.textMuted)
                        Button(action: { showOnlyActiveSources = false }) {
                            Text("Show \(viewModel.channels.count - displayedChannels.count) dormant background services")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(AppColorTokens.accentCyan)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                }

                HStack(alignment: .top, spacing: 16) {
                    // Sources Rack (Horizontal and Vertical Scrolling)
                    ScrollView([.horizontal, .vertical], showsIndicators: true) {
                        HStack(alignment: .top, spacing: AppLayout.stripSpacing) {
                            ForEach(displayedChannels) { channel in
                                SourceChannelStrip(
                                    channel: channel,
                                    destinations: viewModel.destinations,
                                    telemetry: viewModel.telemetry,
                                    onAddRoute: {
                                        routePickerSource = channel
                                    },
                                    onGainChanged: { rID, g in
                                        Task { await viewModel.setGain(routeID: rID, gain: g) }
                                    },
                                    onMuteToggled: { rID, m in
                                        Task { await viewModel.setMute(routeID: rID, isMuted: m) }
                                    },
                                    onBalanceChanged: { rID, b in
                                        Task { await viewModel.setBalance(routeID: rID, balance: b) }
                                    },
                                    onEnabledToggled: { rID, e in
                                        Task { await viewModel.setEnabled(routeID: rID, isEnabled: e) }
                                    },
                                    onDeleteRoute: { rID in
                                        Task { await viewModel.deleteRoute(routeID: rID) }
                                    }
                                )
                            }
                        }
                        .padding(16)
                    }

                    Divider()
                        .background(AppColorTokens.cardBorder)

                    // Master Destination Rack (Docked on the Right)
                    ScrollView([.horizontal, .vertical], showsIndicators: true) {
                        HStack(alignment: .top, spacing: AppLayout.stripSpacing) {
                            ForEach(viewModel.destinations) { destination in
                                DestinationChannelStrip(
                                    destination: destination,
                                    sources: viewModel.channels,
                                    telemetry: viewModel.telemetry
                                )
                            }
                        }
                        .padding(16)
                    }
                    .frame(maxWidth: 380)
                }
            }
        }
    }
}

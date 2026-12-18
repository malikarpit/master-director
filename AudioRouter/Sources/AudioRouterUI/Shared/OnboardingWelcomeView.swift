import SwiftUI
import AudioRouterCore

/// First-launch onboarding modal introducing AudioRouter capabilities and guiding permission setup.
public struct OnboardingWelcomeView: View {
    @ObservedObject public var onboardingState: OnboardingState
    public let onGetStarted: () -> Void

    public init(
        onboardingState: OnboardingState = .shared,
        onGetStarted: @escaping () -> Void = { OnboardingState.shared.completeOnboarding() }
    ) {
        self.onboardingState = onboardingState
        self.onGetStarted = onGetStarted
    }

    public var body: some View {
        VStack(spacing: 24) {
            // Header Hero
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(AppColorTokens.accentCyan.opacity(0.15))
                        .frame(width: 64, height: 64)

                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(AppColorTokens.accentCyan)
                }

                Text("Welcome to AudioRouter")
                    .font(AppTypography.headline)
                    .foregroundColor(AppColorTokens.textPrimary)

                Text("Professional application audio routing, per-app mixing, and automation for macOS.")
                    .font(AppTypography.body)
                    .foregroundColor(AppColorTokens.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            .padding(.top, 10)

            // 3 Key Steps / Principles
            VStack(alignment: .leading, spacing: 16) {
                FeatureRow(
                    icon: "waveform.circle.fill",
                    color: AppColorTokens.accentCyan,
                    title: "Driverless Native Core Audio",
                    description: "Zero third-party kernel extensions or virtual audio drivers. AudioRouter operates driverless via macOS Core Audio process taps."
                )

                FeatureRow(
                    icon: "lock.shield.fill",
                    color: AppColorTokens.accentGreen,
                    title: "Privacy First & Strict TCC",
                    description: "Screen & System Audio Recording permission is required exclusively for process-level audio routing. Audio is never recorded to disk or uploaded."
                )

                FeatureRow(
                    icon: "safari.fill",
                    color: AppColorTokens.accentAmber,
                    title: "Granular Safari Tab Identity",
                    description: "Distinguishes YouTube, Spotify, and meeting tabs via an optional lightweight companion extension without reading page contents or cookies."
                )
            }
            .padding(.horizontal, 16)

            // Permission Banner
            PermissionBannerView(
                status: onboardingState.permissionStatus,
                onOpenSettings: {
                    onboardingState.openSystemSettings()
                }
            )
            .padding(.horizontal, 8)

            Divider()
                .background(AppColorTokens.cardBorder)

            // Footer Actions
            HStack(spacing: 12) {
                Button("Skip Setup") {
                    onboardingState.completeOnboarding()
                }
                .font(AppTypography.body)
                .foregroundColor(AppColorTokens.textSecondary)
                .buttonStyle(.plain)
                .accessibilityIdentifier("SkipOnboardingButton")

                Spacer()

                Button(action: {
                    onboardingState.openSystemSettings()
                    onGetStarted()
                }) {
                    Text("Grant Permission & Get Started")
                        .font(AppTypography.captionBold)
                        .foregroundColor(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(AppColorTokens.accentCyan)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("GetStartedButton")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
        }
        .padding(24)
        .frame(width: 520)
        .background(AppColorTokens.surfaceElevated)
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppColorTokens.cardBorder, lineWidth: 1)
        )
        .accessibilityIdentifier("OnboardingWelcomeView")
    }
}

private struct FeatureRow: View {
    let icon: String
    let color: Color
    let title: String
    let description: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundColor(color)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTypography.captionBold)
                    .foregroundColor(AppColorTokens.textPrimary)

                Text(description)
                    .font(AppTypography.caption)
                    .foregroundColor(AppColorTokens.textSecondary)
            }
        }
    }
}

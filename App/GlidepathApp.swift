import SwiftUI

@main
struct GlidepathApp: App {
    @State private var model = AppModel()
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(lock)
                // Follows the iPhone, except when the screen tests ask for dark.
                .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-dark") ? .dark : nil)
                .onChange(of: phase, initial: true) { _, new in
                    lock.phaseChanged(new, protects: model.lockEnabled && !model.isLinking)
                    if new == .active { model.becameActive() }
                }
                // glidepath://oauth-return only needs to bring the app forward. The open
                // bank sign-in sheet carries on by itself.
                .onOpenURL { _ in }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.mode == .none {
            WelcomeView()
        } else {
            MainTabs()
        }
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case today, transactions, spending, accounts
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .today: return "sun.horizon.fill"
        case .transactions: return "list.bullet"
        case .spending: return "chart.bar.fill"
        case .accounts: return "building.columns.fill"
        }
    }
}

struct MainTabs: View {
    @State private var tab: AppTab = .today

    var body: some View {
        if #available(iOS 26, *) {
            // The system tab bar already floats and is made of Liquid Glass here.
            TabView(selection: $tab) {
                ForEach(AppTab.allCases) { t in
                    Tab(t.title, systemImage: t.icon, value: t) { page(t) }
                }
            }
        } else {
            TabView(selection: $tab) {
                ForEach(AppTab.allCases) { t in
                    page(t)
                        .toolbar(.hidden, for: .tabBar)
                        .safeAreaInset(edge: .bottom) { FloatingTabBar(tab: $tab) }
                        .tag(t)
                }
            }
        }
    }

    @ViewBuilder private func page(_ t: AppTab) -> some View {
        switch t {
        case .today: TodayView(tab: $tab)
        case .transactions: TransactionsView()
        case .spending: SpendingView()
        case .accounts: AccountsView()
        }
    }
}

/// Stands in for Liquid Glass before iOS 26.
struct FloatingTabBar: View {
    @Binding var tab: AppTab
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { t in
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { tab = t }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon).font(.system(size: 18, weight: .semibold))
                        Text(t.title).font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(tab == t ? Color.accentColor : .secondary)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background {
                        if tab == t {
                            Capsule().fill(Color.primary.opacity(0.08))
                                .matchedGeometryEffect(id: "selected", in: space)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(tab == t ? [.isSelected, .isButton] : .isButton)
                .accessibilityShowsLargeContentViewer {
                    Image(systemName: t.icon)
                    Text(t.title)
                }
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
        .padding(.horizontal, 20)
        .padding(.bottom, 4)
    }
}

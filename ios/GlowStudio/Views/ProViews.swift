import SwiftUI
import StoreKit

/// Kjøpsside for Glow Studio Pro: hva du får, tre måter å betale på, og gjenoppretting.
struct ProView: View {
    @ObservedObject var pro = ProStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selected = ProStore.yearly

    private let features: [(String, Color, String, String)] = [
        ("music.note", .pink, String(localized: "Music sync"), String(localized: "The lights follow the music in the room.")),
        ("bolt.fill", .orange, String(localized: "Automation"), String(localized: "Wake-up, bedtime, timers and scenes at set times – runs on the Bridge.")),
        ("cube.transparent", .cyan, String(localized: "My home in 3D"), String(localized: "Scan your rooms and see the light in 3D and AR.")),
        ("globe.europe.africa.fill", .blue, String(localized: "Control from away"), String(localized: "Control your lights when you are not home.")),
        ("applewatch", .green, String(localized: "Apple Watch and Apple TV"), String(localized: "Glow Studio on your wrist and on the big screen.")),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(LinearGradient(colors: [.yellow, .orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Text("Glow Studio Pro").font(.largeTitle.bold())
                        Text(String(localized: "One purchase unlocks Glow Studio on iPhone, iPad, Apple Watch and Apple TV."))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)

                    if pro.isPro && !ProStore.forced {
                        Label(String(localized: "You have Glow Studio Pro") + (pro.planName.map { " · \($0)" } ?? ""), systemImage: "checkmark.seal.fill")
                            .font(.headline).foregroundStyle(.green)
                            .padding().frame(maxWidth: .infinity).glassCard(corner: 18)
                    }

                    VStack(spacing: 0) {
                        ForEach(features.indices, id: \.self) { i in
                            let f = features[i]
                            HStack(alignment: .top, spacing: 14) {
                                IconBadge(symbol: f.0, color: f.1)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.2).font(.headline)
                                    Text(f.3).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 10)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .glassCard(corner: 20)

                    if !(pro.isPro && !ProStore.forced) {
                        plans
                        Button {
                            if let p = pro.product(selected) { Task { await pro.buy(p); if pro.isPro { dismiss() } } }
                        } label: {
                            HStack {
                                if pro.busy { ProgressView().tint(.white) }
                                Text(String(localized: "Continue")).font(.headline)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 16)
                            .background(Theme.accent, in: Capsule())
                            .foregroundStyle(.white)
                        }
                        .disabled(pro.busy || pro.product(selected) == nil)
                    }

                    if let m = pro.message { Text(m).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center) }

                    VStack(spacing: 8) {
                        Button(String(localized: "Restore purchases")) { Task { await pro.restore() } }
                            .font(.subheadline.weight(.semibold))
                        Text(String(localized: "Monthly and yearly renew automatically until you cancel. You can cancel at any time in Settings → Apple ID → Subscriptions. Forever is a one-time purchase. Rooms, lights, scenes and widgets are always free."))
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        HStack(spacing: 16) {
                            Link(String(localized: "Terms of use"), destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                            NavigationLink(String(localized: "Privacy")) {
                                InfoPage(title: String(localized: "Privacy"), symbol: "lock.shield.fill", color: .gray, paragraphs: InfoPage.privacy(remote: false))
                            }
                        }
                        .font(.caption)
                    }
                    .padding(.bottom, 20)
                }
                .padding(.horizontal, 20)
            }
            .background(GlowBackground(colors: [Theme.accent, .pink, .orange]))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Close")) { dismiss() } } }
            .task { await pro.load() }
        }
    }

    private var plans: some View {
        VStack(spacing: 10) {
            if pro.products.isEmpty {
                if pro.loading { ProgressView() }
                else {
                    Text(String(localized: "The App Store is not available right now. Try again later."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(pro.products, id: \.id) { p in
                let on = selected == p.id
                Button { selected = p.id; Haptics.tap() } label: {
                    HStack {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(on ? Theme.accent : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(ProPlansList.title(p.id)).font(.headline)
                                if p.id == ProStore.yearly {
                                    Text(String(localized: "Best value")).font(.caption2.bold())
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(Color.green.opacity(0.25), in: Capsule()).foregroundStyle(.green)
                                }
                            }
                            if let intro = p.subscription?.introductoryOffer, intro.paymentMode == .freeTrial {
                                Text(String(localized: "Free for \(intro.period.value) \(Self.unit(intro.period.unit, intro.period.value))"))
                                    .font(.caption).foregroundStyle(.green)
                            }
                        }
                        Spacer()
                        Text(ProPlansList.price(p)).font(.subheadline.weight(.semibold)).multilineTextAlignment(.trailing)
                    }
                    .padding(16)
                    .glassCard(tint: on ? Theme.accent.opacity(0.18) : nil, corner: 18)
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
        }
    }

    static func unit(_ u: Product.SubscriptionPeriod.Unit, _ n: Int) -> String {
        switch u {
        case .day: n == 1 ? String(localized: "day") : String(localized: "days")
        case .week: n == 1 ? String(localized: "week") : String(localized: "weeks")
        case .month: n == 1 ? String(localized: "month") : String(localized: "months")
        case .year: n == 1 ? String(localized: "year") : String(localized: "years")
        @unknown default: ""
        }
    }
}

/// Viser innholdet hvis du har Pro – ellers en pen «lås opp»-side for funksjonen.
struct ProGate<Content: View>: View {
    @ObservedObject var pro = ProStore.shared
    let symbol: String
    let color: Color
    let title: String
    let text: String
    @ViewBuilder var content: () -> Content
    @State private var showPro = false

    var body: some View {
        if pro.isPro {
            content()
        } else {
            NavigationStack {
                VStack(spacing: 18) {
                    Spacer()
                    IconBadge(symbol: symbol, color: color).scaleEffect(1.8).padding(.bottom, 10)
                    Text(title).font(.title.bold())
                    Text(text).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 30)
                    Button { showPro = true } label: {
                        Label(String(localized: "Unlock with Glow Studio Pro"), systemImage: "sparkles")
                            .font(.headline).padding(.horizontal, 22).padding(.vertical, 14)
                            .background(Theme.accent, in: Capsule()).foregroundStyle(.white)
                    }
                    .padding(.top, 6)
                    Spacer(); Spacer()
                }
                .frame(maxWidth: .infinity)
                .background(GlowBackground(colors: [color, Theme.accent]))
            }
            .sheet(isPresented: $showPro) { ProView() }
        }
    }
}

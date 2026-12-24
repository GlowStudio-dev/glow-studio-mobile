import Foundation
import StoreKit
import SwiftUI

/// Glow Studio Pro – ett kjøp som gjelder iPhone, iPad, Apple Watch og Apple TV (Universal Purchase).
/// Tre måter å kjøpe på: månedlig, årlig eller for alltid. Prisene settes i App Store Connect.
/// Grunnfunksjonene (rom, lys, scener, widgets) er gratis for alltid.
@MainActor
final class ProStore: ObservableObject {
    static let shared = ProStore()

    static let monthly = "no.hildrehyn.glowstudio.pro.monthly"
    static let yearly = "no.hildrehyn.glowstudio.pro.yearly"
    static let lifetime = "no.hildrehyn.glowstudio.pro.lifetime"
    static let ids = [monthly, yearly, lifetime]

    @Published private(set) var isPro: Bool
    @Published private(set) var plan: String?
    @Published private(set) var products: [Product] = []
    @Published private(set) var loading = false
    @Published var busy = false
    @Published var message: String?

    private var updates: Task<Void, Never>?
    private let cacheKey = "glow.pro.cached"

    /// Skjermbilder og demo i skyen: -GlowDemo YES eller -GlowPro YES låser opp alt (kjøp kan likevel testes).
    static var forced: Bool {
        #if GLOW_UNLOCKED
        return true     // din egen testversjon (usignert IPA via Sideloadly) – App Store-kjøp virker ikke der
        #else
        return UserDefaults.standard.bool(forKey: "GlowPro") || UserDefaults.standard.bool(forKey: "GlowDemo")
        #endif
    }

    private init() {
        isPro = Self.forced || UserDefaults.standard.bool(forKey: cacheKey)
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh(); await load() }
    }

    deinit { updates?.cancel() }

    func load() async {
        guard products.isEmpty, !loading else { return }
        loading = true
        defer { loading = false }
        let order = Self.ids
        if let p = try? await Product.products(for: Self.ids) {
            products = p.sorted { (order.firstIndex(of: $0.id) ?? 9) < (order.firstIndex(of: $1.id) ?? 9) }
        }
    }

    /// Leser kjøpene fra App Store (også fra andre enheter med samme Apple-ID).
    func refresh() async {
        var found: String?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, Self.ids.contains(t.productID), t.revocationDate == nil else { continue }
            if let exp = t.expirationDate, exp < Date() { continue }
            if found == nil || t.productID == Self.lifetime { found = t.productID }
        }
        plan = found
        isPro = Self.forced || found != nil
        UserDefaults.standard.set(found != nil, forKey: cacheKey)
    }

    func buy(_ product: Product) async {
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let v):
                if case .verified(let t) = v { await t.finish() }
                await refresh()
            case .pending:
                message = String(localized: "The purchase is waiting for approval.")
            default:
                break
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func restore() async {
        busy = true
        defer { busy = false }
        do { try await AppStore.sync() } catch { message = error.localizedDescription }
        await refresh()
        if !isPro { message = String(localized: "No earlier purchase was found for this Apple ID.") }
    }

    func product(_ id: String) -> Product? { products.first { $0.id == id } }

    var planName: String? {
        switch plan {
        case Self.monthly: String(localized: "Monthly")
        case Self.yearly: String(localized: "Yearly")
        case Self.lifetime: String(localized: "Forever")
        default: nil
        }
    }
}

/// Enkel låst skjerm for Apple Watch og Apple TV (der viser vi kjøpsknappene direkte).

struct ProPlansList: View {
    @ObservedObject var pro = ProStore.shared

    var body: some View {
        VStack(spacing: 10) {
            if pro.products.isEmpty {
                ProgressView().task { await pro.load() }
            }
            ForEach(pro.products, id: \.id) { p in
                Button { Task { await pro.buy(p) } } label: {
                    VStack(spacing: 2) {
                        Text(Self.title(p.id)).font(.headline)
                        Text(Self.price(p)).font(.footnote)
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(pro.busy)
            }
            Button(String(localized: "Restore purchases")) { Task { await pro.restore() } }
                .font(.footnote)
                .disabled(pro.busy)
            if let m = pro.message { Text(m).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center) }
        }
    }

    static func title(_ id: String) -> String {
        switch id {
        case ProStore.monthly: String(localized: "Monthly")
        case ProStore.yearly: String(localized: "Yearly")
        default: String(localized: "Forever")
        }
    }

    static func price(_ p: Product) -> String {
        switch p.id {
        case ProStore.monthly: String(localized: "\(p.displayPrice) per month")
        case ProStore.yearly: String(localized: "\(p.displayPrice) per year")
        default: String(localized: "\(p.displayPrice) once")
        }
    }
}

struct ProLockedScreen: View {
    @ObservedObject var pro = ProStore.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(.yellow)
                Text("Glow Studio Pro").font(.title3.bold())
                Text(String(localized: "One purchase unlocks Glow Studio on iPhone, iPad, Apple Watch and Apple TV."))
                    .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                ProPlansList()
            }
            .padding()
        }
    }
}

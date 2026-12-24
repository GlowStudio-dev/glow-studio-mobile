package no.hildrehyn.glowstudio.pro

import android.app.Activity
import android.content.Context
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClient.ProductType
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/** Et kjøpsvalg på kjøpssiden: månedlig, årlig eller for alltid. */
data class ProPlan(val id: String, val details: ProductDetails, val offerToken: String?, val price: String, val freeTrial: String?)

/**
 * Glow Studio Pro på Android (Google Play Billing).
 * Play Console: abonnement «glow_pro» med basisplanene «monthly» og «yearly», og engangsproduktet «glow_pro_lifetime».
 * Grunnfunksjonene (rom, lys, scener, widget) er gratis for alltid.
 */
object ProStore {
    const val SUB = "glow_pro"
    const val LIFETIME = "glow_pro_lifetime"
    const val MONTHLY = "monthly"
    const val YEARLY = "yearly"

    private val _isPro = MutableStateFlow(false)
    val isPro: StateFlow<Boolean> = _isPro
    private val _plans = MutableStateFlow<List<ProPlan>>(emptyList())
    val plans: StateFlow<List<ProPlan>> = _plans
    private val _active = MutableStateFlow<String?>(null)
    val active: StateFlow<String?> = _active
    private val _message = MutableStateFlow<String?>(null)
    val message: StateFlow<String?> = _message

    private var client: BillingClient? = null
    private var forced = false
    private lateinit var prefs: android.content.SharedPreferences

    fun init(ctx: Context, demo: Boolean) {
        prefs = ctx.getSharedPreferences("glow_pro", Context.MODE_PRIVATE)
        // testversjonen (debug-APK) har alt låst opp – Google Play-kjøp virker bare i versjonen fra Play
        forced = demo || no.hildrehyn.glowstudio.BuildConfig.DEBUG
        _isPro.value = forced || prefs.getBoolean("cached", false)
        if (client != null) { refresh(); return }
        client = BillingClient.newBuilder(ctx.applicationContext)
            .setListener { result, purchases -> if (result.responseCode == BillingResponseCode.OK) handle(purchases.orEmpty(), fromBuy = true) }
            .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
            .enableAutoServiceReconnection()
            .build()
        client?.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(result: BillingResult) {
                if (result.responseCode == BillingResponseCode.OK) { refresh(); loadPlans() }
            }
            override fun onBillingServiceDisconnected() {}
        })
    }

    fun setDemo(demo: Boolean) { forced = demo || no.hildrehyn.glowstudio.BuildConfig.DEBUG; _isPro.value = forced || _active.value != null }

    private fun loadPlans() {
        val c = client ?: return
        val sub = QueryProductDetailsParams.newBuilder().setProductList(listOf(
            QueryProductDetailsParams.Product.newBuilder().setProductId(SUB).setProductType(ProductType.SUBS).build())).build()
        val life = QueryProductDetailsParams.newBuilder().setProductList(listOf(
            QueryProductDetailsParams.Product.newBuilder().setProductId(LIFETIME).setProductType(ProductType.INAPP).build())).build()
        val found = mutableListOf<ProPlan>()
        c.queryProductDetailsAsync(sub) { r, res ->
            if (r.responseCode == BillingResponseCode.OK) res.productDetailsList.forEach { d ->
                // ett valg per basisplan; tilbud med gratis prøveperiode foretrekkes hvis brukeren har rett på det
                d.subscriptionOfferDetails.orEmpty().groupBy { it.basePlanId }.forEach { (base, offers) ->
                    val best = offers.firstOrNull { o -> o.pricingPhases.pricingPhaseList.any { it.priceAmountMicros == 0L } } ?: offers.first()
                    val paid = best.pricingPhases.pricingPhaseList.last { it.priceAmountMicros > 0L }
                    val trial = best.pricingPhases.pricingPhaseList.firstOrNull { it.priceAmountMicros == 0L }?.billingPeriod
                    found += ProPlan(base, d, best.offerToken, paid.formattedPrice, trial)
                }
            }
            c.queryProductDetailsAsync(life) { r2, res2 ->
                if (r2.responseCode == BillingResponseCode.OK) res2.productDetailsList.forEach { d ->
                    val offer = d.oneTimePurchaseOfferDetailsList?.firstOrNull()
                    val price = offer?.formattedPrice ?: ""
                    found += ProPlan(LIFETIME, d, offer?.offerToken, price, null)
                }
                val order = listOf(MONTHLY, YEARLY, LIFETIME)
                _plans.value = found.sortedBy { order.indexOf(it.id).let { i -> if (i < 0) 9 else i } }
            }
        }
    }

    /** Leser kjøpene fra Google Play (også fra andre enheter med samme Google-konto). */
    fun refresh() {
        val c = client ?: return
        val all = mutableListOf<Purchase>()
        c.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(ProductType.SUBS).build()) { _, subs ->
            all += subs
            c.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(ProductType.INAPP).build()) { _, inapp ->
                all += inapp
                handle(all, fromBuy = false)
            }
        }
    }

    private fun handle(purchases: List<Purchase>, fromBuy: Boolean) {
        val owned = purchases.filter { it.purchaseState == Purchase.PurchaseState.PURCHASED && (SUB in it.products || LIFETIME in it.products) }
        owned.filter { !it.isAcknowledged }.forEach { p ->
            client?.acknowledgePurchase(AcknowledgePurchaseParams.newBuilder().setPurchaseToken(p.purchaseToken).build()) {}
        }
        if (purchases.any { it.purchaseState == Purchase.PurchaseState.PENDING }) _message.value = "pending"
        if (fromBuy && owned.isEmpty()) return
        val plan = when {
            owned.any { LIFETIME in it.products } -> LIFETIME
            owned.any { SUB in it.products } -> SUB
            else -> null
        }
        _active.value = plan
        _isPro.value = forced || plan != null
        if (::prefs.isInitialized) prefs.edit().putBoolean("cached", plan != null).apply()
    }

    fun buy(activity: Activity, plan: ProPlan) {
        val params = BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(plan.details)
        plan.offerToken?.let { params.setOfferToken(it) }
        client?.launchBillingFlow(activity, BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(params.build())).build())
    }

    fun restore() { _message.value = null; refresh() }
    fun clearMessage() { _message.value = null }
}

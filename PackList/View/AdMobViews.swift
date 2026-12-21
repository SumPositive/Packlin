//  AdMob表示部品
//  リワード広告、バナー広告、広告エラー処理をまとめる
//

import SwiftUI
import UIKit

import GoogleMobileAds  // iOSのみ、MacやVisionには対応せずエラーになる
import FirebaseCrashlytics

// アプリID は、Info.plistにセット：key:GADApplicationIdentifier

// 利用可能な広告がない場合に共通で表示する文言をまとめておく
private let adUnavailableMessage = String(localized: "no.bonus.ads.now.try.again")

/// ATT不使用のため、常に非パーソナライズ広告リクエストを返す (npa=1)
private func npaRequest() -> Request {
    let request = Request()
    let extras = Extras()
    extras.additionalParameters = ["npa": "1"]
    request.register(extras)
    return request
}

// 広告ユニットID
#if DEBUG
// リワード インタースティシャル テスト用（AdMob公式テストID）
let ADMOB_REWARD_INTERSTITIAL_UnitID = "ca-app-pub-3940256099942544/6978759866"
// アダプティブ バナー テスト用
let ADMOB_BANNER_UnitID = "ca-app-pub-3940256099942544/2435281174"
// インタースティシャル（全画面動画）テスト用
//let ADMOB_VIDEO_UnitID  = "ca-app-pub-3940256099942544/4411468910"
#else // RELEASE || TESTFLIGHT
// リワード インタースティシャル 本番用　公開パック取込時に表示＜＜＜コールバックURLを設定しない＞＞＞
let ADMOB_REWARD_INTERSTITIAL_UnitID = "ca-app-pub-7576639777972199/9603581328" // reward_inter_1
// アダプティブ バナー 本番用
let ADMOB_BANNER_UnitID = "ca-app-pub-7576639777972199/3198136958"
// インタースティシャル（全画面動画）本番用
//let ADMOB_VIDEO_UnitID  = "ca-app-pub-7576639777972199/3403625868"
#endif
/// リワード インタースティシャル広告のローダー。
/// 公開パックの取込ゲートで使う。在庫が無いときは onAdFailedToLoad が呼ばれる。
final class RewardedInterstitialAdLoader: NSObject, ObservableObject, FullScreenContentDelegate {
    @Published private(set) var isLoading = false
    @Published private(set) var isReady = false
    @Published private(set) var errorMessage: String?

    var onAdLoaded: (() -> Void)?
    var onAdFailedToLoad: ((Error) -> Void)?
    var onAdPresented: (() -> Void)?
    var onAdFailedToPresent: ((Error) -> Void)?
    var onAdDismissed: (() -> Void)?
    var onRewardEarned: ((AdReward) -> Void)?

    private let adUnitID: String
    private var rewardedAd: RewardedInterstitialAd?

    init(adUnitID: String) {
        self.adUnitID = adUnitID
        super.init()
        loadAd()
    }

    // ※ SSV を使わないため userId は保持しない（取込ゲートはクライアント完結）。

    func loadAd() {
        isLoading = true
        isReady = false
        errorMessage = nil

        let request = npaRequest()
        RewardedInterstitialAd.load(with: adUnitID, request: request) { [weak self] ad, error in
            guard let self else { return }
            Task { @MainActor [self] in
                self.isLoading = false
                if let error {
                    self.errorMessage = adUnavailableMessage
                    logError(error, domain: "rewarded_interstitial_load", message: "リワードインタースティシャル広告ロード失敗")
                    Crashlytics.crashlytics().record(error: error)
                    self.onAdFailedToLoad?(error)
                    self.rewardedAd = nil
                } else if let ad {
                    self.rewardedAd = ad
                    ad.fullScreenContentDelegate = self
                    self.isReady = true
                    self.onAdLoaded?()
                }
            }
        }
    }

    func present(from root: UIViewController) {
        guard let rewardedAd else { return }
        let ad = rewardedAd
        // ※ SSV（ServerSideVerificationOptions）は設定しない。
        //   取込ゲートは「視聴できたら取込を通す」クライアント完結の用途で、
        //   サーバーへの通知は不要なため。AdMob 側もこの広告ユニットには
        //   SSV コールバック URL を設定しないこと。
        isReady = false
        errorMessage = nil
        ad.present(from: root) { [weak self] in
            guard let self else { return }
            self.onRewardEarned?(ad.adReward)
        }
    }

    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isReady = false
            self.rewardedAd = nil
            self.onAdDismissed?()
            self.loadAd()
        }
    }

    func adWillPresentFullScreenContent(_ ad: FullScreenPresentingAd) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.onAdPresented?()
        }
    }

    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.errorMessage = adUnavailableMessage
            self.isReady = false
            self.rewardedAd = nil
            logError(error, domain: "rewarded_interstitial_present", message: "リワードインタースティシャル広告表示失敗")
            Crashlytics.crashlytics().record(error: error)
            Crashlytics.crashlytics().log("rewarded_interstitial_present_failed: \(error.localizedDescription)")
            self.onAdFailedToPresent?(error)
            self.loadAd()
        }
    }
}

/// ナビゲーションの上に固定する 320×50 の広告帯
struct HeaderBannerView: View {
    /// 縦方向の余裕。.compact は iPhone 横向きのように画面が低い状態を指す
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// 広告取得失敗後のフォアグラウンド復帰を検知する
    @Environment(\.scenePhase) private var scenePhase

    /// 画面が再描画されてもバナーを作り直さないための固定トークン。
    /// 1バナーにつき1リクエストに保ち、無効トラフィックを避ける
    @State private var reloadToken = UUID()

    /// 広告取得失敗後の表示と自動再試行を管理する状態
    @State private var didFailToLoad = false

    var body: some View {
        // fastlane snapshot 撮影時は広告を出さない（App Store スクショに広告を映さない）。
        // 広告付きだけでバナーを生成する
        if SnapshotSupport.isRunningSnapshot || !UsagePlanStore.shared.showsAds {
            Color.clear.frame(height: 0)
        } else {
            heightAwareBody
                .onChange(of: scenePhase) { _, newPhase in
                    guard newPhase == .active, didFailToLoad else { return }
                    // 通信状態が改善した可能性があるため、フォア復帰時にだけ再取得する
                    retryLoadingAd()
                }
        }
    }

    /// 画面の高さが足りないときだけ広告と帯を畳む。
    ///
    /// 判定は向きではなく verticalSizeClass で行う。.compact になるのは
    /// iPhone の横向きのように縦が詰まった状態だけで、iPad は横向きでも
    /// .regular のままなので広告はそのまま出る（Split View や Slide Over も同様）。
    private var isHeightConstrained: Bool {
        verticalSizeClass == .compact
    }

    /// 高さが足りないときは広告帯を高さ0に畳む
    /// 50pt＋下余白の帯が、低い画面では一覧を大きく圧迫するため。
    ///
    /// バナー自体は破棄せず畳むだけにする。作り直すと再リクエストが飛び、
    /// 回転を往復するたびに無効トラフィックとみなされ得るため。
    private var heightAwareBody: some View {
        ViewThatFits(in: .horizontal) {
            // 分割表示で広告幅を確保できないときは帯ごと省く
            bannerBody
            Color.clear.frame(height: 0)
        }
            .frame(height: isHeightConstrained ? 0 : nil)
            .opacity(isHeightConstrained ? 0 : 1)
            // 畳んでいる間は広告に触れないようにする
            .allowsHitTesting(!isHeightConstrained)
            .accessibilityHidden(isHeightConstrained)
    }

    private var bannerBody: some View {
        ZStack {
            AdMobBannerRepresentable(
                adUnitID: ADMOB_BANNER_UnitID,
                size: CGSize(width: 320, height: 50),
                onReceiveAd: {
                    // 広告を取得できたら再試行表示を消す
                    didFailToLoad = false
                },
                onFailToReceiveAd: { error in
                    // 帯は残したまま再試行できる状態へ切り替える
                    didFailToLoad = true
                    logError(error, domain: "banner_ad_load", message: "ヘッダーバナー広告ロード失敗")
                    Crashlytics.crashlytics().record(error: error)
                },
                reloadToken: reloadToken
            )
            // トークン更新時にバナー本体を作り直して再取得する
            .id(reloadToken)

            if didFailToLoad {
                // 操作を要求せず、次のフォアグラウンド復帰時に自動再試行する
                Text(adUnavailableMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // 広告と再試行表示の領域を一致させる
        .frame(width: 320, height: 50)
        .frame(maxWidth: .infinity)
        // 下の操作ボタンとの間に誤タップ防止の余白を確保する
        .padding(.bottom, 16)
        .background {
            // 広告本体は安全領域に収め、背景だけをステータスバーの背後まで延ばす
            AdBandNoiseBackground()
                .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            Divider().accessibilityHidden(true)
        }
    }

    /// バナー本体を作り直して広告取得を再試行する
    private func retryLoadingAd() {
        didFailToLoad = false
        reloadToken = UUID()
    }

}

/// 広告帯の地。砂嵐（ホワイトノイズ）風の粒を敷き、
/// アプリのなめらかな面と質感で区別できるようにする。
///
/// 粒はアプリ起動後に一度だけ UIImage へ焼き、以後はその1枚を敷き詰めるだけ。
/// 毎フレーム粒を描き直すと広告の隣で CPU を使い続けるため、絵は静止させる。
private struct AdBandNoiseBackground: View {
    var body: some View {
        Color(uiColor: .tertiarySystemFill)
            .overlay {
                Image(uiImage: AdBandNoiseImage.shared)
                    .resizable(resizingMode: .tile)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .clipped()
    }
}

/// 砂嵐の粒を焼き付けた繰り返しタイル画像。
/// 生成は初回アクセス時の一度きりで、以後は全画面で同じ1枚を使い回す
private enum AdBandNoiseImage {
    /// タイル1辺の長さ。大きすぎると画像が重くなり、小さすぎると繰り返しに気付かれる
    static let tileSize: CGFloat = 96

    /// 粒の密度。側辺の2乗をこの値で割った数だけ粒を置く。
    /// 小さくするほど粒が詰まって、きめの細かい砂目になる
    static let density: CGFloat = 4

    /// 粒1つの大きさの範囲（pt）。
    /// 1pt前後に抑えると、粒の粗さではなく面の質感として見える
    static let dotSizeRange: ClosedRange<CGFloat> = 0.5...1.0

    /// 粒の濃さの範囲。これを上げると砂目がはっきりし、下げると地に溶ける
    static let dotAlphaRange: ClosedRange<CGFloat> = 0.06...0.13

    static let shared: UIImage = makeTile()

    private static func makeTile() -> UIImage {
        let side = tileSize
        let format = UIGraphicsImageRendererFormat.preferred()
        // 粒は1pt前後の点なので、等倍で焼けば十分（画像サイズも小さく保てる）
        format.scale = 1
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let image = renderer.image { context in
            let cg = context.cgContext
            // 描き直しても同じ模様になるよう、固定の種から粒を置く
            var rng = NoiseGenerator(seed: 0xA5A5_1234)
            let count = Int(side * side / density)
            for _ in 0..<max(count, 0) {
                let x = rng.cgFloat(in: 0...side)
                let y = rng.cgFloat(in: 0...side)
                let dotSide = rng.cgFloat(in: dotSizeRange)
                // 明暗どちらの粒も置いて、ざらつきを均等に見せる
                let isBright = rng.next() % 2 == 0
                let base: UIColor = isBright ? .white : .black
                // 粒の濃さはこの値だけで決める（重ねて薄める処理は入れない）。
                // これより薄いと実寸では地の色と溶けて砂目に見えない
                cg.setFillColor(base.withAlphaComponent(rng.cgFloat(in: dotAlphaRange)).cgColor)
                cg.fill(CGRect(x: x, y: y, width: dotSide, height: dotSide))
            }
        }
        // ダークモードでも同じ粒を使う（明暗両方の粒を含むため反転の必要がない）
        return image.withRenderingMode(.alwaysOriginal)
    }
}

/// 砂嵐の粒を毎回同じ配置にするための擬似乱数（SplitMix64）
private struct NoiseGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func cgFloat(in range: ClosedRange<CGFloat>) -> CGFloat {
        CGFloat.random(in: range, using: &self)
    }
}

struct AdMobBannerRepresentable: UIViewControllerRepresentable {
    let adUnitID: String
    let size: CGSize
    let onReceiveAd: () -> Void
    let onFailToReceiveAd: (Error) -> Void
    let reloadToken: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onReceiveAd: onReceiveAd,
            onFailToReceiveAd: onFailToReceiveAd
        )
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let viewController = UIViewController()
        viewController.view.backgroundColor = .clear

        let bannerView = BannerView(adSize: adSizeFor(cgSize: size))
        bannerView.adUnitID = adUnitID
        bannerView.rootViewController = viewController
        bannerView.delegate = context.coordinator
        bannerView.translatesAutoresizingMaskIntoConstraints = false

        viewController.view.addSubview(bannerView)
        NSLayoutConstraint.activate([
            bannerView.centerXAnchor.constraint(equalTo: viewController.view.centerXAnchor),
            bannerView.centerYAnchor.constraint(equalTo: viewController.view.centerYAnchor)
        ])

        context.coordinator.bannerView = bannerView
        bannerView.load(npaRequest())

        return viewController
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        context.coordinator.bannerView?.rootViewController = uiViewController
    }

    final class Coordinator: NSObject, BannerViewDelegate {
        weak var bannerView: BannerView?

        private let onReceiveAd: () -> Void
        private let onFailToReceiveAd: (Error) -> Void

        init(onReceiveAd: @escaping () -> Void, onFailToReceiveAd: @escaping (Error) -> Void) {
            self.onReceiveAd = onReceiveAd
            self.onFailToReceiveAd = onFailToReceiveAd
        }

        func bannerViewDidReceiveAd(_ bannerView: BannerView) {
            onReceiveAd()
        }

        func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
            onFailToReceiveAd(error)
        }
    }
}


extension UIApplication {
    static func topMostViewController(base: UIViewController? = UIApplication.shared.connectedScenes
        .compactMap { scene in
            (scene as? UIWindowScene)?.windows.first(where: { $0.isKeyWindow })?.rootViewController
        }
        .first) -> UIViewController? {
        if let navigationController = base as? UINavigationController {
            return topMostViewController(base: navigationController.visibleViewController)
        }
        if let tabController = base as? UITabBarController, let selected = tabController.selectedViewController {
            return topMostViewController(base: selected)
        }
        if let presented = base?.presentedViewController {
            return topMostViewController(base: presented)
        }
        return base
    }
}

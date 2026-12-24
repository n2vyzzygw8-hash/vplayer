import SwiftUI
import WebKit

struct SiteLink: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let url: String
    let tint: Color

    static let all: [SiteLink] = [
        SiteLink(name: "爱奇艺", url: "https://m.iqiyi.com", tint: .green),
        SiteLink(name: "腾讯视频", url: "https://m.v.qq.com", tint: .blue),
        SiteLink(name: "优酷", url: "https://m.youku.com", tint: .red),
        SiteLink(name: "芒果TV", url: "https://m.mgtv.com", tint: .orange),
        SiteLink(name: "哔哩哔哩", url: "https://m.bilibili.com", tint: .pink),
        SiteLink(name: "央视频", url: "https://m.yangshipin.cn", tint: .indigo),
        SiteLink(name: "豆瓣电影", url: "https://m.douban.com/movie/", tint: .secondary)
    ]
}

final class WebModel: ObservableObject {
    @Published var current = "https://m.iqiyi.com"
    @Published var progress: Double = 0
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var loading = false

    weak var webView: WKWebView?

    func open(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        current = urlString
        webView?.load(URLRequest(url: url))
    }

    func reload() {
        if let url = URL(string: current) { webView?.load(URLRequest(url: url)) }
    }

    func back() { webView?.goBack() }
    func forward() { webView?.goForward() }

    func safariURL() -> URL? { webView?.url ?? URL(string: current) }
}

struct WebViewBox: UIViewRepresentable {
    @ObservedObject var model: WebModel

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        model.webView = webView
        if let url = URL(string: model.current) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let model: WebModel
        private var observations: [NSKeyValueObservation] = []

        init(model: WebModel) {
            self.model = model
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            model.loading = false
            model.canGoBack = webView.canGoBack
            model.canGoForward = webView.canGoForward
            model.progress = 1
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            model.loading = true
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            model.loading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            model.loading = false
        }

        /// 支持网页里的新窗口 / target=_blank，直接在同一个 WebView 打开
        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }
    }
}

struct WebPage: View {
    @StateObject private var model = WebModel()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SiteLink.all) { site in
                        Button {
                            model.open(site.url)
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(site.tint).frame(width: 6, height: 6)
                                Text(site.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color(.systemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }

            ZStack(alignment: .top) {
                WebViewBox(model: model)
                if model.loading {
                    ProgressView()
                        .padding(.top, 8)
                }
            }

            HStack(spacing: 0) {
                barButton("chevron.left", enabled: model.canGoBack) { model.back() }
                barButton("chevron.right", enabled: model.canGoForward) { model.forward() }
                barButton("arrow.clockwise", enabled: true) { model.reload() }
                barButton("safari", enabled: true) {
                    if let url = model.safariURL() {
                        UIApplication.shared.open(url)
                    }
                }
            }
            .padding(.bottom, 4)
            .background(Color(.systemBackground))
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("网页")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func barButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.4))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

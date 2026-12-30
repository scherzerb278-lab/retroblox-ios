import UIKit
import WebKit

// RetroBlox iOS wrapper. Like the Windows and Android apps, it loads the live
// websim.com page and runs the RetroBlox injection at document start with the
// active local profile. The local welcome and offline pages use the
// window.__retrobloxIOS state object plus the "retroblox" script message
// handler, which replaces the synchronous Android/Electron bridge.
final class ViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
  private static let siteURL = URL(string: "https://websim.com/@stearly/larpblox")!
  private static let background = UIColor(red: 11.0 / 255.0, green: 11.0 / 255.0, blue: 15.0 / 255.0, alpha: 1.0)

  private enum Screen { case welcome, game, offline }

  private let store = ProfileStore()
  private var screen: Screen = .welcome
  private var localWebView: WKWebView!
  private var gameWebView: WKWebView?
  private var injectionTemplate = ""
  private var fitScript = ""

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = ViewController.background
    injectionTemplate = loadResource("game-injection", withExtension: "js")
    fitScript = loadResource("fit-script", withExtension: "js")
    localWebView = makeLocalWebView()
    view.addSubview(localWebView)
    pinToEdges(localWebView)
    if store.activeProfile() != nil {
      startGame()
    } else {
      showWelcome()
    }
  }

  override var prefersStatusBarHidden: Bool { true }
  override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
  override var prefersHomeIndicatorAutoHidden: Bool { screen == .game }

  private func loadResource(_ name: String, withExtension ext: String) -> String {
    guard let url = Bundle.main.url(forResource: name, withExtension: ext),
          let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
    return text
  }

  private func pinToEdges(_ webView: WKWebView) {
    webView.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      webView.topAnchor.constraint(equalTo: view.topAnchor),
      webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
  }

  private func makeLocalWebView() -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = true
    configuration.userContentController.add(self, name: "retroblox")
    let webView = WKWebView(frame: .zero, configuration: configuration)
    webView.backgroundColor = ViewController.background
    webView.isOpaque = false
    webView.scrollView.backgroundColor = ViewController.background
    webView.scrollView.bounces = false
    webView.navigationDelegate = self
    webView.uiDelegate = self
    webView.allowsLinkPreview = false
    return webView
  }

  private func makeGameWebView() -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .default()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = true
    configuration.allowsInlineMediaPlayback = true
    configuration.mediaTypesRequiringUserActionForPlayback = []
    let webView = WKWebView(frame: .zero, configuration: configuration)
    webView.backgroundColor = ViewController.background
    webView.isOpaque = false
    webView.scrollView.backgroundColor = ViewController.background
    webView.scrollView.bounces = false
    webView.navigationDelegate = self
    webView.uiDelegate = self
    webView.allowsLinkPreview = false
    webView.allowsBackForwardNavigationGestures = false
    return webView
  }

  private func ensureGameWebView() -> WKWebView {
    if let webView = gameWebView { return webView }
    let webView = makeGameWebView()
    view.insertSubview(webView, at: 0)
    pinToEdges(webView)
    webView.isHidden = true
    gameWebView = webView
    return webView
  }

  private func loadLocalPage(_ name: String) {
    let content = localWebView.configuration.userContentController
    content.removeAllUserScripts()
    let stateScript = "window.__retrobloxIOS = { state: \(store.stateJSON()) };"
    content.addUserScript(WKUserScript(source: stateScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    guard let url = Bundle.main.url(forResource: name, withExtension: "html") else { return }
    localWebView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
  }

  private func unloadGame() {
    guard let webView = gameWebView else { return }
    webView.configuration.userContentController.removeAllUserScripts()
    webView.stopLoading()
    webView.isHidden = true
    if let blank = URL(string: "about:blank") {
      webView.load(URLRequest(url: blank))
    }
  }

  private func showWelcome() {
    screen = .welcome
    UIApplication.shared.isIdleTimerDisabled = false
    setNeedsUpdateOfHomeIndicatorAutoHidden()
    unloadGame()
    localWebView.isHidden = false
    loadLocalPage("welcome")
  }

  private func showOffline() {
    if screen == .offline { return }
    screen = .offline
    UIApplication.shared.isIdleTimerDisabled = false
    setNeedsUpdateOfHomeIndicatorAutoHidden()
    unloadGame()
    localWebView.isHidden = false
    loadLocalPage("offline")
  }

  private func startGame() {
    guard let profile = store.activeProfile() else {
      showWelcome()
      return
    }
    if injectionTemplate.isEmpty || fitScript.isEmpty {
      showOffline()
      return
    }
    let code = injectionTemplate
      .replacingOccurrences(of: "__RETROBLOX_ID__", with: profile.id)
      .replacingOccurrences(of: "__RETROBLOX_USERNAME__", with: profile.username)
    let guarded = "(function(){try{if((location.hostname||'').toLowerCase()!=='i8s9yrrma2q3fpy3g3i1.c.websim.com')return;\(code)\n}catch(error){}})();"
    let webView = ensureGameWebView()
    let content = webView.configuration.userContentController
    content.removeAllUserScripts()
    content.addUserScript(WKUserScript(source: fitScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    content.addUserScript(WKUserScript(source: guarded, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    screen = .game
    localWebView.stopLoading()
    localWebView.isHidden = true
    webView.isHidden = false
    UIApplication.shared.isIdleTimerDisabled = true
    setNeedsUpdateOfHomeIndicatorAutoHidden()
    webView.load(URLRequest(url: ViewController.siteURL))
  }

  // MARK: - Local page bridge

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    guard message.name == "retroblox",
          let body = message.body as? [String: Any],
          let action = body["action"] as? String else { return }
    let callId = body["callId"] ?? ""
    switch action {
    case "signIn":
      let result = store.signIn(body["name"] as? String)
      reply(callId, result)
      if ProfileStore.isOk(result) { startGame() }
    case "chooseProfile":
      let result = store.choose(body["id"] as? String)
      reply(callId, result)
      if ProfileStore.isOk(result) { startGame() }
    case "mainMenu", "retry":
      reply(callId, "{\"ok\":true}")
      if store.activeProfile() != nil { startGame() } else { showWelcome() }
    case "switchPlayer":
      reply(callId, "{\"ok\":true}")
      showWelcome()
    default:
      reply(callId, "{\"ok\":false,\"error\":\"Could not sign in. Try again.\"}")
    }
  }

  private func reply(_ callId: Any, _ json: String) {
    let idLiteral = jsStringLiteral("\(callId)")
    let jsonLiteral = jsStringLiteral(json)
    let script = "window.__retrobloxReply && window.__retrobloxReply(\(idLiteral), \(jsonLiteral));"
    localWebView.evaluateJavaScript(script, completionHandler: nil)
  }

  private func jsStringLiteral(_ value: String) -> String {
    let wrapped = ProfileStore.jsonString([value])
    return String(wrapped.dropFirst().dropLast())
  }

  // MARK: - Navigation

  private func isWebsimURL(_ url: URL?) -> Bool {
    guard let url = url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
    return host == "websim.com" || host.hasSuffix(".websim.com")
  }

  private func openExternal(_ url: URL?) {
    guard let url = url, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return }
    UIApplication.shared.open(url, options: [:], completionHandler: nil)
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let url = navigationAction.request.url else {
      decisionHandler(.allow)
      return
    }
    let scheme = url.scheme?.lowercased() ?? ""
    if webView === localWebView {
      if scheme == "file" || scheme == "about" {
        decisionHandler(.allow)
        return
      }
      decisionHandler(.cancel)
      if isWebsimURL(url) {
        if store.activeProfile() != nil { startGame() } else { showWelcome() }
      } else if navigationAction.targetFrame?.isMainFrame == true {
        openExternal(url)
      }
      return
    }
    if scheme == "about" || scheme == "blob" || scheme == "data" {
      decisionHandler(.allow)
      return
    }
    if isWebsimURL(url) {
      decisionHandler(.allow)
      return
    }
    guard let target = navigationAction.targetFrame else {
      decisionHandler(.cancel)
      openExternal(url)
      return
    }
    if !target.isMainFrame {
      decisionHandler(.allow)
      return
    }
    decisionHandler(.cancel)
    openExternal(url)
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    if webView === gameWebView, navigationResponse.isForMainFrame,
       let response = navigationResponse.response as? HTTPURLResponse,
       response.statusCode >= 500, isWebsimURL(response.url) {
      decisionHandler(.cancel)
      if screen == .game { showOffline() }
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    handleLoadFailure(webView, error)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    handleLoadFailure(webView, error)
  }

  private func handleLoadFailure(_ webView: WKWebView, _ error: Error) {
    guard webView === gameWebView, screen == .game else { return }
    let nsError = error as NSError
    if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
    if nsError.domain == "WebKitErrorDomain" && (nsError.code == 102 || nsError.code == 101) { return }
    showOffline()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    if webView === gameWebView, screen == .game {
      showOffline()
    }
  }

  // MARK: - Dialogs and permissions

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
    guard presentedViewController == nil else {
      completionHandler()
      return
    }
    let alert = UIAlertController(title: "RetroBlox", message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
    present(alert, animated: true)
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
    guard presentedViewController == nil else {
      completionHandler(false)
      return
    }
    let alert = UIAlertController(title: "RetroBlox", message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
    alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
    present(alert, animated: true)
  }

  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
    completionHandler(nil)
  }

  @available(iOS 15.0, *)
  func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
    decisionHandler(.deny)
  }
}

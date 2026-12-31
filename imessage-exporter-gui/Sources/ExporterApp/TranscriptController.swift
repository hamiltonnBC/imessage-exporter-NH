import SwiftUI
import WebKit

/// Shows one exported transcript and lets the user select messages in it.
///
/// Transcripts contain text and links written by other people, so the page is locked down: its
/// own scripts are off, it cannot load anything from the internet, and links open outside the
/// viewer. The app's script runs in a separate world that the page cannot reach.
@MainActor
final class TranscriptController: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    /// A tag shown on a message: its name and CSS color.
    struct Pill: Encodable {
        let n: String
        let c: String
    }

    let webView: WKWebView
    /// Called with the ID of the message the user clicked, or `nil` when they clicked elsewhere.
    var onSelect: ((String?) -> Void)?

    private var file: URL?
    private var isLoaded = false
    private var pendingFocus: String?
    private var pendingTags = "{}"
    private var blocker: Task<Void, Never>?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let content = configuration.userContentController
        content.addUserScript(WKUserScript(
            source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true,
            in: .defaultClient))
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        content.add(self, contentWorld: .defaultClient, name: "review")
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = false

        blocker = Task {
            let rules = #"[{"trigger": {"url-filter": "^https?://"}, "action": {"type": "block"}}]"#
            if let list = try? await WKContentRuleListStore.default()
                .compileContentRuleList(forIdentifier: "no-network", encodedContentRuleList: rules)
            {
                content.add(list)
            }
        }
    }

    // MARK: Commands

    func show(_ file: URL, focus guid: String?, tags: [String: [Pill]]) {
        pendingTags = Self.json(tags)
        if file == self.file && isLoaded {
            run("__review.setTags(\(pendingTags))")
            if let guid { run("__review.focus(\(Self.json(guid)))") }
            return
        }
        self.file = file
        isLoaded = false
        pendingFocus = guid
        Task {
            await blocker?.value
            guard self.file == file else { return }
            // Transcripts can show attachments from anywhere on disk, such as ~/Library/Messages
            webView.loadFileURL(file, allowingReadAccessTo: URL(filePath: "/"))
        }
    }

    func clear() {
        file = nil
        isLoaded = false
        webView.loadHTMLString("", baseURL: nil)
    }

    func setTags(_ tags: [String: [Pill]]) {
        pendingTags = Self.json(tags)
        if isLoaded { run("__review.setTags(\(pendingTags))") }
    }

    func select(_ guid: String?) {
        if isLoaded { run("__review.select(\(Self.json(guid)))") }
    }

    /// Find the next or previous occurrence of the text in the transcript.
    func find(_ text: String, backwards: Bool = false) async -> Bool {
        guard !text.isEmpty else { return false }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        configuration.caseSensitive = false
        return (try? await webView.find(text, configuration: configuration))?.matchFound ?? false
    }

    private func run(_ script: String) {
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient)
    }

    private static func json(_ value: some Encodable) -> String {
        String(decoding: (try? JSONEncoder().encode(value)) ?? Data("null".utf8), as: UTF8.self)
    }

    // MARK: WebKit

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard file != nil else { return }
        isLoaded = true
        run("__review.setTags(\(pendingTags))")
        if let guid = pendingFocus { run("__review.focus(\(Self.json(guid)))") }
        pendingFocus = nil
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        guard action.navigationType == .linkActivated else {
            return url.isFileURL || url.scheme == "about" ? .allow : .cancel
        }
        // Links between a reply and its thread stay in the page
        if url.fragment != nil, url.path == webView.url?.path { return .allow }
        if ["http", "https", "file", "sms", "mailto", "tel"].contains(url.scheme?.lowercased()) {
            NSWorkspace.shared.open(url)
        }
        return .cancel
    }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        onSelect?((message.body as? [String: Any])?["guid"] as? String)
    }

    private static let script = """
        (() => {
          const style = document.createElement('style');
          style.textContent = `
            div.message > div { cursor: pointer; transition: box-shadow .15s; }
            div.message.ie-selected > div { box-shadow: 0 0 0 3px #ff9f0a, 0 0 0 7px rgba(255,159,10,.25); }
            @keyframes ie-flash {
              0%, 50% { box-shadow: 0 0 0 4px #ffd60a, 0 0 26px 8px rgba(255,214,10,.85); }
              100% { box-shadow: 0 0 0 3px #ff9f0a, 0 0 0 7px rgba(255,159,10,.25); }
            }
            div.message.ie-flash > div { animation: ie-flash 1.5s ease-out; }
            .ie-tags { display: flex; flex-wrap: wrap; gap: 4px; margin: 2px 0 6px; }
            .ie-tag { font: 600 11px/1.6 system-ui; padding: 0 8px; border-radius: 999px; color: #fff;
                      box-shadow: 0 0 0 1px rgba(255,255,255,.7); }
            .app_header img:not([src]), .app_header img.ie-broken { display: none; }
          `;
          document.head.appendChild(style);

          // Link previews point at images on the internet, which this viewer doesn't load
          document.querySelectorAll('.app_header img').forEach(image => {
            if (/^https?:/i.test(image.getAttribute('src') || '')) image.classList.add('ie-broken');
            image.addEventListener('error', () => image.classList.add('ie-broken'));
          });

          // A reply appears twice, so one message ID can have several elements; the first is
          // the one in the main flow of the conversation.
          const elements = new Map();
          for (const element of document.querySelectorAll('div.message')) {
            const link = element.querySelector(':scope > div > p > .timestamp > a');
            const match = /message-guid=(.*)$/.exec(link ? link.getAttribute('href') : '');
            if (!match) continue;
            const guid = decodeURIComponent(match[1]);
            element.dataset.guid = guid;
            if (!elements.has(guid)) elements.set(guid, []);
            if (element.closest('.replies')) elements.get(guid).push(element);
            else elements.get(guid).unshift(element);
          }

          const select = guid => {
            document.querySelectorAll('.ie-selected').forEach(e => e.classList.remove('ie-selected'));
            (elements.get(guid) || []).forEach(e => e.classList.add('ie-selected'));
          };

          document.addEventListener('click', event => {
            if (event.target.closest('a, video, audio')) return;
            if (String(window.getSelection())) return;
            const element = event.target.closest('div.message');
            const guid = element && element.dataset.guid ? element.dataset.guid : null;
            select(guid);
            window.webkit.messageHandlers.review.postMessage({ guid });
          });

          window.__review = {
            select,
            focus(guid) {
              const element = (elements.get(guid) || [])[0];
              if (!element) return;
              select(guid);
              element.scrollIntoView({ block: 'center' });
              element.classList.remove('ie-flash');
              void element.offsetWidth;
              element.classList.add('ie-flash');
            },
            setTags(tagsByGuid) {
              document.querySelectorAll('.ie-tags').forEach(e => e.remove());
              for (const [guid, tags] of Object.entries(tagsByGuid)) {
                for (const element of elements.get(guid) || []) {
                  const bubble = element.querySelector(':scope > div');
                  if (!bubble) continue;
                  const row = document.createElement('div');
                  row.className = 'ie-tags';
                  for (const tag of tags) {
                    const pill = document.createElement('span');
                    pill.className = 'ie-tag';
                    pill.textContent = tag.n;
                    pill.style.background = tag.c;
                    row.appendChild(pill);
                  }
                  const header = bubble.querySelector(':scope > p');
                  if (header) header.after(row); else bubble.prepend(row);
                }
              }
            },
          };
        })();
        """
}

struct TranscriptView: NSViewRepresentable {
    let controller: TranscriptController

    func makeNSView(context: Context) -> WKWebView { controller.webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

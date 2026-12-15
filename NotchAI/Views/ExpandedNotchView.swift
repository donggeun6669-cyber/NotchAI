import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Weekly DEAN board and live Jarvis status share one panel.
struct ExpandedNotchView: View {
    @Bindable var app: AppModel
    let notch: NotchViewModel

    @State private var isDropTarget = false

    private var accent: Color { NotchPalette.gold }
    private var features: NotchFeatures { app.features }

    private var hasLeft: Bool { app.jarvis.isEnabled || features.hasLeftColumn }
    var body: some View {
        VStack(spacing: MonitorStrip.gap) {
            columns
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // CPU · temperature · memory · network under everything else (2026-11-09).
            if features.isOn(.monitor) {
                Divider().overlay(.white.opacity(0.1))
                MonitorStrip(monitor: app.monitor, stacked: !hasLeft)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, AppModel.panelPadding.horizontal)
        .padding(.top, AppModel.panelPadding.top)
        .padding(.bottom, AppModel.panelPadding.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if isDropTarget, features.isOn(.shelf) {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(accent.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    .padding(6)
            }
        }
        // Files dropped anywhere on the panel land on the shelf, when the shelf is on.
        .onDrop(of: [.fileURL], isTargeted: $isDropTarget) { providers in
            guard features.isOn(.shelf) else { return false }   // the shelf is hidden
            Task { @MainActor in
                var urls: [URL] = []
                for item in providers {
                    if let url = try? await item.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                       let decoded = URL(dataRepresentation: url, relativeTo: nil) {
                        urls.append(decoded)
                    }
                }
                guard !urls.isEmpty else { return }
                app.desk.shelf.add(urls)
                app.desk.tab = .shelf
            }
            return true
        }
    }

    /// Jarvis (or the calendar) on the left, the recorder and the sites on the right.
    private var columns: some View {
        HStack(alignment: .top, spacing: 14) {
            if hasLeft {
                VStack(alignment: .leading, spacing: 8) {
                    NightfallPane(app: app, notch: notch)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                Divider().overlay(.white.opacity(0.1))
            }

            VStack(alignment: .leading, spacing: AppModel.sectionSpacing) {
                if app.jarvis.isEnabled {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("Jarvis").font(.headline)
                            Spacer()
                            Text(JarvisPane.stateLine(app.jarvis.connection))
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let room = app.jarvis.workroom {
                            Text("진행  \(room.active)     검토  \(room.review)     완료  \(room.done)")
                                .monospacedDigit().font(.caption)
                            Button { app.jarvis.openApp() } label: {
                                Label(room.handoff?.status == "done" ? "\(room.handoff?.project ?? "최근") 결과 열기" : "작업실 열기",
                                      systemImage:"arrow.up.right.square")
                            }.buttonStyle(.plain).font(.caption.weight(.semibold))
                        } else {
                            Button("작업실 열기") { app.jarvis.openApp() }.buttonStyle(.plain).font(.caption)
                        }
                    }
                    Divider().overlay(.white.opacity(0.1))
                }
                RecordPanel(recorder: app.recorder, accent: accent, accessory: AnyView(MoreMenu(app: app)))
                if features.isOn(.launcher) {
                    Divider().overlay(.white.opacity(0.1))
                    SitesPane(launcher: app.launcher)
                        .frame(maxHeight: hasLeft ? .infinity : AppModel.launcherHeight, alignment: .top)
                }
                if hasLeft { Spacer(minLength: 0) }
                if features.isOn(.agents) {
                    AgentBadges(providers: app.providers)
                        .frame(height: AppModel.agentsHeight)
                }
            }
            .frame(width: AppModel.rightColumnWidth)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

}

struct WeeklyBoardPane: View {
    @State private var home = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("주간 일정").font(.headline)
                Spacer()
                Button("이번 주") { home += 1 }.buttonStyle(.plain).font(.caption)
                Button { if let url = WeeklyBoardWeb.boardURL { NSWorkspace.shared.open(url) } }
                  label: { Image(systemName:"arrow.up.right.square") }
                  .buttonStyle(.plain).accessibilityLabel("전체 상황판 열기")
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                WeeklyBoardWeb(home: home)
                    .id(Calendar.current.startOfDay(for: context.date))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
}

struct WeeklyBoardWeb: NSViewRepresentable {
    let home: Int
    static var boardURL: URL? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/DEAN/01_ASSISTANT")
        let urls = (try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)) ?? []
        return urls.filter { $0.lastPathComponent.precomposedStringWithCanonicalMapping
            .range(of: #"^20\d{2}-[12]_학기_상황판\.html$"#, options:.regularExpression) != nil }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }.first
    }
    final class Coordinator: NSObject, WKNavigationDelegate {
        var home: Int?
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    static let adapt = #"""
    (() => {
      const cal = document.querySelector('#flow #cal');
      cal?.querySelector('.pastbar button[aria-expanded="false"]')?.click();
      const source = Array.from(cal?.querySelectorAll('.week') || []);
      if (!source.length) { document.body.textContent = '표시할 주간 일정이 없습니다.'; return; }
      const make = (tag, cls, value) => {
        const node = document.createElement(tag);
        node.className = cls;
        if (value) node.textContent = value;
        return node;
      };
      const weekdays = ['일','월','화','수','목','금','토'];
      const current = source.findIndex(w => w.querySelector('.bg.today'));
      const upcoming = source.findIndex(w => w.querySelector('.bg:not(.past)'));
      const initial = current >= 0 ? current : upcoming >= 0 ? upcoming : source.length - 1;
      let month = 0;
      const range = make('header','agenda-range');
      const scroll = make('div','agenda-scroll');
      scroll.tabIndex = 0;
      scroll.setAttribute('aria-label','주간 일정');
      const weeks = source.map((week, wi) => {
        const section = make('section','agenda-week');
        const numbers = [...week.querySelectorAll('.num')];
        const cells = [...week.querySelectorAll('.cell')];
        const bars = [...week.querySelectorAll('.bar')];
        const dates = [];
        numbers.forEach((number, index) => {
          const day = number.firstChild.textContent.trim();
          if (number.querySelector('.m')) month = parseInt(number.querySelector('.m').textContent, 10);
          dates.push(month + '.' + day);
          const today = !!number.querySelector('.tag');
          const entries = [...bars.filter(bar => Number(bar.style.gridColumnStart) === index + 1),
                           ...cells[index].querySelectorAll('.ev')];
          if (!entries.length && !today) return;
          const group = make('div',today ? 'agenda-day agenda-today' : 'agenda-day');
          const date = make('div','agenda-date' + (today ? ' is-today' : ''), day + ' ' + weekdays[index]);
          if (today) date.append(make('span','today-mark','오늘'));
          group.append(date);
          const list = make('ul','agenda-list');
          for (const entry of entries) {
            const raw = entry.textContent.trim();
            const times = raw.match(/\b\d{1,2}:\d{2}(?:\s*[–~-]\s*\d{1,2}:\d{2})?/);
            let title = raw.replace(/^[★✓✔]\s*/u,'').replace(/\s*[✓✔]\s*$/u,'');
            // Parenthetical notes stay available in the tooltip and accessibility label.
            title = title.replace(/\s+\(.*/, '').trim();
            if (times) title = title.replace(times[0],'').trim();
            const line = make('li','agenda-item');
            line.title = entry.title || raw;
            const mark = /[✓✔]\s*$/.test(raw) ? '✓' : entry.classList.contains('q') ? '?' : '';
            if (mark) line.title += mark === '✓' ? ' · 완료' : ' · 미확정';
            line.setAttribute('aria-label',line.title);
            line.append(make('span','agenda-title',title || raw));
            const end = Number(entry.style.gridColumnEnd) - 2;
            const period = entry.classList.contains('bar') && end > index && end <= 6 ? '~ ' + weekdays[end] : '';
            const detail = [times ? times[0] : period, mark].filter(Boolean).join('  ');
            if (detail) line.append(make('span','agenda-time',detail));
            list.append(line);
          }
          if (!entries.length) list.append(make('li','agenda-empty','일정 없음'));
          group.append(list);section.append(group);
        });
        if (!section.childElementCount) section.append(make('div','agenda-empty','일정 없음'));
        section.dataset.label = dates[0] + ' – ' + dates.at(-1) + (wi === current ? '  ·  이번 주' : '');
        return section;
      });
      scroll.append(...weeks);
      let pinned = scroll.querySelector('.agenda-today');
      let anchor;
      if (pinned) {
        // Keep the date's chronological scroll position without repeating its entries.
        anchor = make('div','agenda-anchor');
        pinned.replaceWith(anchor);
      } else {
        const now = new Date();
        pinned = make('div','agenda-day agenda-today');
        const date = make('div','agenda-date is-today',now.getDate() + ' ' + weekdays[now.getDay()]);
        date.append(make('span','today-mark','오늘'));
        pinned.append(date,make('div','agenda-empty','상황판 기간 밖'));
      }
      document.body.replaceChildren(pinned,range,scroll);
      const css = document.createElement('style');
      css.textContent = `
        :root{color-scheme:dark}
        html,body{margin:0!important;padding:0!important;max-width:none!important;width:100%;height:100%;overflow:hidden;background:#0d1536!important}
        body{display:flex;flex-direction:column;color:#eee;font:12px/1.4 -apple-system,BlinkMacSystemFont,sans-serif}
        .agenda-range{flex:none;position:static;padding:6px 10px;color:#c6c6c6;font:600 11px/15px -apple-system,sans-serif;border-bottom:1px solid #2b2b2b;background:none}
        .agenda-scroll{overflow-y:auto;flex:1;min-height:0;overscroll-behavior:contain;position:relative}
        .agenda-week{display:block;min-height:100%;box-sizing:border-box;margin:0;padding:0 10px 5px;background:none}
        .agenda-day{display:grid;grid-template-columns:43px minmax(0,1fr);gap:6px;padding:3px 0;border-bottom:1px solid #242424}
        .agenda-today{box-sizing:border-box;flex:none;margin:4px 5px 2px;padding:3px 4px;border:1px solid #ff605c;border-radius:5px;max-height:45%;overflow-y:auto}
        .agenda-anchor{height:0}
        .agenda-date{font-size:11px;font-weight:550;color:#a5a5a5;line-height:19px;font-variant-numeric:tabular-nums}
        .is-today{color:#fff}.today-mark{display:block;color:#cecece;font-size:9px;line-height:10px}
        .agenda-list{list-style:none;margin:0;padding:0;min-width:0}
        .agenda-item{display:flex;align-items:baseline;gap:8px;color:#eee;line-height:19px;margin:0;padding:0}
        .agenda-title{min-width:0;flex:1;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
        .agenda-time{flex:none;color:#aeaeae;white-space:nowrap;font-size:10px;font-variant-numeric:tabular-nums}
        .agenda-empty{color:#969696;font-size:11px;line-height:19px}
      `;
      document.head.append(css);
      function label() {
        const index = weeks.findLastIndex(w => w.offsetTop <= scroll.scrollTop + 2);
        range.textContent = weeks[Math.max(index,0)].dataset.label;
      }
      scroll.addEventListener('scroll',label,{passive:true});
      window.jarvisCurrentWeek = () => { scroll.scrollTop = (anchor || weeks[initial]).offsetTop; label(); };
      requestAnimationFrame(() => requestAnimationFrame(window.jarvisCurrentWeek));
    })()
    """#
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source:Self.adapt,injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        let web = WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate = context.coordinator
        let policy = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">"#
        if let url = Self.boardURL, let html = try? String(contentsOf:url,encoding:.utf8) {
            web.loadHTMLString(policy + html,baseURL:nil)
        } else {
            web.loadHTMLString("<p>DEAN 상황판 파일이 없습니다.</p>",baseURL:nil)
        }
        return web
    }
    func updateNSView(_ web: WKWebView, context: Context) {
        if let last=context.coordinator.home, last != home {
            web.evaluateJavaScript("window.jarvisCurrentWeek?.()")
        }
        context.coordinator.home=home
    }
}

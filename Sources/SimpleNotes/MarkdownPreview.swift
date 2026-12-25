import Cocoa
import WebKit

extension NotesApp {
  private var previewNoteIdentity: String { currentURL?.standardizedFileURL.path ?? "draft" }

  func jumpToReadingHeading(line: Int) {
    guard mode.selectedSegment == 1, line >= 0 else { return }
    pendingPreviewHeading = (line, previewNoteIdentity)
    renderMarkdown()
  }

  private func jumpInRenderedPreview() {
    guard let target = pendingPreviewHeading else { return }
    guard target.identity == previewNoteIdentity else { pendingPreviewHeading = nil; return }
    guard previewReady, mode.selectedSegment == 1, let view = preview else { return }
    let generation = previewRenderGeneration
    view.evaluateJavaScript("window.jumpToSourceHeading(\(target.line))") { [weak self] result, error in
      guard let self, error == nil, result as? Bool == true,
        self.preview === view, generation == self.previewRenderGeneration,
        self.pendingPreviewHeading?.identity == target.identity,
        self.pendingPreviewHeading?.line == target.line else { return }
      self.pendingPreviewHeading = nil
    }
  }
  func scheduleMarkdownRender() {
    previewRenderWork?.cancel()
    guard mode.selectedSegment == 1 else { return }
    let work = DispatchWorkItem { [weak self] in
      guard let self = self, self.mode.selectedSegment == 1 else { return }
      self.renderMarkdown()
    }
    previewRenderWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
  }

  func renderMarkdown(coverImmediately: Bool = false) {
    if preview == nil {
      previewReady = false
      lastPreviewPayload = nil
    }
    if preview == nil {
      guard let script = markdownScript,
        let katexURL = Bundle.main.url(forResource: "katex", withExtension: "js"),
        let mathURL = Bundle.main.url(forResource: "markdown-math", withExtension: "js"),
        let cssURL = Bundle.main.url(forResource: "katex", withExtension: "css"),
        let katex = try? String(contentsOf: katexURL, encoding: .utf8),
        let math = try? String(contentsOf: mathURL, encoding: .utf8),
        let findURL = Bundle.main.url(forResource: "note-find", withExtension: "js"),
        let findScript = try? String(contentsOf: findURL, encoding: .utf8),
        let mathCSS = try? String(contentsOf: cssURL, encoding: .utf8),
        let colorsURL = Bundle.main.url(forResource: "note-colors", withExtension: "js"),
        let colorsScript = try? String(contentsOf: colorsURL, encoding: .utf8),
        let colorsCSSURL = Bundle.main.url(forResource: "note-colors", withExtension: "css"),
        let colorsCSS = try? String(contentsOf: colorsCSSURL, encoding: .utf8)
      else {
        finishPreviewLoading(error: true)
        return
      }
      let configuration = WKWebViewConfiguration()
      configuration.userContentController.add(TaskToggleHandler(owner: self), name: "taskToggle")
      let webView = WKWebView(frame: .zero, configuration: configuration)
      webView.translatesAutoresizingMaskIntoConstraints = false
      webView.setValue(false, forKey: "drawsBackground")
      webView.underPageBackgroundColor = editor.backgroundColor
      webView.navigationDelegate = self
      webView.allowedTouchTypes = [.indirect]
      previewContainer.addSubview(webView, positioned: .below,
        relativeTo: previewStatus.superview == nil ? nil : previewStatus)
      NSLayoutConstraint.activate([
        webView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
        webView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
        webView.topAnchor.constraint(equalTo: previewContainer.topAnchor),
        webView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
      ])
      preview = webView
      previewRenderGeneration += 1
      showPreviewLoading(immediately: true)
      webView.pageZoom = noteZoom
      let html = """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; font-src data:"><style>
        ::highlight(note-matches){background:rgba(255,215,0,.35)}::highlight(note-current){background:rgba(255,150,35,.65)}
        \(mathCSS)
        \(colorsCSS)
        .katex-display{overflow-x:auto;overflow-y:hidden;padding:.25em 0}.katex{overflow-wrap:normal}.math-error{color:var(--note-accent);white-space:pre-wrap}
        body.reading-focus{padding-bottom:44px}
        body[data-note-width="readable"]{max-width:760px;margin-left:auto;margin-right:auto;width:calc(100% - 48px)}
        html{scrollbar-width:none}html::-webkit-scrollbar{display:none}
        #note-scroll-thumb{position:fixed;right:0;top:2px;width:12px;z-index:10;touch-action:none;user-select:none;outline-offset:-1px}
        #note-scroll-thumb[hidden]{display:none}
        #note-scroll-thumb::after{content:'';position:absolute;right:3.5px;top:0;bottom:0;width:2.5px;border-radius:20px;background:var(--note-accent,#7383da);opacity:.55}
        #note-scroll-thumb.dragging::after{opacity:.85}
        #title[hidden]{display:none}#body :is(h1,h2,h3,h4,h5,h6){scroll-margin-top:12px}
        html{background:\(editorBackgroundHex);color-scheme:dark light}
        body{font:16px -apple-system,BlinkMacSystemFont,sans-serif;line-height:1.65;margin:24px;overflow-wrap:anywhere}h1,h2,h3{line-height:1.25}h1{font-size:28px}h2{font-size:23px}h3{font-size:19px}pre{padding:16px;background:rgba(128,128,128,.15);border-radius:8px;overflow:auto}code{font-family:ui-monospace,monospace;font-size:.9em}blockquote{border-left:3px solid #888;margin-left:0;padding-left:16px;color:#888}table{border-collapse:collapse;display:block;overflow:auto}th,td{border:1px solid #888;padding:7px 12px}a{color:var(--note-accent,#609bff)}.task-item{list-style:none}.task-item input{margin-left:-1.4em;margin-right:.45em;accent-color:var(--note-accent,#ff575f);cursor:pointer}.date{color:#888;font-size:12px}hr{border:0;border-top:1px solid #888}
        </style></head><body><h1 id="title"></h1><div class="date" id="date"></div><main id="body"></main><div id="note-scroll-thumb" role="scrollbar" aria-controls="body" aria-label="Прокрутка заметки" aria-orientation="vertical" aria-valuemin="0" aria-valuemax="100" aria-valuenow="0" tabindex="0" hidden></div><script>\(script)
        \(katex)
        \(math)
        \(findScript)
        \(colorsScript)
        const parser=markdownit({html:false,linkify:true,breaks:true}).use(noteMath).use(noteColors);
        const noteScrollThumb=document.getElementById('note-scroll-thumb');
        let noteScrollFrame=0,noteScrollDrag=null;
        const noteScrollMetrics=()=>{
          const root=document.scrollingElement;
          const range=root.scrollHeight-root.clientHeight;
          const length=root.clientHeight-4;
          const height=Math.min(length-1,Math.max(24,length*root.clientHeight/root.scrollHeight));
          return {root,range,length,height,travel:length-height};
        };
        function updateNoteScroll(){
          noteScrollFrame=0;
          const {root,range,length,height,travel}=noteScrollMetrics();
          noteScrollThumb.hidden=range<=1||length<=12;
          if(noteScrollThumb.hidden)return;
          const position=Math.max(0,Math.min(1,root.scrollTop/range));
          noteScrollThumb.style.height=height+'px';
          noteScrollThumb.style.top=(2+travel*position)+'px';
          noteScrollThumb.setAttribute('aria-valuenow',String(Math.round(position*100)));
        }
        const scheduleNoteScroll=()=>{
          if(!noteScrollFrame)noteScrollFrame=requestAnimationFrame(updateNoteScroll);
        };
        window.addEventListener('scroll',scheduleNoteScroll,{passive:true});
        window.addEventListener('resize',scheduleNoteScroll,{passive:true});
        if(window.ResizeObserver){
          const watch=new ResizeObserver(scheduleNoteScroll);
          watch.observe(document.body);
        }
        noteScrollThumb.addEventListener('pointerdown',event=>{
          if(event.button!==0)return;
          const {root,range,travel}=noteScrollMetrics();
          if(range<=0||travel<=0)return;
          event.preventDefault();
          noteScrollThumb.setPointerCapture(event.pointerId);
          noteScrollDrag={id:event.pointerId,y:event.clientY,start:root.scrollTop,range,travel};
          noteScrollThumb.classList.add('dragging');
        });
        noteScrollThumb.addEventListener('pointermove',event=>{
          if(noteScrollDrag?.id!==event.pointerId)return;
          document.scrollingElement.scrollTop=noteScrollDrag.start+(event.clientY-noteScrollDrag.y)*noteScrollDrag.range/noteScrollDrag.travel;
        });
        const endNoteScrollDrag=event=>{
          if(noteScrollDrag?.id!==event.pointerId)return;
          noteScrollDrag=null;
          noteScrollThumb.classList.remove('dragging');
        };
        for(const name of ['pointerup','pointercancel','lostpointercapture'])noteScrollThumb.addEventListener(name,endNoteScrollDrag);
        noteScrollThumb.addEventListener('keydown',event=>{
          const {root,range}=noteScrollMetrics();
          const keys={ArrowUp:root.scrollTop-40,ArrowDown:root.scrollTop+40,
            PageUp:root.scrollTop-root.clientHeight,PageDown:root.scrollTop+root.clientHeight,Home:0,End:range};
          if(!Object.prototype.hasOwnProperty.call(keys,event.key))return;
          event.preventDefault();
          root.scrollTop=keys[event.key];
        });
        let renderedIdentity;
        window.jumpToSourceHeading=line=>{
          const target=document.querySelector('#body [data-source-heading="'+line+'"]');
          if(!target)return false;
          target.scrollIntoView({block:'start',behavior:'instant'});
          return true;
        };
        window.renderNote=(note,theme,revision)=>{
          const position=renderedIdentity===note[3]?window.scrollY:0;
          renderedIdentity=note[3];
          document.documentElement.style.colorScheme=theme;
          document.documentElement.dataset.noteTheme=theme;
          const title=document.getElementById('title'); title.textContent=note[1];
          document.getElementById('date').textContent=note[2];
          const tokens=parser.parse(note[0],{});
          for(let i=0;i<tokens.length;i++){
            if(tokens[i].type==='heading_open'&&tokens[i].map)tokens[i].attrSet('data-source-heading',String(tokens[i].map[0]));
            if(tokens[i].type!=='list_item_open')continue;
            const inline=tokens[i+2];
            if(!inline||inline.type!=='inline'||!inline.children)continue;
            const first=inline.children[0];
            if(!first||first.type!=='text')continue;
            const match=inline.content.match(/^\\[([ xX])\\](?:\\s+|$)/);
            if(!match)continue;
            const line=tokens[i].map[0];
            first.content=first.content.slice(match[0].length);
            inline.children.unshift({type:'html_inline',content:'<input type="checkbox" data-line="'+line+'"'+(match[1].toLowerCase()==='x'?' checked':'')+'>'});
            tokens[i].attrJoin('class','task-item');
          }
          const body=document.getElementById('body');
          body.innerHTML=parser.renderer.render(tokens,parser.options,{});
          const first=body.firstElementChild;
          const norm=value=>value.trim().normalize('NFC').toLowerCase();
          title.hidden=!note[1].trim()||Boolean(first&&first.tagName.match(/^H[1-6]$/)&&norm(first.textContent)===norm(note[1]));
          window.scrollTo(0,position);
          scheduleNoteScroll();
          document.querySelectorAll('#body a[href^="#"]').forEach(link=>{
            link.addEventListener('click',event=>{
              event.preventDefault();
              let id;
              try { id=decodeURIComponent(link.getAttribute('href').slice(1)).normalize('NFC'); }
              catch (_) { return; }
              const target=document.getElementById(id);
              if(target)target.scrollIntoView({block:'start'});
            });
          });
          document.querySelectorAll('input[data-line]').forEach(input=>{
            input.setAttribute('aria-label',input.parentElement.textContent.trim());
            input.addEventListener('change',()=>{
              window.webkit.messageHandlers.taskToggle.postMessage({line:Number(input.dataset.line),checked:input.checked,revision});
            });
          });
        };

        </script></body></html>
        """
      webView.loadHTMLString(html, baseURL: nil)
    }
    guard previewReady else { return }
    updateReadingFocusStyle()
    do {
      let data = try JSONSerialization.data(withJSONObject: [
        editor.string, titleField.stringValue,
        showDates ? noteDate : "", previewNoteIdentity,
      ])
      let json = String(decoding: data, as: UTF8.self).replacingOccurrences(
        of: "<", with: "\\u003c")
      let theme =
        (NSApp.appearance ?? window.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua])
          == .darkAqua ? "dark" : "light"
      let styleValues: [String: Any] = [
        "accent": isCustomTheme ? (isGraphite ? "#9BCBE7" : "#DCA16C") : "#609bff",
        "font": editorStyle?.fontName ?? "-apple-system",
        "size": editorStyle?.fontSize ?? 16,
        "readableWidth": readableNoteWidth,
        "background": editorBackgroundHex,
        "foreground": editorForegroundHex,
      ]
      // Dictionary iteration order is not stable between constructions. The JSON
      // participates in the cache key, so identical styles need identical bytes.
      let styleData = try JSONSerialization.data(withJSONObject: styleValues, options: [.sortedKeys])
      let styleJSON = String(decoding: styleData, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
      let contentKey = styleJSON + json + theme + (currentURL?.path ?? "draft")
      guard contentKey != lastPreviewPayload else { jumpInRenderedPreview(); return }
      lastPreviewPayload = contentKey
      previewRenderGeneration += 1
      let generation = previewRenderGeneration
      showPreviewLoading(immediately: coverImmediately)
      if !updatingTask || previewRevision.isEmpty { previewRevision = UUID().uuidString }
      let payload = "var s=\(styleJSON);document.documentElement.style.setProperty('--note-accent',s.accent);document.body.style.fontFamily=s.font;document.body.style.fontSize=s.size+'px';document.documentElement.style.backgroundColor=s.background;document.body.style.backgroundColor=s.background;document.body.style.color=s.foreground;document.body.dataset.noteWidth=s.readableWidth?'readable':'full';window.renderNote(\(json), '\(theme)', '\(previewRevision)')"
      let renderingView = preview
      renderingView?.evaluateJavaScript(payload) { [weak self] _, error in
        guard let self = self, generation == self.previewRenderGeneration,
          self.preview === renderingView else { return }
        if let error = error {
          print("Preview JS error: \(error)")
          // Retry this payload on the next update, without destroying the WebView.
          if self.lastPreviewPayload == contentKey { self.lastPreviewPayload = nil }
          self.finishPreviewLoading(error: true)
        } else {
          self.previewRecoveryAttempts = 0
          self.updateNoteFind()
          self.jumpInRenderedPreview()
          if let renderingView = renderingView {
            self.finishRenderedPreview(generation: generation, in: renderingView)
          }
        }
      }
    } catch { showError(error.localizedDescription) }
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = action.request.url else {
      decisionHandler(.allow)
      return
    }
    if (url.absoluteString == "about:blank" || (url.scheme == "about" && url.path == "blank" && url.fragment != nil)) {
      decisionHandler(.allow)
      return
    }
    if action.navigationType == .linkActivated,
      ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "")
    {
      NSWorkspace.shared.open(url)
    }
    decisionHandler(.cancel)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard webView === preview else { return }
    previewReady = true
    renderMarkdown()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    guard webView === preview else { return }
    webView.removeFromSuperview()
    preview = nil
    previewReady = false
    lastPreviewPayload = nil
    previewRenderGeneration += 1
    if mode.selectedSegment == 1 {
      if previewRecoveryAttempts < 2 {
        previewRecoveryAttempts += 1
        renderMarkdown()
      } else { finishPreviewLoading(error: true) }
    }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    guard webView === preview else { return }
    previewReady = false
    lastPreviewPayload = nil
    previewRenderGeneration += 1
    finishPreviewLoading(error: true)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    guard webView === preview else { return }
    previewReady = false
    lastPreviewPayload = nil
    previewRenderGeneration += 1
    finishPreviewLoading(error: true)
  }
}

import Cocoa
import WebKit

extension NotesApp {
  private var previewNoteIdentity: String { currentURL?.standardizedFileURL.path ?? "draft" }

  func restorePendingMapReadingPosition() {
    guard let pending = pendingMapReadingPosition, pending.identity == previewNoteIdentity,
      previewReady, mode.selectedSegment == 1, let view = preview else { return }
    let identity = (try? JSONSerialization.data(withJSONObject: [pending.identity])).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    let generation = previewRenderGeneration
    view.evaluateJavaScript("window.restoreMapReadingPosition(\(identity)[0], \(pending.position.json))") { [weak self] result, error in
      guard let self, self.preview === view, self.previewRenderGeneration == generation,
        error == nil, result as? Bool == true,
        self.pendingMapReadingPosition?.identity == pending.identity else { return }
      self.pendingMapReadingPosition = nil
    }
  }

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
      configuration.userContentController.add(MapReadingPositionHandler(owner: self), name: "mapReadingPosition")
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
        \(mathCSS)
        \(colorsCSS)
        .katex-display{overflow-x:auto;overflow-y:hidden;padding:.25em 0}.katex{overflow-wrap:normal}.math-error{color:var(--note-accent);white-space:pre-wrap}
        body.reading-focus{padding-bottom:12px}
        body[data-note-width="readable"]{max-width:760px;margin-left:auto;margin-right:auto;width:calc(100% - 48px)}
        html{scrollbar-width:none;overflow-anchor:none}html::-webkit-scrollbar{display:none}
        #note-scroll-thumb{position:fixed;right:0;top:2px;width:12px;z-index:10;touch-action:none;user-select:none;outline-offset:-1px}
        #note-scroll-thumb[hidden]{display:none}
        #note-scroll-thumb::after{content:'';position:absolute;right:3.5px;top:0;bottom:0;width:2.5px;border-radius:20px;background:var(--note-accent,#7383da);opacity:.55}
        #note-scroll-thumb.dragging::after{opacity:.85}
        #title[hidden],#empty-note[hidden]{display:none}#empty-note{color:inherit;opacity:.72;font-size:.95em}#body :is(h1,h2,h3,h4,h5,h6){scroll-margin-top:12px}
        #body a[data-note-link-state="missing"],#body a[data-note-link-state="ambiguous"],#body a[data-note-link-state="invalid"]{text-decoration-line:underline;text-decoration-style:dashed;text-underline-offset:.18em;color:inherit}
        #body a[data-note-link-state="missing"]::after,#body a[data-note-link-state="ambiguous"]::after,#body a[data-note-link-state="invalid"]::after{content:" !";font-size:.75em;font-weight:600;color:inherit}
        #body a[data-note-link-state="checking"]{text-decoration-style:dotted;text-underline-offset:.18em}
        html{background:\(editorBackgroundHex);color-scheme:dark light}
        body{font:16px -apple-system,BlinkMacSystemFont,sans-serif;line-height:1.65;margin:24px;overflow-wrap:anywhere}h1,h2,h3{line-height:1.25}h1{font-size:28px}h2{font-size:23px}h3{font-size:19px}pre{padding:16px;background:rgba(128,128,128,.15);border-radius:8px;overflow:auto}code{font-family:ui-monospace,monospace;font-size:.9em}blockquote{border-left:3px solid #888;margin-left:0;padding-left:16px;color:#888}table{border-collapse:collapse;display:block;overflow:auto}th,td{border:1px solid #888;padding:7px 12px}a{color:var(--note-accent,#609bff)}.task-item{list-style:none}.task-item input{margin-left:-1.4em;margin-right:.45em;accent-color:var(--note-accent,#ff575f);cursor:pointer}.date{color:#888;font-size:12px}hr{border:0;border-top:1px solid #888}
        </style></head><body><h1 id="title"></h1><div class="date" id="date"></div><main id="body"></main><p id="empty-note" hidden>В этой заметке пока нет текста.</p><span id="note-link-status-missing" hidden>Заметка не найдена в текущей библиотеке</span><span id="note-link-status-ambiguous" hidden>Несколько заметок имеют этот идентификатор</span><span id="note-link-status-invalid" hidden>Некорректная ссылка на заметку</span><span id="note-link-status-checking" hidden>Статус ссылки пока недоступен</span><div id="note-scroll-thumb" role="scrollbar" aria-controls="body" aria-label="Прокрутка заметки" aria-orientation="vertical" aria-valuemin="0" aria-valuemax="100" aria-valuenow="0" tabindex="0" hidden></div><script>\(script)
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
        // Preserve the actual visible text, not its old pixel scroll offset.
        // WebKit can rewrap hundreds of lines when the native library panel
        // changes the viewport. Keep a live DOM range across the resize event,
        // before the next paint, without rerendering Markdown or delaying UI.
        function noteReadingLayoutKey(){
          const root=document.scrollingElement,rect=document.body.getBoundingClientRect();
          return [root.clientWidth,root.clientHeight,root.scrollHeight,rect.width,rect.height].join(':');
        }
        let noteReadingLayout=noteReadingLayoutKey();
        let noteReadingAnchor=null,noteReadingRestoredY=null;
        let noteReadingResizeFrame=0,noteReadingResizePasses=0;
        let noteReadingResizeDeadline=0,noteReadingResizeOffsets=[];
        function cancelNoteReadingResize(){
          if(noteReadingResizeFrame)cancelAnimationFrame(noteReadingResizeFrame);
          noteReadingResizeFrame=0;noteReadingResizePasses=0;
          noteReadingResizeDeadline=0;noteReadingResizeOffsets=[];
        }
        function recordNoteReadingResizeOffset(y){
          if(!noteReadingResizeOffsets.some(value=>Math.abs(value-y)<1)){
            noteReadingResizeOffsets.push(y);
            if(noteReadingResizeOffsets.length>8)noteReadingResizeOffsets.shift();
          }
        }
        function beginNoteReadingResize(layout){
          if(!noteReadingResizeFrame)noteReadingResizeOffsets=[];
          noteReadingLayout=layout;noteReadingResizePasses=3;
          // A background WebKit view can throttle animation frames. A pending
          // verification must not own every subsequent scroll indefinitely.
          noteReadingResizeDeadline=performance.now()+250;
          recordNoteReadingResizeOffset(document.scrollingElement.scrollTop);
        }
        function resizeOwnsNoteReadingOffset(){
          const y=document.scrollingElement.scrollTop;
          return performance.now()<=noteReadingResizeDeadline&&noteReadingResizeOffsets.some(value=>Math.abs(value-y)<1.5);
        }
        function captureNoteReadingAnchor(){
          const root=document.scrollingElement, body=document.getElementById('body');
          if(root.scrollTop<=1)return {top:true};
          const bounds=body.getBoundingClientRect();
          const xs=[bounds.left+Math.min(32,bounds.width/2),bounds.left+bounds.width/2];
          if(document.caretRangeFromPoint){
            // Anchor a character on the first visible line even inside a long
            // paragraph or code/list item. A DOM Range survives pure reflow.
            for(const y of [2,8,16,24,40,64])for(const x of xs){
              if(x<0||x>=root.clientWidth||y>=root.clientHeight)continue;
              const caret=document.caretRangeFromPoint(x,y);
              const node=caret?.startContainer;
              if(!node||node.nodeType!==Node.TEXT_NODE||!body.contains(node)||!node.length)continue;
              const start=Math.min(caret.startOffset,node.length-1);
              const range=document.createRange();range.setStart(node,start);range.setEnd(node,start+1);
              const rect=range.getBoundingClientRect();
              if(rect.height>0&&rect.bottom>0&&rect.top<root.clientHeight){
                return {range,offset:rect.top};
              }
            }
          }
          // Blank margins, tables or inline widgets may not expose a text
          // caret. Fall back to the first visible document block.
          const block=Array.from(body.children).find(e=>e.getBoundingClientRect().bottom>0);
          return block?{block,offset:block.getBoundingClientRect().top}:null;
        }
        function rememberNoteReadingAnchor(){
          cancelNoteReadingResize();noteReadingLayout=noteReadingLayoutKey();
          noteReadingAnchor=captureNoteReadingAnchor();noteReadingRestoredY=null;
          if(renderedIdentity){
            const body=document.getElementById('body'), anchor=noteReadingAnchor;
            let node=anchor?.range?.startContainer??anchor?.block, path=[];
            while(node&&node!==body){
              const parent=node.parentNode;if(!parent){path=[];break;}
              path.unshift(Array.prototype.indexOf.call(parent.childNodes,node));node=parent;
            }
            if(node!==body)path=[];
            const position={identity:renderedIdentity,y:document.scrollingElement.scrollTop,path,
              offset:anchor?.offset??0};
            if(anchor?.range)position.character=anchor.range.startOffset;
            window.webkit.messageHandlers.mapReadingPosition.postMessage(position);
          }
        }
        function restoreNoteReadingAnchor(){
          const root=document.scrollingElement, anchor=noteReadingAnchor;
          if(!anchor)return;
          if(anchor.top){root.scrollTop=0;noteReadingRestoredY=root.scrollTop;recordNoteReadingResizeOffset(root.scrollTop);return;}
          const rect=anchor.range?.startContainer.isConnected?anchor.range.getBoundingClientRect():
            anchor.block?.isConnected?anchor.block.getBoundingClientRect():null;
          if(!rect)return;
          if(Math.abs(rect.top-anchor.offset)>0.25)root.scrollTop+=rect.top-anchor.offset;
          noteReadingRestoredY=root.scrollTop;
          recordNoteReadingResizeOffset(root.scrollTop);
        }
        function verifyNoteReadingResize(){
          const layout=noteReadingLayoutKey();
          if(layout!==noteReadingLayout)beginNoteReadingResize(layout);
          else if(!resizeOwnsNoteReadingOffset()){
            // A new scroll can occur before its scroll event is delivered.
            // Do not snap back to the previous section in that animation frame.
            noteReadingResizeFrame=0;rememberNoteReadingAnchor();scheduleNoteScroll();return;
          }
          noteReadingResizeFrame=0;
          // WebKit can deliver viewport resize, body reflow and the final
          // scrolling-tree update on distinct frames. Keep the same pre-
          // reflow DOM range until geometry and corrected scroll settle.
          restoreNoteReadingAnchor();scheduleNoteScroll();
          if(--noteReadingResizePasses>0)noteReadingResizeFrame=requestAnimationFrame(verifyNoteReadingResize);
        }
        function noteReadingDidResize(){
          const layout=noteReadingLayoutKey();
          if(layout!==noteReadingLayout){
            beginNoteReadingResize(layout);restoreNoteReadingAnchor();
            if(!noteReadingResizeFrame)noteReadingResizeFrame=requestAnimationFrame(verifyNoteReadingResize);
          }
          scheduleNoteScroll();
        }
        function userMayScrollReading(){
          // A real user gesture takes ownership immediately, not after the
          // resize verification frames. Its next scroll establishes a new range.
          cancelNoteReadingResize();noteReadingLayout=noteReadingLayoutKey();noteReadingRestoredY=null;
        }
        window.addEventListener('wheel',userMayScrollReading,{passive:true});
        window.addEventListener('touchstart',userMayScrollReading,{passive:true});
        window.addEventListener('keydown',event=>{
          if(['ArrowUp','ArrowDown','PageUp','PageDown','Home','End',' '].includes(event.key))userMayScrollReading();
        });
        window.addEventListener('scroll',()=>{
          const root=document.scrollingElement;
          if(noteReadingLayoutKey()!==noteReadingLayout){noteReadingDidResize();return;}
          // Resize-induced scroll callbacks can arrive after the resize
          // event, even with the native tree's previous pixel offset.
          if(noteReadingResizeFrame){
            if(resizeOwnsNoteReadingOffset()){restoreNoteReadingAnchor();scheduleNoteScroll();return;}
            // Only offsets observed during this geometry change belong to the
            // resize, not an unrelated reading/search/assistive scroll jump.
            rememberNoteReadingAnchor();scheduleNoteScroll();return;
          }
          if(noteReadingRestoredY!==null&&Math.abs(root.scrollTop-noteReadingRestoredY)<1){scheduleNoteScroll();return;}
          rememberNoteReadingAnchor();scheduleNoteScroll();
        },{passive:true});
        window.addEventListener('resize',noteReadingDidResize,{passive:true});
        if(window.ResizeObserver){
          const watch=new ResizeObserver(noteReadingDidResize);
          watch.observe(document.documentElement);watch.observe(document.body);
        }
        noteScrollThumb.addEventListener('pointerdown',event=>{
          if(event.button!==0)return;
          const {root,range,travel}=noteScrollMetrics();
          if(range<=0||travel<=0)return;
          event.preventDefault();userMayScrollReading();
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
        let renderedIdentity,renderedGeneration;
        let authoredNoteLinkAttributes=new WeakMap();
        window.collectRenderedNoteLinks=generation=>{
          if(generation!==renderedGeneration)return [];
          return Array.from(new Set(Array.from(document.querySelectorAll('#body a[href]'),a=>a.getAttribute('href'))));
        };
        window.updateRenderedNoteLinks=(generation,states)=>{
          if(generation!==renderedGeneration)return false;
          document.querySelectorAll('#body a[href]').forEach(anchor=>{
            const href=anchor.getAttribute('href');
            const state=Object.prototype.hasOwnProperty.call(states,href)?states[href]:null;
            const hint=state&&document.getElementById('note-link-status-'+state);
            let original=authoredNoteLinkAttributes.get(anchor);
            if(!original){
              if(!hint)return;
              original={title:anchor.getAttribute('title'),description:anchor.getAttribute('aria-describedby')};
              authoredNoteLinkAttributes.set(anchor,original);
            }
            const restore=(name,value)=>value==null?anchor.removeAttribute(name):anchor.setAttribute(name,value);
            if(hint){
              anchor.dataset.noteLinkState=state;
              anchor.setAttribute('title',[original.title,hint.textContent].filter(Boolean).join(' — '));
              anchor.setAttribute('aria-describedby',[original.description,hint.id].filter(Boolean).join(' '));
            }else{
              delete anchor.dataset.noteLinkState;
              restore('title',original.title);
              restore('aria-describedby',original.description);
            }
          });
          return true;
        };
        window.jumpToSourceHeading=line=>{
          const target=document.querySelector('#body [data-source-heading="'+line+'"]');
          if(!target)return false;
          target.scrollIntoView({block:'start',behavior:'instant'});rememberNoteReadingAnchor();
          return true;
        };
        function applyStoredReadingPosition(position){
          if(!position||!Number.isFinite(position.y))return;
          const root=document.scrollingElement, body=document.getElementById('body');
          let node=body;
          for(const index of (Array.isArray(position.path)?position.path:[])){
            node=node?.childNodes[index];if(!node)break;
          }
          let rect=null;
          if(node&&node!==body){
            if(node.nodeType===Node.TEXT_NODE&&Number.isInteger(position.character)&&node.length){
              const offset=Math.min(position.character,node.length-1), range=document.createRange();
              range.setStart(node,offset);range.setEnd(node,offset+1);rect=range.getBoundingClientRect();
            }else if(node.nodeType===Node.ELEMENT_NODE){rect=node.getBoundingClientRect();}
          }
          if(rect&&rect.height>0&&Number.isFinite(position.offset)){
            root.scrollTop+=rect.top-position.offset;
          }else root.scrollTop=Math.max(0,position.y);
        }
        window.restoreMapReadingPosition=(identity,position)=>{
          if(identity!==renderedIdentity||!position)return false;
          applyStoredReadingPosition(position);rememberNoteReadingAnchor();return true;
        };
        window.renderNote=(note,theme,revision,generation,restorePosition)=>{
          renderedGeneration=generation;
          authoredNoteLinkAttributes=new WeakMap();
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
          clearNoteFindPaint();
          body.innerHTML=parser.renderer.render(tokens,parser.options,{});
          document.getElementById('empty-note').hidden=Boolean(note[0].trim());
          const first=body.firstElementChild;
          const norm=value=>value.trim().normalize('NFC').toLowerCase();
          title.hidden=!note[1].trim()||Boolean(first&&first.tagName.match(/^H[1-6]$/)&&norm(first.textContent)===norm(note[1]));
          if(restorePosition)applyStoredReadingPosition(restorePosition);else window.scrollTo(0,position);
          rememberNoteReadingAnchor();
          scheduleNoteScroll();
          document.querySelectorAll('#body a[href^="#"]').forEach(link=>{
            link.addEventListener('click',event=>{
              event.preventDefault();
              let id;
              try { id=decodeURIComponent(link.getAttribute('href').slice(1)).normalize('NFC'); }
              catch (_) { return; }
              const target=document.getElementById(id);
              if(target){target.scrollIntoView({block:'start'});rememberNoteReadingAnchor();}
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
      guard contentKey != lastPreviewPayload else {
        restorePendingMapReadingPosition()
        jumpInRenderedPreview()
        refreshLinkAvailability()
        return
      }
      lastPreviewPayload = contentKey
      previewRenderGeneration += 1
      let generation = previewRenderGeneration
      showPreviewLoading(immediately: coverImmediately)
      if !updatingTask || previewRevision.isEmpty { previewRevision = UUID().uuidString }
      let restorePosition = pendingMapReadingPosition.flatMap { $0.identity == previewNoteIdentity ? $0.position : nil }
      let restoreArgument = restorePosition?.json ?? "null"
      let payload = "var s=\(styleJSON);document.documentElement.style.setProperty('--note-accent',s.accent);document.body.style.fontFamily=s.font;document.body.style.fontSize=s.size+'px';document.documentElement.style.backgroundColor=s.background;document.body.style.backgroundColor=s.background;document.body.style.color=s.foreground;document.body.dataset.noteWidth=s.readableWidth?'readable':'full';window.renderNote(\(json), '\(theme)', '\(previewRevision)', \(generation), \(restoreArgument))"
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
          if restorePosition != nil, self.pendingMapReadingPosition?.identity == self.previewNoteIdentity {
            self.pendingMapReadingPosition = nil
          }
          self.restorePendingMapReadingPosition()
          self.updateNoteFind()
          self.jumpInRenderedPreview()
          self.refreshLinkAvailability()
          if let renderingView = renderingView {
            self.finishRenderedPreview(generation: generation, in: renderingView)
          }
        }
      }
    } catch { showError(error.localizedDescription) }
  }

  /// Repaint actual anchors against the latest immutable graph without
  /// rebuilding Markdown, losing scroll/selection, or writing to the note.
  func refreshLinkAvailability() {
    guard previewReady, mode.selectedSegment == 1, let view = preview else { return }
    previewLinkAvailabilityGeneration += 1
    let request = previewLinkAvailabilityGeneration
    let render = previewRenderGeneration
    let library = root.standardizedFileURL
    view.evaluateJavaScript("window.collectRenderedNoteLinks(\(render))") { [weak self, weak view] result, error in
      guard let self, let view, error == nil, self.preview === view,
            self.previewLinkAvailabilityGeneration == request,
            self.previewRenderGeneration == render, self.mode.selectedSegment == 1,
            self.root.standardizedFileURL == library,
            let hrefs = result as? [String] else { return }
      let graph = self.noteLinkGraph.flatMap { $0.root == library ? $0 : nil }
      var states: [String: String] = [:]
      for href in hrefs {
        guard let url = URL(string: href) else {
          if href.lowercased().hasPrefix("simplenotes://note-id?") { states[href] = "invalid" }
          continue
        }
        if let id = NoteLinkIdentity.id(from: url) {
          if let graph {
            if graph.ambiguousIDs.contains(id) { states[href] = "ambiguous" }
            else if graph.resolve(id: id) == nil { states[href] = "missing" }
          } else { states[href] = "checking" }
        } else if url.scheme?.lowercased() == "simplenotes", url.host?.lowercased() == "note-id" {
          states[href] = "invalid"
        }
      }
      guard let data = try? JSONSerialization.data(withJSONObject: states, options: [.sortedKeys]) else { return }
      let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
      view.evaluateJavaScript("window.updateRenderedNoteLinks(\(render),\(json))", completionHandler: nil)
    }
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard webView === preview, let url = action.request.url else {
      decisionHandler(.cancel)
      return
    }
    if (url.absoluteString == "about:blank" || (url.scheme == "about" && url.path == "blank" && url.fragment != nil)) {
      decisionHandler(.allow)
      return
    }
    // WebKit never navigates to a custom scheme or external page itself.
    // A real, user-activated main-frame link can invoke only named routes.
    guard action.navigationType == .linkActivated, action.sourceFrame.isMainFrame else {
      decisionHandler(.cancel)
      return
    }
    decisionHandler(.cancel)
    if NoteLinkIdentity.id(from: url) != nil {
      openInternalNoteLink(url)
    } else if NoteCalendarText.destination(url) != nil {
      openCalendarNoteURL(url)
    } else if ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") {
      NSWorkspace.shared.open(url)
    } else if url.scheme?.lowercased() == "simplenotes", url.host?.lowercased() == "note-id" {
      showError("Некорректная ссылка на заметку.")
    }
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

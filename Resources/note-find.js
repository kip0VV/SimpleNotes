// Paint matches with ordinary backgrounds in a noninteractive viewport layer.
// CSS Custom Highlight can register valid ranges yet fail to rasterize them
// in native WebKit. Keep authored Markdown's DOM and reading anchors intact.
let noteFindFragments = [], noteFindRects = [];
let noteFindLayer = null, noteFindFrame = 0, noteFindGeometryDirty = false;
function clearNoteFindPaint() {
  if (noteFindFrame) cancelAnimationFrame(noteFindFrame);
  noteFindFrame = 0;
  noteFindFragments = []; noteFindRects = [];
  noteFindGeometryDirty = false;
  noteFindLayer?.remove(); noteFindLayer = null;
}
function measureNoteFindRanges() {
  const scrollX = window.scrollX, scrollY = window.scrollY;
  const clips = new Map(), boxes = [];
  // Clip each fragment to its nested scrollports (code, tables, formulas),
  // but not to the root viewport: root scrolling reuses cached geometry.
  const clipFor = element => {
    if (!element || element === document.body || element === document.documentElement)
      return {left:-Infinity,right:Infinity,top:-Infinity,bottom:Infinity};
    if (clips.has(element)) return clips.get(element);
    const clip = {...clipFor(element.parentElement)};
    const style = getComputedStyle(element);
    if (style.overflowX !== 'visible' || style.overflowY !== 'visible') {
      const rect = element.getBoundingClientRect();
      if (style.overflowX !== 'visible') {
        clip.left = Math.max(clip.left,rect.left+element.clientLeft);
        clip.right = Math.min(clip.right,rect.left+element.clientLeft+element.clientWidth);
      }
      if (style.overflowY !== 'visible') {
        clip.top = Math.max(clip.top,rect.top+element.clientTop);
        clip.bottom = Math.min(clip.bottom,rect.top+element.clientTop+element.clientHeight);
      }
    }
    clips.set(element,clip);
    return clip;
  };
  for (const {range,current} of noteFindFragments) {
    if (!range.startContainer.isConnected) continue;
    const clip = clipFor(range.startContainer.parentElement);
    for (const rect of range.getClientRects()) {
      const x = Math.max(rect.left,clip.left), y = Math.max(rect.top,clip.top);
      const width = Math.min(rect.right,clip.right)-x, height = Math.min(rect.bottom,clip.bottom)-y;
      if (width > 0 && height > 0) boxes.push({x:x+scrollX,y:y+scrollY,width,height,current});
    }
  }
  noteFindRects = boxes;
}
function paintNoteFindRanges() {
  noteFindFrame = 0;
  if (!noteFindLayer) return;
  if (noteFindGeometryDirty) { measureNoteFindRanges();noteFindGeometryDirty = false; }
  const layer = noteFindLayer, viewport = layer.getBoundingClientRect();
  const scrollX = window.scrollX, scrollY = window.scrollY;
  const visible = document.createDocumentFragment();
  // Only allocate elements for visible matches. Main-document scrolling costs
  // no Range layout work, even for thousands of matches in a long note.
  for (const rect of noteFindRects) {
    const x = rect.x-scrollX-viewport.left, y = rect.y-scrollY-viewport.top;
    if (x+rect.width<=0 || y+rect.height<=0 || x>=viewport.width || y>=viewport.height) continue;
    const box = document.createElement('span');
    Object.assign(box.style,{position:'absolute',left:x+'px',top:y+'px',width:rect.width+'px',height:rect.height+'px',backgroundColor:rect.current?'rgba(255,150,35,.65)':'rgba(255,215,0,.35)'});
    visible.appendChild(box);
  }
  layer.replaceChildren(visible);
}
function scheduleNoteFindPaint(remeasure) {
  if (!noteFindLayer) return;
  noteFindGeometryDirty ||= remeasure;
  if (!noteFindFrame) noteFindFrame=requestAnimationFrame(paintNoteFindRanges);
}
window.addEventListener('resize',()=>scheduleNoteFindPaint(true),{passive:true});
window.addEventListener('scroll',event=>{
  const rootScroll=event.target===document || event.target===document.documentElement || event.target===window;
  scheduleNoteFindPaint(!rootScroll);
},{capture:true,passive:true});
if (window.ResizeObserver) {
  const observer = new ResizeObserver(()=>scheduleNoteFindPaint(true));
  observer.observe(document.documentElement);observer.observe(document.body);
}

window.findInNote = (query, requestedIndex, scroll) => {
  // 1. Очищаем предыдущие результаты поиска
  if (window.CSS && CSS.highlights) {
    // Empty the registered ranges first. Older WebKit versions can leave their
    // painted backgrounds behind when a registry entry is simply deleted.
    CSS.highlights.get('note-matches')?.clear();
    CSS.highlights.get('note-current')?.clear();
    CSS.highlights.delete('note-matches');
    CSS.highlights.delete('note-current');
  }
  clearNoteFindPaint();
  window.getSelection()?.removeAllRanges();

  if (!query.trim()) return {count:0,index:0};

  const body = document.getElementById('body');
  if (!body) return {count:0,index:0};

  // 2. Собираем текстовые узлы
  const nodes = [];
  const walker = document.createTreeWalker(body, NodeFilter.SHOW_TEXT, {
    acceptNode: node => {
      // Пропускаем скрипты, стили и математические формулы KaTeX
      if (node.parentElement && node.parentElement.closest('.katex-mathml,script,style')) {
        return NodeFilter.FILTER_REJECT;
      }
      return NodeFilter.FILTER_ACCEPT;
    }
  });

  let node, text = '', previousBlock = null;
  while ((node = walker.nextNode())) {
    const block = node.parentElement.closest('p,h1,h2,h3,h4,h5,h6,li,pre,td,th,blockquote,.katex-display');
    if (previousBlock && block !== previousBlock) text += '\n';
    previousBlock = block;
    nodes.push({node, start:text.length, end:text.length+node.textContent.length});
    text += node.textContent;
  }

  // 3. Ищем совпадения
  const ranges = [], fragmentsByMatch = [];
  const words = query.trim().split(/\s+/u).filter(Boolean);
  if (!words.length) return {count:0,index:0};

  const escaped = words.map(word => word.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('\\s+');
  let firstIndex = 0, lastIndex = 0;

  for (const match of text.matchAll(new RegExp(escaped, 'giu'))) {
    const found = match.index, end = found + match[0].length;
    while (firstIndex < nodes.length && nodes[firstIndex].end <= found) firstIndex++;
    while (lastIndex < nodes.length && nodes[lastIndex].end < end) lastIndex++;
    const first = nodes[firstIndex], last = nodes[lastIndex];
    if (first && last && first.start <= found && last.start < end) {
      const range = document.createRange();
      range.setStart(first.node, found-first.start);
      range.setEnd(last.node, end-last.start);
      ranges.push(range);
      const fragments=[];
      for(let j=firstIndex;j<=lastIndex;j++){
        const item=nodes[j],start=Math.max(found,item.start),finish=Math.min(end,item.end);
        if(start>=finish)continue;
        const fragment=document.createRange();fragment.setStart(item.node,start-item.start);fragment.setEnd(item.node,finish-item.start);
        fragments.push(fragment);
      }
      fragmentsByMatch.push(fragments);
    }
  }

  const count = ranges.length;
  const index = count ? ((requestedIndex % count)+count)%count : 0;
  if (count) {
    noteFindLayer = document.createElement('div');
    noteFindLayer.setAttribute('aria-hidden','true');
    noteFindLayer.dataset.noteFind='paint';
    Object.assign(noteFindLayer.style,{position:'fixed',inset:'0',overflow:'hidden',pointerEvents:'none',zIndex:'1',userSelect:'none'});
    // Keep dark ink dark on a light page and light ink light on a dark page.
    noteFindLayer.style.mixBlendMode=document.documentElement.dataset.noteTheme==='dark'?'screen':'multiply';
    document.body.appendChild(noteFindLayer);
    noteFindFragments=fragmentsByMatch.flatMap((fragments,i)=>fragments.map(range=>({range,current:i===index})));
    noteFindGeometryDirty=true;
  }
  if (scroll && ranges[index]) {
    const rect = ranges[index].getBoundingClientRect(),root=document.scrollingElement;
    const target=root.scrollTop+rect.top-window.innerHeight/2;
    // Search navigation explicitly owns the new reading position, even if a
    // previous native viewport resize is still waiting for its final frame.
    if (typeof userMayScrollReading==='function') userMayScrollReading();
    root.scrollTop=Math.max(0,Math.min(target,root.scrollHeight-root.clientHeight));
    if (typeof rememberNoteReadingAnchor==='function') rememberNoteReadingAnchor();
  }
  if (count) paintNoteFindRanges();
  return {count,index};
};

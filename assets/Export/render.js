// Run only in an ephemeral, offline WebKit document. Replies are arguments, never script source.
const meta = document.createElement('meta')
meta.httpEquiv = 'Content-Security-Policy'
meta.content = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"
document.head.replaceChildren(meta)
const css = document.createElement('style')
css.textContent = `
* { box-sizing:border-box }
body { margin:0; color:#20242a; background:white; font:16px/1.65 -apple-system,BlinkMacSystemFont,sans-serif; overflow-wrap:anywhere }
main { max-width:800px; margin:auto; padding:36px 44px }
article + article { border-top:1px solid #d7dce1; margin-top:36px; padding-top:30px }
aside { background:#f0f4f8; padding:14px 20px; border-radius:14px; margin-bottom:24px }
header { color:#386491; font-size:13px; font-weight:600; margin-bottom:6px }
h1,h2,h3,h4,h5,h6 { line-height:1.35; margin:1.25em 0 .5em; break-after:avoid }
h1 {font-size:1.65em} h2 {font-size:1.4em} h3 {font-size:1.16em}
p,ul,ol,pre,blockquote,table { margin:.7em 0 }
section>:first-child,aside>:first-child { margin-top:0 }
section>:last-child,aside>:last-child { margin-bottom:0 }
li>ul,li>ol {margin:.2em 0}
ul,ol { padding-left:1.6em }
a { color:#145fa8; text-decoration:underline }
code { font: .88em/1.55 ui-monospace,Menlo,monospace; background:#eff2f5; border-radius:4px; padding:2px 4px }
pre { white-space:pre-wrap; overflow-wrap:anywhere; padding:16px; background:#f3f5f8; border-radius:10px; tab-size:4 }
pre code { background:none; padding:0 }
blockquote { padding-left:16px; border-left:3px solid #96b5d1; color:#45576a }
table { border-collapse:collapse; font-size:.93em; width:100% }
td,th { border:1px solid #d7dce1; padding:7px 10px; text-align:left }
th { background:#eef2f6 }
tr { break-inside:avoid }
hr { border:0; border-top:1px solid #d7dce1; margin:24px 0 }
@media(max-width:600px) { main { padding:20px } }
`
document.head.append(css)
const main = document.createElement('main')
if(kind!=='html') document.body.replaceChildren(main)
const escape = s => s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')
const renderer = new marked.Renderer()
renderer.html = ({text}) => escape(text)
renderer.image = ({text}) => escape('[' + (text || imageLabel) + ']')
renderer.checkbox = ({checked}) => checked ? '☑ ' : '☐ '
const allowed = new Set('P H1 H2 H3 H4 H5 H6 PRE CODE BLOCKQUOTE STRONG EM DEL UL OL LI TABLE THEAD TBODY TH TD TR A HR BR'.split(' '))
const template = document.createElement('template')
function append(parent,markdown) {
  template.innerHTML = marked.parse(markdown,{renderer,gfm:true})
  // Rebuild a small allowlist of static elements. Never attach the raw parse tree.
  function copy(node) {
    if (node.nodeType === 3) return document.createTextNode(node.data)
    if (!allowed.has(node.tagName) || node.namespaceURI !== 'http://www.w3.org/1999/xhtml')
      return document.createTextNode(node.textContent || '')
    let tag=node.tagName.toLowerCase()
    const href=node.getAttribute('href') || ''
    if (tag==='a' && !/^https?:\/\//i.test(href)) tag='span'
    const el=document.createElement(tag)
    if(tag==='a') el.setAttribute('href',href)
    if(tag==='ol' && node.hasAttribute('start')) el.start=node.start
    if((tag==='td'||tag==='th') && /^(left|right|center)$/.test(node.align)) el.style.textAlign=node.align
    for(const child of node.childNodes) el.append(copy(child))
    return el
  }
  for(const n of template.content.childNodes) parent.append(copy(n))
}
for (const [question,answer] of entries) {
  const article=document.createElement('article')
  main.append(article)
  if (question) {
    const aside=document.createElement('aside')
    const head=document.createElement('header')
    head.textContent=questionLabel
    aside.append(head)
    append(aside,question)
    article.append(aside)
    const label=document.createElement('header')
    label.textContent=replyLabel
    article.append(label)
  }
  const section=document.createElement('section')
  append(section,answer)
  article.append(section)
}
if (kind==='html') {
  const start=firstBatch?'<!doctype html>\n<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>TokenWink</title>'+meta.outerHTML+css.outerHTML+'</head><body><main>':''
  return start+main.innerHTML+(lastBatch?'</main></body></html>':'')
}
if (kind==='txt') {
  for (const a of main.querySelectorAll('a')) if(a.textContent!==a.getAttribute('href')) a.append(' ('+a.getAttribute('href')+')')
  for (const list of main.querySelectorAll('ol,ul')) {
    let index=list.start
    for(const li of list.children) (li.firstElementChild?.tagName==='P'?li.firstElementChild:li).prepend(list.tagName==='OL'?(index++)+'. ':'• ')
  }
  return Array.from(main.children, a=>a.innerText.trim()).join('\n\n────────\n\n')
}
// Fixed-width formats can't scroll sideways. Keep normal tables intact. For wide
// tables, repeat the row identifier and balance the other columns across groups.
const tables=Array.from(main.querySelectorAll('table'), table=>{
  const parent=table.parentElement, style=getComputedStyle(parent)
  const width=parent.clientWidth-parseFloat(style.paddingLeft)-parseFloat(style.paddingRight)
  return {table, width, count:table.rows[0]?.cells.length||0}
})
for(const {table,width,count} of tables) {
  const capacity=Math.max(2,Math.floor(width/56))
  if(count<=capacity) continue
  const step=Math.ceil((count-1)/Math.ceil((count-1)/(capacity-1)))
  const groups=document.createDocumentFragment()
  for(let start=1;start<count;start+=step) {
    const part=table.cloneNode(false)
    for(const section of table.children) {
      const target=section.cloneNode(false)
      for(const row of section.rows) {
        const line=target.insertRow()
        line.append(row.cells[0].cloneNode(true))
        for(let j=start;j<Math.min(start+step,count);j++) line.append(row.cells[j].cloneNode(true))
      }
      part.append(target)
    }
    groups.append(part)
  }
  table.replaceWith(groups)
}
// Check before building the page list. Never return a successfully clipped export.
if (main.scrollWidth>main.clientWidth) return 'tooWide'
const height=Math.ceil(main.getBoundingClientRect().height)
if (kind==='png' && height>250000) return [String(height)]
// Collect line fragments once. Keep the original UTF-16 ranges, even at soft wraps.
// Flags shared with PagePainter: bold, mono, italic, strike, label, list marker.
const lines=[], runs=[], boxes=[]
const walker=document.createTreeWalker(main,NodeFilter.SHOW_TEXT)
const range=document.createRange()
function run(x,y,w,h,t,size,flags,link) {
  if (!w || !h || !t.trim()) return
  runs.push({x,y,w,h,t,size,flags,link})
  lines.push([y,y+h])
}
while(walker.nextNode()) {
  const node=walker.currentNode, el=node.parentElement
  if (!node.data.trim()) continue
  const style=getComputedStyle(el), size=parseFloat(style.fontSize)
  const link=el.closest('a')?.href
  const code=el.closest('code,pre')
  const flags=(parseInt(style.fontWeight)>=600?1:0)|(code?2:0)|
    (el.closest('em')?4:0)|(el.closest('del')?8:0)|(el.closest('header')?16:0)
  function emit(from,to,rect) {
    let text=node.data.slice(from,to)
    if (style.whiteSpace==='normal') text=text.replace(/[\t\n\r ]+/g,' ')
    else text=text.replace(/[\r\n]/g,'').replace(/\t/g,'    ')
    run(rect.left,rect.top,rect.width,rect.height,text,size,flags,link)
  }
  range.selectNodeContents(node)
  const rects=range.getClientRects()
  if (!rects.length) continue
  if (rects.length===1) { emit(0,node.length,rects[0]); continue }
  // Search within one visual line at a time. Never measure the entire tail repeatedly.
  let from=0
  while(from<node.length) {
    const topAt=i=>{
      range.setStart(node,i); range.setEnd(node,i+1)
      return range.getBoundingClientRect().top
    }
    const top=topAt(from)
    let lo=from, hi=Math.min(node.length,from+64)
    while(hi<node.length && topAt(hi)===top) {
      lo=hi
      hi=Math.min(node.length,from+(hi-from)*2)
    }
    while(lo+1<hi) {
      const mid=(hi+lo)>>1
      if(topAt(mid)===top) lo=mid
      else hi=mid
    }
    range.setStart(node,from); range.setEnd(node,hi)
    emit(from,hi,range.getBoundingClientRect())
    from=hi
  }
}
const indices=new Map()
for(const el of main.querySelectorAll('article+article,aside,blockquote,pre,td,th,hr,code,li')) {
  const tag=el.localName
  if(tag==='code' && el.closest('pre')) continue
  if(tag==='li') {
    const list=el.parentElement, rect=el.getBoundingClientRect()
    const index=indices.get(list)??list.start
    if(list.localName==='ol') indices.set(list,index+1)
    const label=list.localName==='ol'?index+'.':'•'
    const first=el.firstElementChild
    const y=first && first.localName==='p'?first.getBoundingClientRect().top:rect.top
    run(rect.left-37,y+3,30,20,label,16,32)
  } else {
    for(const r of el.getClientRects()) {
      boxes.push({x:r.left,y:r.top,w:r.width,h:tag==='article'||tag==='hr'?1:r.height,tag})
    }
  }
}
for(const r of main.querySelectorAll('tr,h1,h2,h3,h4,h5,h6,header')) {
  const box=r.getBoundingClientRect()
  if(box.height<850) lines.push([Math.floor(box.top),Math.floor(box.bottom)+(r.tagName==='TR'?0:30)])
}
lines.sort((a,b)=>a[0]-b[0])
const ends=[]
let y=0, pos=0
while(height-y>1040) {
  let end=y+1040
  while(pos<lines.length && lines[pos][1]<=y) pos++
  // A row or heading can move the break back into a previously visited line.
  let previous
  do {
    previous=end
    for(let i=pos;i<lines.length && lines[i][0]<end;i++) {
      if(lines[i][1]>end && lines[i][0]>y+100) end=Math.floor(lines[i][0])
    }
  } while(end<previous)
  ends.push(end)
  y=end
}
ends.push(height)
// Transfer compact page-sized strings rather than bridging every glyph through WebKit.
const pages=ends.map((end,i)=>({height:end-(ends[i-1]||0),runs:[],boxes:[]}))
function pageAt(y) {
  let l=0,r=ends.length-1
  while(l<r) {
    const mid=(l+r)>>1
    if(ends[mid]<=y) l=mid+1
    else r=mid
  }
  return l
}
for(const item of runs) {
  const i=pageAt(item.y+item.h/2)
  item.y-=ends[i-1]||0
  pages[i].runs.push(item)
}
for(const box of boxes) {
  for(let i=pageAt(box.y);i<ends.length && (ends[i-1]||0)<box.y+box.h;i++)
    pages[i].boxes.push({...box,y:box.y-(ends[i-1]||0)})
}
// Bottom padding can spill onto a final sheet. PNG must retain the full height.
const output=kind==='pdf'?pages.filter(page=>page.runs.length):pages
return [...output.map(page=>JSON.stringify(page)),String(height)]

/** Same workload as embedded/test/fixtures/memory-page.cjs (400 rows ≈ 2000 DOM nodes, 1 Hz tick). */
export const MESSAGES = 400;

export function buildBenchHtml() {
  const rows = [];
  for (let i = 0; i < MESSAGES; i++) {
    const own = i % 3 === 0;
    rows.push(
      `<div class="row${own ? ' own' : ''}" id="r${i}"><span class="av">${String.fromCharCode(65 + (i % 26))}</span>` +
        `<b class="nm">${own ? 'Me' : 'Agent ' + (i % 7)}</b><i class="tm">10:${String(i % 60).padStart(2, '0')}</i>` +
        `<p class="tx">Synthetic message ${i}: lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor ${(i * 7919) % 1000}.</p></div>`
    );
  }
  return `<!doctype html><html><head><meta charset="utf-8"><title>Synthetic memory page</title><style>
body{font:13px system-ui;margin:0}#list{height:100vh;overflow:auto}.row{display:grid;grid-template-columns:32px 1fr auto;gap:2px 8px;padding:6px 10px;border-bottom:1px solid #eee}
.row.own{background:#eef4ff}.av{grid-row:1/3;width:28px;height:28px;border-radius:50%;background:#9ab;color:#fff;text-align:center;line-height:28px}
.nm{font-weight:600}.tm{color:#888}.tx{grid-column:2/4;margin:0}</style></head><body><div id="list">${rows.join('')}</div><script>
const account=new URLSearchParams(location.search).get('account')||'0';
localStorage.setItem('bench-account',account);
document.cookie='bench_account='+encodeURIComponent(account)+';path=/';
let tick=0,bg=0;setInterval(()=>{tick++;window.__benchReady.tick=tick;const n=document.getElementById('r'+(tick%${MESSAGES})).querySelector('.tx');n.textContent='Synthetic message updated at tick '+tick+' ('+new Date().toISOString()+')'},1000);
const es=new EventSource('/bench/stream?account='+encodeURIComponent(account));es.onmessage=()=>{bg++;window.__benchReady.bg=bg};
document.addEventListener('visibilitychange',()=>{window.__benchVisibility=document.visibilityState;window.__benchReady.visibility=document.visibilityState});
window.__benchReady={account,tick:0,bg:0,visibility:document.visibilityState};
</script></body></html>`;
}
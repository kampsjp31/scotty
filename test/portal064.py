from pathlib import Path
from playwright.sync_api import sync_playwright
import re
html=Path('director/director/index.html').read_text()
html=re.sub(r'^import .*?;$','',html,flags=re.M)
html=html.replace('const db=createClient','const createClient=()=>({}),reviewInbox=()=>()=>{};const db=createClient')
html=html[:html.rindex('run(async()=>{const u=new URL')]+"""
$('workspace').hidden=false;$('login').hidden=true;$('liveSection').hidden=false;
liveCatalog=Array.from({length:120},(_,i)=>({song_id:String(i),title:'Piece '+i,category:'Test',instrument:'Horn',id:String(i)}));
liveState={active:true,title:'Piece 1',song_id:'1',next_song_id:'2',next_title:'Piece 2',performance_name:'Rehearsal',upcoming:[]};
renderLiveState();$('reader').hidden=false;
let writes=0;
setQueue=async order=>{writes++;liveState.next_song_id=order[0].song_id;renderLiveState()};
window.qa=async()=>{
 await queueLive(liveCatalog[2]);if(writes)throw Error('repeat');
 await queueLive(liveCatalog[3]);await queueLive(liveCatalog[3]);
 if(writes!==1||liveState.song_id!=='1')throw Error('queue');
 liveState.active=false;renderLiveState();
 if(!$('launchNext').disabled||!$('clearNext').disabled)throw Error('idle');
};
</script>"""
with sync_playwright() as pw:
 browser=pw.chromium.launch(args=['--no-sandbox'])
 for w,h in [(360,800),(844,390),(768,1024),(1366,768),(1920,1080)]:
  page=browser.new_page(viewport={'width':w,'height':h})
  page.on("pageerror",lambda e:print(str(e)))
  page.route('https://fixture.invalid/**',lambda route:route.fulfill(content_type='text/html',body=html))
  page.goto('https://fixture.invalid/')
  page.wait_for_function('!!window.qa',timeout=3000)
  assert page.locator('#liveSongs button').count()==120
  page.evaluate("document.querySelector('#catalog').open=true")
  box=lambda:page.eval_on_selector('#reader','e=>[e.offsetTop,e.offsetLeft,e.offsetWidth,e.offsetHeight]')
  b=box()
  page.fill('#liveSearch','Piece 119')
  assert page.locator('#liveSongs button').count()==1
  assert box()==b and b[2]>0 and page.evaluate('document.activeElement.id')=='liveSearch'
  assert page.evaluate('document.documentElement.scrollWidth')<=w,(w,page.evaluate('document.documentElement.scrollWidth'))
  page.evaluate('qa()')
  print(w,h,b,'pass')
  page.close()
 browser.close()

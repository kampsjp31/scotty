import {test} from 'node:test';
import assert from 'node:assert/strict';
import {PageTurnQueue,isNewerState,pagesToPrepare} from './live-sync.mjs';
test('prepares no more than four valid pages',()=>{
 assert.deepEqual(pagesToPrepare(4,8),[4,5,3,6]);
 assert.deepEqual(pagesToPrepare(1,1),[1]);
 assert.deepEqual(pagesToPrepare(8,8),[8,7]);
});
test('rapid page taps coalesce without depending on PDF rendering',async()=>{
 let desired=2,confirmed=1,resolve,first=true;const writes=[];
 const q=new PageTurnQueue({valid:()=>true,desired:()=>desired,confirmed:()=>confirmed,
  send:(n,p)=>{writes.push([n,p]);if(first){first=false;return new Promise(r=>resolve=r);}return Promise.resolve({shared_page:n});},
  accept:r=>confirmed=r.shared_page,failed:e=>assert.fail(e)});
 const pending=q.flush();
 desired=3;void q.flush();desired=4;void q.flush();resolve({shared_page:2});await pending;
 assert.deepEqual(writes,[[2,1],[4,2]]);assert.equal(confirmed,4);
});
test('late result after changing score is ignored',async()=>{
 let valid=true,resolve,accepted=false;
 const q=new PageTurnQueue({valid:()=>valid,desired:()=>2,confirmed:()=>1,send:()=>new Promise(r=>resolve=r),accept:()=>accepted=true,failed:e=>assert.fail(e)});
 const pending=q.flush();valid=false;resolve({shared_page:2});await pending;assert.equal(accepted,false);
});
test('failed conditional write reports failure and stops',async()=>{
 let failed=false;
 const q=new PageTurnQueue({valid:()=>true,desired:()=>2,confirmed:()=>1,send:async()=>null,accept:()=>assert.fail(),failed:()=>failed=true});
 await q.flush();assert.equal(failed,true);assert.equal(q.running,false);
});
test('stale revisions cannot move score backwards',()=>{
 assert.equal(isNewerState({sync_version:5},{sync_version:6}),false);
 assert.equal(isNewerState({sync_version:7},{sync_version:6}),true);
});

import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';

test('director opens a cached score and draws shared turns in both directions',async()=>{
 const html=readFileSync(new URL('./director/index.html',import.meta.url),'utf8');
 const source=(start,end)=>html.slice(html.indexOf(start),html.indexOf(end,html.indexOf(start)));
 const drawn=[],sent=[],elements={};
 const $=id=>elements[id]??={removeAttribute(){},getContext:()=>({drawImage:canvas=>drawn.push(canvas.page)})};
 const part={id:'all',instrument:'All',song_id:'song'};
 const doc={numPages:2,destroy(){}};
 const cache=new Map([1,2].map(page=>[page,Promise.resolve({page})]));
 const context={$,Blob,URL,pagesToPrepare,PageTurnQueue,liveCatalog:[part],liveEnsemble:'e',user:{id:'u'},
  prepared:{key:'all',work:Promise.resolve({blob:new Blob(),doc,cache})},scoreKey:p=>p.id,
  liveState:{active:true,song_id:'song',shared_page:1,command_id:'c'},busy:false,canCall:()=>true,
  val:id=>id==='ensemble'?'e':'all',previewCue:n=>sent.push(n),check:x=>x,
  db:{from:()=>({update(row){this.row=row;return this;},eq(){return this;},select(){return this;},
   async maybeSingle(){return {...context.liveState,...this.row};}})},
  previewEpoch:0,drawEpoch:0,previewUrl:null,pdfDoc:null,pdfPage:1,pageQueue:null,pdfCache:new Map()};
 runInNewContext(source('function cachedPage(','function clearLive(')+source('async function previewLive(','async function writeLive('),context);
 await context.previewLive();
 assert.doesNotMatch($('livePreviewStatus').textContent,/could not load/i);
 assert.equal($('pageIndicator').textContent,'Page 1 / 2');
 for(const delta of [1,1,-1,-1]){
  context.turnPage(delta);
  await new Promise(resolve=>setImmediate(resolve));
 }
 assert.deepEqual(drawn,[1,2,1]);
 assert.deepEqual(sent,[2,1]);
 assert.equal(context.liveState.shared_page,1);
 context.resetPreview();
 await context.drawPage(1);
 assert.deepEqual(drawn,[1,2,1]);
});

test('one performance action follows live status even while waiting for music',async()=>{
 const html=readFileSync(new URL('./director/index.html',import.meta.url),'utf8');
 const elements={},$=id=>elements[id]??={};
 const writes=[];
 const ctx={$,liveState:null,confirm:()=>false,msg:()=>{},writeLive:async active=>writes.push(active),bind:(id,fn)=>$(id).click=fn};
 runInNewContext(html.slice(html.indexOf('function renderPageStatus()'),html.indexOf('const samePiece'))+
   html.slice(html.indexOf("bind('liveStart'"),html.indexOf("bind('livePreviewButton'")),ctx);
 assert.ok(!html.includes('id="liveStop"'));
 ctx.renderPageStatus();
 assert.equal($('liveStart').textContent,'Start Performance');
 await $('liveStart').click();
 ctx.liveState={active:true,performance_name:'Concert'};
 ctx.renderPageStatus();
 assert.equal($('liveStatus').hidden,false);
 assert.equal($('liveStart').textContent,'End Performance');
 assert.equal($('liveNameField').hidden,true);
 assert.equal($('liveTune').textContent,'Waiting for a piece');
 await $('liveStart').click();
 assert.deepEqual(writes,[true]);
 Object.assign(ctx.liveState,{title:'Track Burn',shared_page:13});
 ctx.renderPageStatus();
 assert.match($('liveDetail').textContent,/Page 13/);
 ctx.confirm=()=>true;
 await $('liveStart').click();
 assert.deepEqual(writes,[true,false]);
 ctx.liveState.active=false;
 ctx.renderPageStatus();
 assert.equal($('liveStart').textContent,'Start Performance');
 assert.equal($('liveStatus').hidden,true);
 assert.equal($('liveNameField').hidden,false);
});

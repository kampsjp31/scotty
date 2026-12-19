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

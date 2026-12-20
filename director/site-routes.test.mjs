import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync, existsSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
const root = new URL('./', import.meta.url);
const read = p => readFileSync(new URL(p,root),'utf8');
const landing=read('index.html');
const router=landing.match(/<script>([\s\S]*?)<\/script>/)[1];
function redirect(href) {
  let result;
  runInNewContext(router,{URL,URLSearchParams,location:{href,replace:value=>result=value}});
  return result;
}
test('home is a landing page, with all four destinations present',()=>{
  for(const path of ['director/','download/','help/','feedback/']){
    assert.ok(landing.includes('href="'+path+'"'));
    assert.ok(existsSync(new URL(path+'index.html',root)));
  }
  assert.equal(redirect('https://scottyup.com/'),undefined);
  assert.equal(redirect('https://scottyup.com/?utm_source=test#help'),undefined);
});
test('previously allowed auth callback routes go to the portal intact',()=>{
  for(const base of ['https://scottyup.com/','https://scottyup.com/index.html','https://www.scottyup.com/','https://beamschoice.com/scotty/']){
    for(const suffix of ['?code=test-code','?error=access_denied&error_description=test','#access_token=example&refresh_token=example','#error=access_denied']){
      const origin=new URL(base);
      const target=new URL(redirect(base+suffix));
      assert.equal(target.origin,origin.origin);
      assert.equal(target.pathname,new URL('director/',origin).pathname);
      assert.equal(target.search+target.hash,suffix);
    }
  }
});
test('portal retains same-origin callback and sibling links',()=>{
  const portal=read('director/index.html');
  assert.ok(portal.includes("redirectTo:new URL('../',document.baseURI).href"));
  assert.ok(portal.includes("emailRedirectTo:new URL('../',document.baseURI).href"));
  assert.ok(portal.includes("new URL('../download/',document.baseURI).href"));
  assert.ok(portal.includes("from '../import-parser.mjs'"));
  assert.ok(existsSync(new URL('import-parser.mjs',root)));
  assert.ok(portal.includes('href="../"'));
  assert.ok(portal.includes('href="../help/"'));
});

test('feedback is available to testers and the inbox is inside administration',()=>{
 for(const path of ['help/','download/','director/'])assert.match(read(path+'index.html'),/href="\.\.\/feedback\/"/);
 const page=read('feedback/index.html');
 assert.match(page,/Send Beta Feedback/);
 assert.match(page,/Unknown/);
 assert.match(read('director/index.html'),/id="directorAdmin" hidden>.*id="feedbackInbox"/);
});

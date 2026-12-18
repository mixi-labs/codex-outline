// Run with Node.js, playwright-core and a local Chrome installation.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)('playwright-core');
const html = readFileSync(new URL('../plugins/codex-outline/panel.html', import.meta.url), 'utf8');
const browser = await chromium.launch({channel: 'chrome', headless: true});
const errors = [];
try {
  const page = await browser.newPage({locale: 'de-DE'});
  page.on('pageerror', error => errors.push(error.message));
  await page.setContent('<iframe width="280" height="310"></iframe>');
  await page.evaluate(() => {
    const frame = document.querySelector('iframe');
    window.host = {context: {}, meta: {}, outline: {status: 'noHeadings', items: []}};
    window.change = params => frame.contentWindow.postMessage({
      jsonrpc:'2.0', method:'ui/notifications/host-context-changed', params
    }, '*');
    addEventListener('message', ({data, source}) => {
      if (source !== frame.contentWindow || data.id == null) return;
      if (data.method == null) {
        host.reply = data;
        return;
      }
      const init = data.method === 'ui/initialize';
      if (init) host.starts = (host.starts || 0) + 1;
      if (!init) {
        host.lastCall = data.params;
        host.reads = (host.reads || 0) + 1;
        if (host.hold) { host.held = data.id; return; }
      }
      const result = init ? {hostContext:host.context} : {_meta:{...host.meta, outline:host.outline}};
      const payload = host.fail ? {error:{code:-1, message:'Internal failure'}} : {result};
      source.postMessage({jsonrpc:'2.0', id:data.id, ...payload}, '*');
    });
  });
  async function open(locale, service, system, expected) {
    const src = html.replace('<html lang="en" data-system-language="en">',
      '<html lang="' + service + '" data-system-language="' + system + '">');
    await page.evaluate(({locale,src}) => {
      host.context = {locale};
      document.querySelector('iframe').srcdoc = src;
    }, {locale,src});
    const panel = page.frames()[1];
    await panel.waitForFunction(() => document.querySelector('#status')?.textContent.includes('标题') ||
      document.querySelector('#status')?.textContent.includes('headings'));
    assert.equal(await panel.locator('html').getAttribute('lang'), expected);
    return panel;
  }
  // Simulate a restored thread whose AX nodes appear after the panel opens.
  await page.evaluate(src => {
    host.outline = {revision:'loading', status:'detecting', items:[]};
    document.querySelector('iframe').srcdoc = src;
  }, html);
  const restored = page.frames()[1];
  await restored.locator('#status').filter({hasText:'Waiting for the current answer'}).waitFor();
  await page.evaluate(() => {
    host.outline = {revision:'ready', selected:'b', items:[
      {id:'a', title:'1.1', depth:1}, {id:'b', title:'1.2', depth:1}
    ]};
  });
  await restored.locator('[aria-current]').waitFor({timeout:3000});
  assert.equal(await restored.locator('[aria-current]').textContent(), '1.2');
  assert.equal(await page.evaluate(() => host.lastCall.name), 'read_outline');
  await page.evaluate(() => { host.outline = {status:'noHeadings', items:[]}; });
  await open('en-GB', 'zh', 'zh', 'en');
  await open('fr-FR', 'en', 'zh', 'zh-CN');
  await open(undefined, 'zh', 'en', 'zh-CN');
  await open(undefined, 'en', 'en', 'en');
  await open('ja', 'en', 'fr', 'en');
  const panel = await open('ZH_hant_TW', 'en', 'en', 'zh-CN');
  // Drive reads explicitly so a timer can't clear a transient jump error mid-assertion.
  await panel.evaluate(() => clearInterval(pollTimer));
  const status = panel.locator('#status');
  const toggle = panel.locator('#toggle');
  const fold = panel.locator('#fold');
  const visibleRows = panel.locator('nav button[data-id]:visible');
  const arrow = id => panel.locator(`nav div:has([data-id="${id}"]) .branch`);
  async function update(outline, meta = {}) {
    await page.evaluate(({outline,meta}) => Object.assign(host,{outline,meta}),{outline,meta});
    await panel.evaluate(() => refresh());
  }
  async function change(locale, lang) {
    await page.evaluate(locale => change({locale}),locale);
    await panel.waitForFunction(lang => document.documentElement.lang === lang, lang);
  }
  assert.equal(await status.textContent(), '这次回答没有标题。');
  assert.equal(await fold.isVisible(),false);
  await change('en-US','en');
  assert.equal(await status.textContent(), 'This answer has no headings.');
  await update({items:[], status:'inactive'});
  assert.match(await status.textContent(), /front/);
  await change('zh-CN','zh-CN');
  assert.match(await status.textContent(), /前台/);
  await change('en-US','en');
  await update({items:[], status:'permission'});
  assert.match(await status.textContent(), /Accessibility/);
  await change('zh-CN','zh-CN');
  assert.match(await status.textContent(), /辅助功能/);
  await page.evaluate(() => change({theme:'dark'}));
  await update({changed:false},{language:'en',systemLanguage:'en'});
  assert.equal(await panel.title(), '当前回答大纲');
  const outline = {
    question:'订单导出 · Export orders '.repeat(8).trim(), selected:'2', revision:'r1', turn:'a',
    items:Array.from({length:30}, (_,i) => ({id:String(i), title:'订单 / Orders '+i, depth:i%3}))
  };
  await update(outline);
  await toggle.click();
  assert.equal(await fold.getAttribute('aria-label'),'全部折叠');
  // The first click focuses the iframe, which can trigger its own read.
  await panel.waitForFunction(() => !busy);
  const nextRequest = await panel.evaluate(() => nextId);
  assert.equal(await arrow('2').count(),0);
  assert.equal(await arrow('1').getAttribute('aria-label'),'折叠订单 / Orders 1');
  await arrow('1').click();
  assert.equal(await visibleRows.count(),29);
  assert.equal(await panel.locator('[aria-current]').getAttribute('data-id'),'1');
  await arrow('0').click();
  assert.equal(await visibleRows.count(),28);
  assert.equal(await panel.locator('[aria-current]').getAttribute('data-id'),'0');
  await arrow('0').press('Enter');
  assert.equal(await visibleRows.count(),29);
  assert.equal(await arrow('1').getAttribute('aria-expanded'),'false');
  await arrow('1').press('Space');
  assert.equal(await visibleRows.count(),30);
  assert.equal(await panel.locator('[aria-current]').getAttribute('data-id'),'2');
  await fold.click();
  assert.equal(await visibleRows.count(),10);
  assert.equal(await panel.locator('[aria-current]').getAttribute('data-id'),'0');
  assert.equal(await toggle.getAttribute('aria-expanded'),'true');
  assert.equal(await fold.getAttribute('aria-expanded'),'false');
  await change('en','en');
  assert.equal(await fold.getAttribute('title'),'Expand all');
  assert.equal(await arrow('0').getAttribute('aria-label'),'Expand 订单 / Orders 0');
  await arrow('0').click();
  assert.equal(await visibleRows.count(),12);
  assert.equal(await fold.getAttribute('title'),'Collapse all');
  await arrow('0').click();
  assert.equal(await fold.getAttribute('title'),'Expand all');
  await fold.press('Enter');
  assert.equal(await visibleRows.count(),30);
  assert.equal(await panel.locator('[aria-current]').getAttribute('data-id'),'2');
  assert.equal(await panel.evaluate(() => nextId),nextRequest);
  await fold.click();
  await update({...outline,selected:'30',items:[...outline.items,{id:'30',title:'Added',depth:2}]});
  assert.equal(await visibleRows.count(),10);
  assert.equal(await panel.locator('[aria-current]').getAttribute('data-id'),'27');
  await update({status:'detecting',items:[]});
  await update(outline);
  assert.equal(await visibleRows.count(),10);
  await page.evaluate(() => {host.outline = {changed:false};});
  await visibleRows.first().click();
  await page.waitForFunction(() => host.lastCall?.name === 'jump_to_heading');
  assert.deepEqual(await page.evaluate(() => host.lastCall.arguments),{id:'0'});
  await panel.waitForFunction(() => !jumping);
  assert.equal(await arrow('0').getAttribute('aria-expanded'),'false');
  // Fold one of two identically named sections, then replace the AX jump IDs.
  const repeated = {...outline,turn:'repeated',items:outline.items.slice(0,6).map(item => ({...item,title:'Summary'}))};
  await update(repeated);
  await arrow('4').click();
  await update({...repeated,selected:'6',items:[...repeated.items,{id:'6',title:'Added',depth:2}]});
  assert.equal(await visibleRows.count(),5);
  assert.equal(await panel.locator('[aria-current]').getAttribute('data-id'),'4');
  await update({status:'detecting',items:[]});
  await update({...repeated,selected:'new5',items:repeated.items.map(item => ({...item,id:'new'+item.id}))});
  assert.deepEqual(await visibleRows.evaluateAll(rows => rows.map(row => row.dataset.id)),['new0','new1','new2','new3','new4']);
  assert.equal(await panel.locator('[aria-current]').getAttribute('data-id'),'new4');
  await page.evaluate(() => {host.outline = {changed:false};});
  await panel.locator('[data-id="new4"]').click();
  await panel.waitForFunction(() => !jumping);
  assert.deepEqual(await page.evaluate(() => host.lastCall.arguments),{id:'new4'});
  assert.equal(await arrow('new4').getAttribute('aria-expanded'),'false');
  await update({...repeated,items:repeated.items.slice(0,5)});
  assert.equal(await arrow('4').count(),0);
  await update({...outline,turn:'another'});
  assert.equal(await visibleRows.count(),30);
  await update({...outline,question:'',items:outline.items.slice(0,1)});
  assert.equal(await fold.isVisible(),false);
  await update({...outline,question:''});
  assert.equal(await fold.isVisible(),true);
  await update(outline);
  await toggle.click();
  await panel.locator('nav').evaluate(el => el.scrollTop = 175);
  // A background response must leave the expanded question and scroll offset intact.
  await update({changed:false});
  await change('en','en');
  assert.equal(await panel.title(),'Outline');
  assert.equal(await toggle.getAttribute('aria-label'),'Collapse question');
  assert.equal(await panel.locator('nav').getAttribute('aria-label'),'Headings in the current answer');
  assert.equal(await panel.locator('#question').textContent(),outline.question);
  assert.equal(await panel.locator('[aria-current]').textContent(),'订单 / Orders 2');
  assert.equal(await panel.locator('nav').evaluate(el => el.scrollTop),175);
  // Reactivation can yield a temporary empty snapshot before AX is ready.
  const detecting = {status:'detecting',items:[],revision:'reset'};
  await update(detecting);
  assert.equal(await panel.locator('nav button').count(),0);
  await update({...outline,revision:'r2'});
  assert.equal(await toggle.getAttribute('aria-expanded'),'true');
  assert.equal(await panel.locator('nav').evaluate(el => el.scrollTop),175);
  // Same text, different turn. Never restore the previous turn's position.
  await update(detecting);
  await update({...outline,revision:'r3',turn:'b'});
  assert.equal(await toggle.getAttribute('aria-expanded'),'false');
  assert.equal(await panel.locator('nav').evaluate(el => el.scrollTop),0);
  await page.evaluate(() => {host.outline = {changed:false,status:'staleHeading'};});
  await panel.locator('button[data-id="8"]').click();
  await page.waitForFunction(() => host.lastCall?.name === 'jump_to_heading');
  assert.deepEqual(await page.evaluate(() => host.lastCall.arguments),{id:'8'});
  await status.filter({hasText:'no longer'}).waitFor({timeout:2000});
  assert.equal(await visibleRows.count(),30);
  await update({changed:false});
  assert.equal(await page.evaluate(() => host.lastCall.arguments.knownRevision),'r3');
  assert.equal(await status.isHidden(),true);
  await page.evaluate(() => { host.fail=true; });
  await panel.locator('button[data-id="8"]').click();
  await status.filter({hasText:'Could not jump'}).waitFor({timeout:2000});
  assert.equal(await visibleRows.count(),30);
  await page.evaluate(() => { host.fail=false; });
  await update({changed:false});
  assert.equal(await page.evaluate(() => host.lastCall.arguments.knownRevision),'r3');
  assert.equal(await status.isHidden(),true);
  await page.evaluate(() => { host.fail=true; });
  await panel.evaluate(() => refresh());
  assert.match(await status.textContent(),/Could not read/);
  await change('zh','zh-CN');
  assert.match(await status.textContent(),/读取失败/);
  // A failed handshake can recover on activation, without parallel initializations.
  await page.evaluate(src => {
    host.starts = host.reads = 0;
    host.outline = {revision:'fresh',selected:'a',items:[{id:'a',title:'Recovered',depth:0}]};
    document.querySelector('iframe').srcdoc = src;
  },html);
  const retry = page.frames()[1];
  await retry.locator('#status').filter({hasText:'Could not connect'}).waitFor({timeout:3000});
  await page.evaluate(() => { host.fail=false; });
  await retry.evaluate(() => {
    window.dispatchEvent(new Event('focus'));
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await retry.locator('[aria-current]').waitFor({timeout:3000});
  assert.equal(await page.evaluate(() => host.starts),2);
  assert.equal(await page.evaluate(() => host.reads),1);

  // Dispose during a read. A host request can share an ID with our outgoing call.
  await page.evaluate(() => { host.hold = true; });
  await retry.evaluate(() => window.dispatchEvent(new Event('focus')));
  await page.waitForFunction(() => host.held != null);
  const id = await page.evaluate(() => {
    document.querySelector('iframe').contentWindow.postMessage({
      jsonrpc:'2.0', id:host.held, method:'ui/resource-teardown', params:{}
    }, '*');
    return host.held;
  });
  await page.waitForFunction(() => host.reply != null, null, {timeout:2000});
  assert.deepEqual(await page.evaluate(() => host.reply),{jsonrpc:'2.0',id,result:{}});
  await page.evaluate(() => document.querySelector('iframe').contentWindow.postMessage({
    jsonrpc:'2.0',id:host.held,result:{_meta:{outline:{items:[]}}}
  }, '*'));
  await retry.evaluate(() => window.dispatchEvent(new Event('focus')));
  await page.waitForTimeout(1100);
  assert.equal(await page.evaluate(() => host.reads),2);
  assert.equal(await retry.locator('[aria-current]').textContent(),'Recovered');
  assert.deepEqual(errors,[]);
  console.log('Panel locale, nested and global folding, errors, reading position, jumps, activation and teardown OK');
} finally {
  await browser.close();
}

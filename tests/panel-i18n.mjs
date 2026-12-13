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
      const init = data.method === 'ui/initialize';
      if (!init) host.lastCall = data.params;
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
  await open('en-GB', 'zh', 'zh', 'en');
  await open('fr-FR', 'en', 'zh', 'zh-CN');
  await open(undefined, 'zh', 'en', 'zh-CN');
  await open(undefined, 'en', 'en', 'en');
  await open('ja', 'en', 'fr', 'en');
  const panel = await open('ZH_hant_TW', 'en', 'en', 'zh-CN');
  const status = panel.locator('#status');
  const toggle = panel.locator('#toggle');
  async function update(outline, meta = {}) {
    await page.evaluate(({outline,meta}) => Object.assign(host,{outline,meta}),{outline,meta});
    await panel.evaluate(() => refresh());
  }
  async function change(locale, lang) {
    await page.evaluate(locale => change({locale}),locale);
    await panel.waitForFunction(lang => document.documentElement.lang === lang, lang);
  }
  assert.equal(await status.textContent(), '这次回答没有标题。');
  await change('en-US','en');
  assert.equal(await status.textContent(), 'This answer has no headings.');
  await update({items:[], status:'permission'});
  assert.match(await status.textContent(), /Accessibility/);
  await change('zh-CN','zh-CN');
  assert.match(await status.textContent(), /辅助功能/);
  await page.evaluate(() => change({theme:'dark'}));
  await update({changed:false},{language:'en',systemLanguage:'en'});
  assert.equal(await panel.title(), '当前回答大纲');
  const outline = {
    question:'订单导出 · Export orders '.repeat(8).trim(), selected:'2', revision:'r1',
    items:Array.from({length:30}, (_,i) => ({id:String(i), title:'订单 / Orders '+i, depth:i%3}))
  };
  await update(outline);
  await toggle.click();
  await panel.locator('nav').evaluate(el => el.scrollTop = 175);
  await change('en','en');
  assert.equal(await panel.title(),'Outline');
  assert.equal(await toggle.getAttribute('aria-label'),'Collapse question');
  assert.equal(await panel.locator('nav').getAttribute('aria-label'),'Headings in the current answer');
  assert.equal(await panel.locator('#question').textContent(),outline.question);
  assert.equal(await panel.locator('[aria-current]').textContent(),'订单 / Orders 2');
  assert.equal(await panel.locator('nav').evaluate(el => el.scrollTop),175);
  await panel.locator('button[data-id="8"]').click();
  await page.waitForFunction(() => host.lastCall?.name === 'jump_to_heading');
  assert.deepEqual(await page.evaluate(() => host.lastCall.arguments),{id:'8'});
  await page.evaluate(() => { host.fail=true; });
  await panel.evaluate(() => refresh());
  assert.match(await status.textContent(),/Could not read/);
  await change('zh','zh-CN');
  assert.match(await status.textContent(),/读取失败/);
  assert.deepEqual(errors,[]);
  console.log('Panel locale priority, changes, errors, reading position and jumps OK');
} finally {
  await browser.close();
}

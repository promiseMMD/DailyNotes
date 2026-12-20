// Run from the repository root with an existing Playwright and Chromium:
// node --test tool/tests/lan_simple.test.cjs
// All HTTP and WebSocket traffic is synthetic. No phone or server is required.
const {test, before, after} = require('node:test')
const {chromium} = require('playwright')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const source = fs.readFileSync('mobile/lib/app/home/mod_lan_service.dart', 'utf8')
const assets={}
for(const [path,name,type] of [['/','page','text/html'],['/app.js','script','application/javascript'],['/style.css','css','text/css']]){
  const body=source.match(new RegExp("const _"+name+" = r?'''([\\s\\S]*?)''';"))[1]
  assets[path]={contentType:type+'; charset=utf-8',body}
}

let browser
before(async () => {
  browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium',
    // Retain Chromium's normal history cache for actual back/forward navigation.
    ignoreDefaultArgs: ['--disable-back-forward-cache'],
  })
})
after(async () => { await browser?.close() })

async function fixture(t, {diaries = [], handle, onSocket = () => {}, session} = {}) {
  const page = await browser.newPage()
  const errors = []
  t.after(async () => {
    await page.close()
    assert.deepEqual(errors, [])
  })
  page.setDefaultTimeout(4000)
  page.on('pageerror', e => errors.push(e.message))
  await page.routeWebSocket('**/*', onSocket)
  await page.route('**/*', async route => {
    const req = route.request()
    const {origin, pathname: path} = new URL(req.url())
    if (origin === 'http://fixture.invalid') {
      if (req.method() === 'GET') {
        if (assets[path]) return route.fulfill({...assets[path], headers:{'cache-control':'no-store, max-age=0'}})
        if (path === '/api/session') {
          return route.fulfill({json: session ? await session() : {authorized:true, csrf:'fixture'}})
        }
        if (path === '/api/diaries') {
          if (typeof diaries === 'function') return diaries(route)
          return route.fulfill({json:{items:diaries}})
        }
      }
      if (handle && await handle(route, req, path)) return
    }
    errors.push(req.method() + ' ' + path)
    await route.abort()
  })
  await page.goto('http://fixture.invalid/')
  return page
}

test('revocation clears visible previews before session lookup and ignores a late refresh', async t => {
  const topic = title => ({title, months:[{month:'2026-12', days:1, count:1,
    preview:[{time:'2026-12-01T00:00:00', text:title+' preview'}]}]})
  let socket, refresh, pending = false, checks = 0
  const gate = new Promise(resolve => { refresh = resolve })
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    session: () => ++checks === 1 ? {authorized:true, csrf:'fixture'} : gate.then(() => ({authorized:false})),
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      if (pending) await gate
      await route.fulfill({json:{topics:[topic(pending ? 'Late' : 'Alpha')]}})
      return true
    },
  })
  const months = page.locator('[data-view=months]')
  await months.click()
  await page.getByText('Alpha preview').waitFor()
  pending = true
  const started = page.waitForRequest('**/api/months')
  const finished = page.waitForResponse('**/api/months')
  await months.click()
  await started
  await socket.close({code:1008, reason:'session revoked'})
  const list = page.locator('#records')
  try {
    await page.waitForFunction(() => document.querySelector('#workspace').hidden ||
      document.querySelector('#conn').textContent.includes('中断'))
    assert.equal(await list.textContent(), '')
    assert.ok(await page.locator('#pair').isVisible())
  } finally {
    refresh()
    await (await finished).finished()
  }
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
  assert.equal(await list.textContent(), '')
  assert.ok(await page.locator('#workspace').isHidden())
  assert.equal(checks, 1)
})

test('ordinary disconnect still checks the phone session', async t => {
  let socket, checks = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    session: () => ++checks === 1 ? {authorized:true, csrf:'fixture'} : {authorized:false},
    diaries: [{id:'test', title:'Alpha', preview:'Test', date:'2026-01-01'}],
  })
  await page.getByText('Alpha').waitFor()
  await socket.close({code:1000})
  await page.locator('#pair').waitFor()
  assert.equal(checks, 2)
  assert.equal(await page.locator('#records').textContent(), '')
})

test('R412: only matching ID and revision acknowledge a create or update', async t => {
  const writes = []
  let reply, id
  const rev='a'.repeat(64), next='b'.repeat(64)
  const page = await fixture(t, {
    async handle(route, req, path) {
      if (!['POST','PUT'].includes(req.method())) return false
      const data = req.postDataJSON()
      id ??= data.id
      writes.push([req.method(), path, data])
      await route.fulfill(reply(id))
      return true
    },
  })
  const body=page.locator('#editText'),title=page.locator('#editTitle'),status=page.locator('#editStatus'),save=page.locator('#saveEntry')
  await title.fill('Fixture')
  for(const method of ['POST','PUT']){
    const text=method+' draft',revision=method==='POST'?rev:next
    await body.fill(text)
      const cases=[
      [()=>({json:{revision}})], [id=>({json:{id}})], [()=>({json:{id:7,revision}})],
      [id=>({json:{id:id+'x',revision}})], [id=>({json:{id,revision:7}})],
      [id=>({json:{id,revision:'x'.repeat(64)}})], [()=>({body:'null',contentType:'application/json'})],
      [()=>({status:403,json:{error:'session_revoked'}}),/保存失败/],
      [()=>({status:409,json:{error:'stale_revision'}}),/编辑冲突/],
    [id=>({json:{id,revision}}),/已保存至手机/]]
      for(const [response,expected=/仅本浏览器未提交草稿.*未确认/] of cases){
      reply=response
      const count=writes.length
      await save.click()
      await page.waitForFunction(()=>!document.querySelector('#saveEntry').disabled)
      const msg=await status.innerText()
      assert.match(msg,expected)
      if(response!==cases.at(-1)[0])assert.doesNotMatch(msg,/已保存/)
      assert.equal(await body.inputValue(),text);assert.equal(await title.inputValue(),'Fixture')
      assert.equal(writes.length,count+1)
      assert.ok(id)
      assert.deepEqual(writes.at(-1),[method,method==='POST'?'/api/diaries':'/api/diaries/'+id,{title:'Fixture',text,...(method==='POST'?{id}:{revision:rev})}])
    }
  }
  await page.waitForTimeout(2200)
  assert.equal(writes.length,20)
})

for (const mode of ['ok','fail','conflict']) {
  test('R418: edits during update - '+mode, async t => {
    const writes = []
    const a={id:'a',revision:'a'.repeat(64),title:'Alpha',text:'Original',editable:true}
    let release
    const gate = new Promise(resolve => { release = resolve })
    const page = await fixture(t, {
      diaries: [{...a, preview:a.text, date:'2026-01-01'}],
      async handle(route, req, path) {
        if (path !== '/api/diaries/a') return false
        if (req.method() === 'GET') {
          await route.fulfill({json:a})
          return true
        }
        if (req.method() !== 'PUT') return false
        writes.push(req.postDataJSON())
        if (writes.length === 1) await gate
        if (mode === 'conflict') await route.fulfill({status:409,json:{error:'stale_revision'}})
        else if (mode === 'fail' && writes.length === 1) await route.fulfill({status:500,json:{error:'write_failed_no_ack'}})
        else await route.fulfill({json:{id:'a',revision:(writes.length===1?'b':'c').repeat(64)}})
        return true
      },
    })
    await page.getByText('Alpha',{exact:true}).click()
    await page.waitForFunction(()=>document.querySelector('#editText').value==='Original')
    await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
    const body=page.locator('#editText'),status=page.locator('#editStatus'),save=page.locator('#saveEntry')
    await body.fill('First')
    await save.dblclick()
    await page.keyboard.press('Control+s');await page.keyboard.press('Meta+s')
    assert.ok(await save.isDisabled())
    await body.fill('Latest')
    await page.keyboard.press('Control+s')
    await page.clock.runFor(2200);await page.waitForTimeout(80)
    assert.equal(writes.length,1)
    assert.equal(writes[0].text,'First')
    assert.doesNotMatch(await status.innerText(),/已保存/)
    release()
    await status.filter({hasText:mode==='ok'?'新输入仍待保存':mode==='fail'?'保存失败':'编辑冲突'}).waitFor()
    assert.equal(await body.inputValue(),'Latest')
    assert.doesNotMatch(await status.innerText(),/已保存至手机/)
    if(mode==='fail')await page.keyboard.press('Meta+s')
    await page.clock.runFor(2200);await page.waitForTimeout(120)
    if(mode==='conflict'){
      assert.equal(writes.length,1,'no queued write against known stale revision')
      assert.match(await status.innerText(),/编辑冲突/)
    }else{
      assert.equal(writes.length,2)
      assert.equal(writes[1].revision,mode==='ok'?'b'.repeat(64):a.revision)
      assert.equal(writes[1].text,'Latest')
      assert.match(await status.innerText(),/已保存至手机/)
    }
    assert.equal(await body.inputValue(),'Latest')
  })
}

for (const mode of ['normal','delayed','timeout-before','timeout-after','reject','failure','changed']) {
  test('R440: create and retry - '+mode, async t => {
    const posts = [], saved = new Map()
    let release
    const gate = new Promise(resolve => { release = resolve })
    const page = await fixture(t, {
      async handle(route, req, path) {
        if (path !== '/api/diaries' || req.method() !== 'POST') return false
        const data = req.postDataJSON()
        posts.push(data)
        const first = posts.length === 1
        if (mode === 'reject') await route.fulfill({status:403,json:{error:'csrf_required'}})
        else if (mode === 'failure') await route.fulfill({status:422,json:{error:'invalid_payload'}})
        else if (mode === 'timeout-before' && first) await route.abort('timedout')
        else {
          const prev = saved.get(data.id)
          if (!prev) saved.set(data.id, data)
          if (mode === 'delayed') await gate
          if (prev && (prev.text !== data.text || prev.title !== data.title)) {
            await route.fulfill({status:409,json:{error:'id_collision'}})
          } else if (['timeout-after','changed'].includes(mode) && first) {
            await route.abort('timedout')
          } else {
            await route.fulfill({json:{id:data.id,revision:'a'.repeat(64)}})
          }
        }
        return true
      },
    })
    const body=page.locator('#editText'),status=page.locator('#editStatus'),save=page.locator('#saveEntry')
    await page.locator('#newEntry').click()
    await body.fill('初稿')
    const wait=async re=>status.filter({hasText:re}).waitFor()
    if(mode==='delayed'){
      await save.dblclick()
      await page.keyboard.press('Control+s');await page.keyboard.press('Meta+s')
      await page.waitForTimeout(2200)
      assert.equal(posts.length,1);assert.ok(await save.isDisabled())
      assert.doesNotMatch(await status.innerText(),/已保存/);release()
    }else if(mode==='timeout-before')await page.keyboard.press('Control+s')
    else await save.click()
    if(mode.startsWith('timeout')||mode==='changed'){
      await wait(/未确认/)
      if(mode==='timeout-before'){
        assert.ok(await body.evaluate(el => el === document.activeElement))
        assert.equal(await status.getAttribute('role'),'status')
      }
      assert.doesNotMatch(await status.innerText(),/已保存|保存失败/)
      assert.equal(await body.inputValue(),'初稿')
      assert.equal(saved.size,mode==='timeout-before'?0:1)
      if(mode==='changed')await body.fill('修订')
      await save.click()
    }
    if(mode==='changed'){
      await wait(/冲突|id_collision/)
      await body.fill('最新输入')
      await page.waitForTimeout(2300)
      assert.equal(posts.length,2,'must not automatically resubmit after collision')
      assert.match(await status.innerText(),/冲突.*暂停/)
      assert.equal(await body.inputValue(),'最新输入')
      assert.equal(saved.get(posts[0].id).text,'初稿')
      await body.fill('初稿');await save.click();await wait(/已保存至手机/)
      assert.equal(posts.length,3)
    }else if(['failure','reject'].includes(mode)){
      await wait(/保存失败/)
      assert.equal(await body.inputValue(),'初稿');assert.equal(saved.size,0)
      assert.equal(posts.length,1)
    }else{
      await wait(/已保存至手机/)
      assert.equal(posts.length,mode.startsWith('timeout')?2:1)
      assert.equal(saved.size,1)
    }
    assert.ok(posts[0].id);assert.equal(new Set(posts.map(p=>p.id)).size,1)
  })
}

for (const outcome of ['new diary retitled','body changed','became read-only','normalized line ending']) {
  test('DN-187: phone snapshot on save retry - '+outcome, async t => {
    const creating = outcome === 'new diary retitled'
    const original = {id:'11111111-2222-4333-8444-555555555555',title:'原题',text:'原文',
      revision:'a'.repeat(64),editable:true}
    const method = creating ? 'POST' : 'PUT'
    const endpoint = creating ? '/api/diaries' : '/api/diaries/'+original.id
    const writes = []
    let phone = creating ? null : original
    const page = await fixture(t, {
      diaries:route => route.fulfill({json:{items:phone ? [
        {id:phone.id,title:phone.title,preview:phone.text,date:'2027-01-01'},
      ] : []}}),
      async handle(route,req,path) {
        if (req.method() === 'GET' && path === '/api/months') {
          await route.fulfill({json:{topics:[]}})
        } else if (phone && req.method() === 'GET' && path === '/api/diaries/'+phone.id) {
          await route.fulfill({json:phone})
        } else if (req.method() === method && path === endpoint) {
          const input = req.postDataJSON()
          writes.push(input)
          if (writes.length === 1) {
            await route.abort('internetdisconnected')
            return true
          }
          // The writer reads the canonical record again after committing the transaction.
          phone = {id:creating ? input.id : original.id,revision:'b'.repeat(64),
            title:creating ? '手机新标题' : input.title,editable:outcome !== 'became read-only',
            text:outcome === 'body changed' ? '手机新正文' :
              outcome === 'normalized line ending' ? '电脑正文\n' : input.text}
          await route.fulfill({json:phone})
        } else return false
        return true
      },
    })
    const title = page.locator('#editTitle'), body = page.locator('#editText')
    const save = page.locator('#saveEntry'), status = page.locator('#editStatus')
    const text = outcome === 'normalized line ending' ? '电脑正文\n\n' : '电脑正文'
    if (creating) await page.locator('#newEntry').click()
    else {
      await page.locator('[data-diary-id]').click()
      await status.filter({hasText:'已载入'}).waitFor()
    }
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    await title.fill('电脑标题')
    await body.fill(text)
    await save.click()
    await status.filter({hasText:'未确认'}).waitFor()
    await page.locator('[data-view=months]').click()
    await page.locator('#lastSync').filter({hasText:'长期记录列表已刷新'}).waitFor()
    await page.locator('[data-view=diaries]').click()
    await page.locator('#lastSync').filter({hasText:'普通日记列表已刷新'}).waitFor()
    assert.equal(await body.inputValue(),text)
    assert.match(await status.innerText(),/未确认/)
    await save.click()
    await status.filter({hasText:/已保存|编辑冲突|只读/}).waitFor()
    if (creating) assert.ok(writes[0].id)
    const submitted = {title:'电脑标题',text,...(creating ? {id:writes[0].id} : {revision:original.revision})}
    assert.deepEqual(writes,[submitted,submitted])
    if (outcome === 'normalized line ending') {
      assert.match(await status.innerText(),/已保存至手机/)
      assert.equal(await body.inputValue(),text)
      return
    }
    const message = await status.innerText()
    assert.equal(await title.inputValue(),'电脑标题')
    assert.equal(await body.inputValue(),text)
    if (outcome === 'became read-only') {
      assert.ok(await save.isDisabled())
      assert.ok(!await body.isEditable())
    } else {
      await body.fill('继续编辑的草稿')
      await page.clock.runFor(5000)
      assert.equal(writes.length,2,'must not autosave against a different phone snapshot')
      const row = page.locator('[data-diary-id="'+phone.id+'"]')
      page.once('dialog',dialog => dialog.dismiss())
      await row.click()
      assert.equal(await body.inputValue(),'继续编辑的草稿')
      page.once('dialog',dialog => dialog.accept())
      await row.click()
      await status.filter({hasText:'已载入'}).waitFor()
      assert.equal(await body.inputValue(),phone.text)
      assert.equal(await title.inputValue(),phone.title)
    }
    assert.doesNotMatch(message,/已保存/)
    assert.match(message,/编辑冲突|只读/)
    assert.equal(writes.length,2)
  })
}

for (const loss of ['connection reset','incomplete ACK']) {
  test('DN-187: an unconfirmed create does not replay a queued revision after '+loss, {timeout:15000}, async t => {
    const posts = []
    let hold
    const first = new Promise(resolve => { hold = resolve })
    const page = await fixture(t, {
      async handle(route,req,path) {
        if (req.method() !== 'POST' || path !== '/api/diaries') return false
        const input = req.postDataJSON()
        posts.push(input)
        // The first POST committed. The phone accepts only an identical create retry.
        if (posts.length === 1) hold(route)
        else if (input.id !== posts[0].id) return false
        else if (input.text !== posts[0].text || input.title !== posts[0].title) {
          await route.fulfill({status:409,json:{error:'id_collision'}})
        }
        else await route.fulfill({json:{id:input.id,revision:'b'.repeat(64)}})
        return true
      },
    })
    const body = page.locator('#editText'), status = page.locator('#editStatus')
    const save = page.getByRole('button',{name:'保存到手机',exact:true})
    await page.getByRole('button',{name:'新建',exact:true}).click()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    await body.fill('首稿')
    await save.click()
    const reply = await first
    const id = posts[0].id
    assert.ok(id)
    await body.fill('等待回执时继续输入')
    if (loss === 'connection reset') await reply.abort('connectionreset')
    else await reply.fulfill({json:{id:posts[0].id}})
    await status.filter({hasText:'保存结果未确认'}).waitFor()
    await page.clock.runFor(5000)
    assert.equal(await body.inputValue(),'等待回执时继续输入')
    const initial = {id,title:'',text:'首稿'}
    assert.deepEqual(posts,[initial])
    assert.match(await status.innerText(),/仅本浏览器未提交草稿.*保存结果未确认/)
    assert.ok(await save.isEnabled())
    await save.click()
    await status.filter({hasText:'编辑冲突'}).waitFor()
    assert.equal(await body.inputValue(),'等待回执时继续输入')
    assert.deepEqual(posts,[initial,{...initial,text:'等待回执时继续输入'}])
    await body.fill('首稿')
    await save.click()
    await status.filter({hasText:'已保存至手机'}).waitFor()
    assert.equal(posts.length,3)
    assert.deepEqual(posts[2],initial)
  })
}

for (const method of ['POST','PUT']) {
  test('DN-187: a stalled '+method+' releases manual retry without replaying the draft', {timeout:15000}, async t => {
    const creating = method === 'POST'
    const original = {id:'a',title:'日记',text:'原文',revision:'a'.repeat(64),editable:true}
    const endpoint = creating ? '/api/diaries' : '/api/diaries/a'
    const writes = []
    let release, finished
    const gate = new Promise(resolve => { release = resolve })
    const late = new Promise(resolve => { finished = resolve })
    const page = await fixture(t, {
      diaries:[{id:'a',title:'日记',preview:'原文',date:'2027-01-01'}],
      async handle(route,req,path) {
        if (path === '/api/diaries/a' && req.method() === 'GET') {
          await route.fulfill({json:original})
          return true
        }
        if (req.method() !== method || path !== endpoint) return false
        const input = req.postDataJSON()
        const attempt = writes.push(input)
        // The phone committed. Hold the response; do not simulate a network error.
        const ack = {id:creating ? input.id : original.id, revision:'b'.repeat(64)}
        if (attempt === 1) {
          await gate
          await route.fulfill({json:ack})
          finished()
        } else if (creating) {
          await route.fulfill({json:ack})
        } else {
          await route.fulfill({status:409,json:{error:'stale_revision'}})
        }
        return true
      },
    })
    const save = page.locator('#saveEntry'), status = page.locator('#editStatus')
    const body = page.locator('#editText')
    if (creating) await page.locator('#newEntry').click()
    else {
      await page.locator('[data-diary-id=a]').click()
      await status.filter({hasText:'已载入'}).waitFor()
    }
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    await body.fill('首稿')
    const pending = page.waitForRequest(req => req.method() === method && new URL(req.url()).pathname === endpoint)
    if (creating) await page.clock.runFor(2000)
    else await save.click()
    await pending
    const latest = creating ? '首稿' : '等待期间的新输入'
    try {
      if (!creating) await body.fill(latest)
      await page.clock.fastForward(29999)
      assert.ok(await save.isDisabled())
      assert.equal(writes.length,1)
      await page.clock.runFor(5001)
      assert.ok(await save.isEnabled(), 'manual retry still blocked: '+await status.innerText())
      assert.match(await status.innerText(),/仅本浏览器未提交草稿.*未确认/)
      assert.equal(await body.inputValue(),latest)
      assert.equal(writes.length,1)
      await save.click()
      await status.filter({hasText:creating ? '已保存至手机' : '编辑冲突'}).waitFor()
    } finally { release() }
    await late
    await page.clock.runFor(5000)
    assert.equal(await body.inputValue(),latest)
    assert.equal(writes.length,2)
    if (creating) {
      assert.ok(writes[0].id && writes[0].id !== original.id)
      assert.equal(writes[0].text,latest)
      assert.deepEqual(writes[1],writes[0])
      assert.match(await status.innerText(),/已保存至手机/)
    } else {
      assert.deepEqual(writes.map(w => [w.text,w.revision]),[['首稿',original.revision],[latest,original.revision]])
      assert.match(await status.innerText(),/编辑冲突/)
    }
  })
}

test('DN-015: jump to an available preview day within the chosen long record', async t => {
  let reads = 0
  const topic = (id, suffix = '') => ({
    id, title: '同名', months: [{
      month: '2028-02', days: 12, count: 30,
      preview: [
        {time: '2028-02-03T08:00:00' + suffix, text: '长内容\n'.repeat(100)},
        {time: '2028-02-03T09:00:00' + suffix, text: '同日追加'},
        {time: '2028-02-29T12:00:00' + suffix, text: id + ' 目标'},
      ],
    }],
  })
  const page = await fixture(t, {
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json: {topics: [topic('A'), topic('B'), topic('UTC', 'Z')]}})
      return true
    },
  })
  await page.locator('[data-view=months]').click()
  const sections = page.locator('#records section')
  await sections.nth(2).waitFor()
  const target = sections.nth(1)
  const index = target.getByText('按预览日期跳转', {exact: true})
  assert.equal(await index.count(), 1)
  assert.equal(await sections.nth(2).getByText('按预览日期跳转').count(), 0)
  await page.locator('#toggleAppendTime').click()
  await index.click()
  const buttons = target.locator('article button')
  assert.deepEqual(await buttons.allTextContents(), ['2028-02-03', '2028-02-29'])
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  await page.keyboard.press('Enter')
  const focused = target.locator('h3:focus')
  assert.equal(await focused.innerText(), '2028-02-29')
  assert.match(await focused.locator('+ p').innerText(), /^B 目标$/)
  const box = await focused.boundingBox()
  assert.ok(box.y >= -1 && box.y < page.viewportSize().height)
  assert.equal(await target.locator('time:visible').count(), 0)
  assert.equal(reads, 1)
})

test('DN-015/DN-186: a live append cannot interrupt a pending day jump or redirect it after preview rotation', async t => {
  const topic = (id,count=3) => ({id,title:'同名',months:[{
    month:'2027-01',days:count,count,
    preview:[count-2,count-1,count].map(day => ({
      time:'2027-01-0'+day+'T08:00:00.000',text:id+' 第'+day+'天',
    })),
  }]})
  let socket, reads = 0
  let topics = [topic('A'),topic('B')]
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics}})
      return true
    },
  })
  await page.locator('[data-view=months]').click()
  const row = page.locator('article[data-topic=B]')
  const target = row.locator('[data-preview-day="2027-01-02"]')
  await row.locator('summary').click()
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  assert.ok(await target.evaluate(el => el === document.activeElement))
  const append = async count => {
    topics = [topic('B',count),topic('A')]
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:count-3,id:'B',kind:'updated'}))
    await row.getByText('B 第'+count+'天').waitFor()
  }
  // Only the last three entries are previewed. Day 2 moves from second to first.
  await append(4)
  await page.keyboard.press('Enter')
  assert.deepEqual(await row.locator('h3:focus + p').allInnerTexts(),['2027-01-02T08:00:00.000 B 第2天'])
  assert.equal(await page.locator('article[data-topic=A] details[open]').count(),0)
  await page.keyboard.press('Shift+Tab')
  assert.ok(await target.evaluate(el => el === document.activeElement))
  // The target leaves B's preview. Day 2 in the namesake must never take its place.
  await append(5)
  await page.keyboard.press('Enter')
  assert.equal(await target.count(),0)
  assert.equal(await page.locator('#records [data-jumped],#records [data-preview-day]:focus').count(),0)
  assert.equal(reads,3)
})

test('DN-011/DN-015: reject a foreign local month without inferring phone dates from UTC or offsets', async t => {
  const local = {time:'2028-02-29T23:59:59.999999',text:'闰日原文'}
  const replies = [
    [local],
    [local,{time:'2028-03-01T00:00:00.000',text:'错月正文'}],
    [{time:'2028-01-31T23:30:00.000Z',text:'UTC 边界'},
      {time:'2028-02-01T09:00:00.000',text:'本地首日'},local],
    [{time:'',text:'无日期'},local,{time:'2028-03-01T03:00:00+08:00',text:'偏移边界'}],
  ]
  let reads = 0
  const page = await fixture(t, {
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      const preview = replies[reads++]
      const month = {month:'2028-02',days:Math.min(2,preview.length),count:preview.length,preview}
      await route.fulfill({json:{topics:[{id:'a',title:'观察',months:[month]}]}})
      return true
    },
  })
  const refresh = page.locator('[data-view=months]'), list = page.locator('#records')
  await refresh.click()
  await list.getByText(/闰日原文/).waitFor()
  await refresh.click()
  await page.waitForFunction(() => document.querySelector('#records .notice') || document.body.innerText.includes('错月正文'))
  assert.doesNotMatch(await list.innerText(),/错月正文/)
  assert.match(await list.innerText(),/闰日原文/)
  assert.match(await list.innerText(),/可能已过期/)
  await refresh.click()
  await list.getByText(/UTC 边界/).waitFor()
  assert.equal(await list.locator('.notice').count(),0)
  assert.deepEqual(await list.locator('[data-preview-day]').evaluateAll(nodes => nodes.map(n => n.dataset.previewDay)),
    ['2028-02-01','2028-02-29'])
  await refresh.click()
  await list.getByText(/偏移边界/).waitFor()
  assert.match(await list.innerText(),/无日期/)
  assert.equal(await list.locator('[data-day]').filter({hasText:/无日期|偏移边界/}).count(),0)
  assert.equal(reads,4)
})

test('DN-015/DN-187: inconsistent monthly totals cannot replace a trusted preview or its day index', async t => {
  const entry = day => ({time:'2027-01-'+day+'T09:00:00.000',text:'正文'+day})
  const month = {month:'2027-01',days:2,count:2,preview:[entry('01'),entry('02')]}
  const preview = [entry('02'),entry('03')]
  const invalid = [
    {...month,days:1,preview}, // two distinct confirmed phone days
    {...month,count:1,days:1,preview:[entry('03'),{...entry('03'),text:'另一条'}]},
    {...month,days:3,preview},
  ]
  const recovered = {...month,days:5,count:8,preview:[entry('03'),entry('04'),entry('05')]}
  const replies = [month,...invalid,recovered]
  let reads = 0
  const page = await fixture(t, {
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      await route.fulfill({json:{topics:[{id:'a',title:'观察',months:[replies[reads++]]}]}})
      return true
    },
  })
  const refresh = page.locator('[data-view=months]')
  const list = page.locator('#records')
  await refresh.click()
  await list.locator('summary').click()
  const days = () => list.locator('[data-preview-day]').evaluateAll(nodes => nodes.map(n => n.dataset.previewDay))
  const notice = list.locator('.notice')
  for (let i=0;i<invalid.length;i++) {
    const previous = i && await notice.elementHandle()
    await refresh.click()
    if (previous) await previous.waitForElementState('hidden')
    await notice.waitFor()
    assert.match(await list.innerText(),/可能已过期/)
    assert.match(await list.innerText(),/正文01/)
    assert.doesNotMatch(await list.innerText(),/正文03/)
    assert.deepEqual(await days(),['2027-01-01','2027-01-02'])
  }
  await refresh.click()
  await list.getByText(/正文05/).last().waitFor()
  assert.equal(await list.locator('.notice').count(),0)
  assert.deepEqual(await days(),['2027-01-03','2027-01-04','2027-01-05'])
  await list.locator('summary').click()
  await list.locator('[data-preview-day="2027-01-05"]').click()
  assert.equal(await list.locator(':focus').getAttribute('data-day'),'2027-01-05')
  assert.equal(reads,replies.length)
})

test('DN-015/DN-186: only a valid empty topic clears the last month and its day index', async t => {
  const month = {month:'2027-01',days:2,count:2,preview:[
    {time:'2027-01-01T09:00:00.000',text:'月初'},
    {time:'2027-01-02T09:00:00.000',text:'可信正文'},
  ]}
  const replies = [[month],null,[{...month,preview:[]}],[]]
  let socket, reads = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      const months = replies[reads++]
      await route.fulfill(months ? {json:{topics:[{id:'a',title:'原主题',months}]}} :
        {status:503,json:{error:'offline'}})
      return true
    },
  })
  const list = page.locator('#records')
  const day = list.locator('[data-preview-day="2027-01-02"]')
  const toggle = page.locator('#toggleAppendTime')
  await page.locator('[data-view=months]').click()
  await list.locator('summary').click()
  await day.click()
  const notify = () => socket.send(JSON.stringify({
    type:'invalidate',epoch:'fixture',sequence:reads,id:'a',kind:'updated',
  }))
  for (let i=0;i<2;i++) {
    const notice = list.locator('.notice')
    const previous = i && await notice.elementHandle()
    notify()
    if (previous) await previous.waitForElementState('hidden')
    else await notice.waitFor()
    assert.match(await list.innerText(),/可信正文/)
    assert.match(await page.locator('#lastSync').innerText(),/刷新失败/)
    assert.match(await notice.innerText(),/可能已过期/)
    assert.equal(await day.count(),1)
    assert.ok(await toggle.isVisible())
  }
  notify()
  await list.locator('article').waitFor({state:'detached'})
  assert.equal(await list.innerText(),'原主题')
  assert.equal(await list.locator('details,[data-preview-day],.notice').count(),0)
  assert.ok(await toggle.isHidden())
  assert.equal(reads,4)
})

test('DN-015/DN-186: reconnect restores an interrupted monthly preview without another phone event', async t => {
  const sockets = []
  let reads = 0, release
  const gate = new Promise(resolve => { release = resolve })
  const topic = count => ({id:'a',title:'观察',months:[{
    month:'2027-01',days:count,count,
    preview:[count-2,count-1,count].map(day => ({
      time:'2027-01-0'+day+'T09:00:00.000',text:'追加'+day,
    })),
  }]})
  const page = await fixture(t, {
    onSocket: ws => sockets.push(ws),
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      const attempt = ++reads
      if (attempt === 2) await gate
      if (attempt === 3) await route.abort('internetdisconnected')
      else await route.fulfill({json:{topics:[topic(attempt === 1 ? 3 : attempt === 2 ? 4 : 5)]}})
      return true
    },
  })
  const article = page.locator('article[data-topic=a][data-month="2027-01"]')
  const lines = () => article.locator('p').evaluateAll(nodes => nodes.map(n=>n.lastChild.nodeValue))
  const notice = page.locator('#records .notice')
  const connection = page.locator('#conn')
  await connection.filter({hasText:'已连接实时同步通道'}).waitFor()
  await page.locator('[data-view=months]').click()
  await article.waitFor()
  const notify = sequence => sockets[0].send(JSON.stringify({
    type:'invalidate',epoch:'fixture',sequence,id:'a',kind:'updated',
  }))
  const started = page.waitForRequest('**/api/months')
  notify(1)
  const older = await started
  notify(2)
  await notice.filter({hasText:'可能已过期'}).waitFor()
  assert.deepEqual(await lines(),['追加1','追加2','追加3'])
  const session = page.waitForResponse('**/api/session')
  await sockets[0].close({code:1000})
  await (await session).finished()
  await connection.filter({hasText:'已连接实时同步通道'}).waitFor()
  assert.equal(sockets.length,2)
  // The phone has no events left to replay. A welcome is the only message.
  const cursor = new URL(sockets[1].url()).searchParams
  assert.equal(cursor.get('epoch'),'fixture')
  assert.equal(cursor.get('since'),'2')
  sockets[1].send(JSON.stringify({type:'welcome',epoch:'fixture',sequence:2}))
  try {
    await article.getByText(/追加5/).waitFor()
  } finally {
    const finished = page.waitForEvent('requestfinished',req => req === older)
    release()
    await finished
  }
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
  assert.deepEqual(await lines(),['追加3','追加4','追加5'])
  assert.deepEqual(await article.locator('[data-preview-day]').allTextContents(),
    ['2027-01-03','2027-01-04','2027-01-05'])
  assert.equal(await notice.count(),0)
  assert.equal(reads,4)
})

test('DN-015: refresh follows the original topic and day, never its namesake', async t => {
  const month = (key, label) => ({
    month: key, days: 2, count: 2, preview: [
      {time: key+'-01T08:00:00', text: '正文\n'.repeat(60)},
      {time: key+'-02T08:00:00', text: label},
    ],
  })
  const a = {id:'a', title:'同名', months:[month('2026-12', '甲')]}
  const b = {id:'b', title:'同名', months:[month('2027-01', '一月'), month('2026-12', '乙')]}
  let topics = [a, b], socket, reads = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill(topics ? {json:{topics}} : {status:503, json:{error:'offline'}})
      return true
    },
  })
  const refresh = page.locator('[data-view=months]')
  await refresh.click()
  const original = page.locator('#records section').nth(1)
  await original.locator('article').last().locator('summary').click()
  await original.getByRole('button', {name:'2026-12-02', exact:true}).click()
  const target = page.locator('#records h3:focus + p')
  assert.match(await target.innerText(), /乙/)
  topics = [b, a]
  socket.send(JSON.stringify({type:'welcome', epoch:'fixture', sequence:0}))
  const first = page.locator('#records section').first()
  await first.getByText('一月', {exact:false}).last().waitFor()
  assert.equal(await target.count(), 1)
  assert.match(await target.innerText(), /乙/)
  assert.equal(await first.locator('select').inputValue(), '2026-12')
  const box = await target.boundingBox()
  assert.ok(box.y >= 0 && box.y < page.viewportSize().height)
  topics = null
  await refresh.click()
  await page.locator('#records .notice').waitFor()
  assert.match(await first.innerText(), /乙/)
  topics = [{...b, months:[b.months[1]]}, a]
  await refresh.click()
  await page.locator('#records .notice').waitFor({state:'detached'})
  assert.match(await target.innerText(), /乙/)
  topics = [{...b, months:[b.months[0]]}, a]
  await refresh.click()
  await page.getByText(/原位置不在当前预览/).waitFor()
  assert.ok(await refresh.evaluate(el => el === document.activeElement))
  assert.equal(await target.count(), 0)
  const picker = first.locator('select')
  topics = [b, a]
  await refresh.click()
  await picker.selectOption('2026-12')
  await first.getByRole('button', {name:'跳转', exact:true}).click()
  topics = [a, b]
  await refresh.click()
  await original.locator('article:focus').waitFor()
  assert.match(await original.locator('article:focus').innerText(), /乙/)
  assert.equal(reads, 7)
})

test('DN-015/DN-187: duplicate topic IDs cannot redirect a date jump to a namesake', async t => {
  const topic = (id,text,month='2027-01') => ({id,title:'同名',months:[{
    month,days:2,count:2,preview:[
      {time:month+'-01T08:00:00',text:'首日'},
      {time:month+'-02T08:00:00',text},
    ],
  }]})
  const a = topic('a','甲')
  const b = topic('b','乙')
  let topics = [a,{...b,id:'a'}], reads = 0
  const page = await fixture(t, {
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics}})
      return true
    },
  })
  const refresh = page.locator('[data-view=months]')
  const records = page.locator('#records')
  await refresh.click()
  await records.getByText(/读取失败.*重复的主题标识/).waitFor()
  assert.equal(await records.locator('section,button').count(), 0)
  topics = [a,b]
  await refresh.click()
  const original = records.locator('article[data-topic=b]')
  await original.locator('summary').click()
  await original.getByRole('button',{name:'2027-01-02'}).click()
  const selected = records.locator('h3[data-jumped] + p')
  assert.match(await selected.innerText(), /乙/)

  // Only the wrong topic still has the requested month under the repeated ID.
  topics = [{...a,id:'b'},topic('b','乙','2027-02')]
  await refresh.click()
  await page.waitForFunction(() => document.querySelector('#records .notice, article[data-month="2027-02"]'))
  assert.match(await selected.innerText(), /乙/)
  assert.equal(await records.locator('article[data-topic=b]').count(), 1)
  assert.match(await records.locator('.notice').innerText(), /可能已过期/)

  topics = [topic('b','乙更新'),a]
  await refresh.click()
  await records.locator('.notice').waitFor({state:'detached'})
  assert.match(await original.locator('h3:focus + p').innerText(), /乙更新/)
  assert.equal(reads, 4)
})

for (const field of ['title', 'text']) {
  test('DN-187: preserve over-limit ' + field + ' and save only after correction', async t => {
    const writes = []
    let ack
    const gate = new Promise(resolve => { ack = resolve })
    const page = await fixture(t, {
      async handle(route, req, path) {
        if (path !== '/api/diaries' || req.method() !== 'POST') return false
        const data = req.postDataJSON()
        writes.push(data)
        await gate
        await route.fulfill({json:{id:data.id, revision:'a'.repeat(64)}})
        return true
      },
    })
    await page.locator('#newEntry').click()
    await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
    const title = field === 'title'
    const input = page.locator(title ? '#editTitle' : '#editText')
    const valid = title ? '中'.repeat(198)+'😀' : '中'.repeat(66664)+'😀😀'
    const length = text => title ? text.length : Buffer.byteLength(text)
    const limit = title ? 200 : 200000
    assert.equal(length(valid), limit)
    const over = valid + 'x'
    await input.fill(over)
    assert.equal(length(await input.inputValue()), limit + 1)
    const editor = page.locator('#editZone')
    assert.match(await editor.innerText(), title ? /标题.*201.*200/ : /正文.*200001.*200000/)
    await page.clock.runFor(2500)
    assert.equal(writes.length, 0)
    const other = page.locator(title ? '#editText' : '#editTitle')
    await page.locator('#saveEntry').press('Enter')
    assert.ok(await input.evaluate(el => el === document.activeElement))
    for (const shortcut of ['Control+s','Meta+s']) {
      await other.focus()
      await page.keyboard.press(shortcut)
      assert.ok(await input.evaluate(el => el === document.activeElement))
    }
    assert.equal(await page.locator('#lengthWarning').getAttribute('role'),'alert')
    assert.equal(writes.length, 0)
    assert.ok(await input.inputValue() === over)
    assert.doesNotMatch(await editor.innerText(), /已保存/)
    if (!title) {
      await input.fill('x'.repeat(200001))
      assert.equal((await input.inputValue()).length, 200001)
    }
    const sent = page.waitForRequest(r => r.method() === 'POST')
    await input.fill(valid)
    if (title) await page.locator('#saveEntry').click()
    else await page.clock.runFor(2100)
    await sent
    assert.doesNotMatch(await editor.innerText(), /超出|已保存/)
    ack()
    await page.locator('#editStatus').filter({hasText:'已保存至手机'}).waitFor()
    assert.equal(writes.length, 1)
    assert.ok(writes[0][field] === valid)
  })
}

for (const method of ['POST','PUT']) {
  test('DN-187: count the escaped diary request before saving by '+method, async t => {
    const id = '11111111-1111-4111-8111-111111111111'
    const revision = 'a'.repeat(64), title = '记录😀'
    const create = method === 'POST'
    const target = '/api/diaries' + (create ? '' : '/'+id)
    const writes = []
    const page = await fixture(t, {
      diaries:[{id, title, preview:'原文', date:'2026-01-01'}],
      async handle(route, req, path) {
        if (path !== target) return false
        if (!create && req.method() === 'GET') {
          await route.fulfill({json:{id, revision, title, text:'原文', editable:true}})
        } else if (req.method() === method) {
          const size = req.postDataBuffer().length, data = req.postDataJSON()
          writes.push({size,data})
          await route.fulfill(size > 262144 ? {status:413,json:{error:'request_too_large'}} :
            {json:{id:create ? data.id : id, revision:'b'.repeat(64), title, text:data.text}})
        } else return false
        return true
      },
    })
    const status = page.locator('#editStatus'), input = page.locator('#editText')
    if (create) {
      await page.locator('#newEntry').click()
    } else {
      await page.getByText(title,{exact:true}).click()
      await status.filter({hasText:'已载入'}).waitFor()
    }
    await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
    if (create) await page.locator('#editTitle').fill(title)
    // Each quote is one byte in the text but two on the wire.
    const envelope = create ? {title,text:'',id} : {title,text:'',revision}
    const budget = 262144 - Buffer.byteLength(JSON.stringify(envelope))
    const exact = '"'.repeat(Math.floor(budget/2)) + 'x'.repeat(budget%2)
    const over = exact+'x'
    assert.ok(Buffer.byteLength(over) < 200000)
    await input.fill(over)
    await page.clock.runFor(2100)
    await page.locator('#saveEntry').click()
    await page.locator('#saveEntry:enabled').waitFor()
    assert.ok(await input.inputValue() === over)
    assert.doesNotMatch(await status.innerText(), /已保存/)
    assert.deepEqual(writes.map(w=>w.size), [], await status.innerText())
    assert.match(await page.locator('#lengthWarning').innerText(), /262145.*262144/)
    assert.ok(await input.evaluate(el => document.activeElement === el))
    await input.fill(exact)
    assert.equal(await page.locator('#lengthWarning').textContent(),'')
    if (create) await page.keyboard.press('Control+s')
    else await page.clock.runFor(2100)
    await status.filter({hasText:'已保存至手机'}).waitFor()
    await page.clock.runFor(2200)
    assert.deepEqual(writes.map(w=>w.size), [262144])
    assert.ok(writes[0].data.text === exact)
    assert.equal(writes[0].data.title,title)
    if (create) {
      assert.match(writes[0].data.id,/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/)
      assert.notEqual(writes[0].data.id,id)
    } else assert.equal(writes[0].data.revision,revision)
  })
}

for (const [code,field,label] of [['invalid_title','title','标题'],['invalid_body','text','正文']]) {
  test('DN-020/DN-187: correct a phone-rejected new diary after '+code, async t => {
    const posts = [], accepted = []
    const page = await fixture(t, {
      async handle(route, req, path) {
        if (path !== '/api/diaries' || req.method() !== 'POST') return false
        const data = req.postDataJSON()
        posts.push(data)
        // Inject a definite phone refusal independently of the browser's local limits.
        if (posts.length === 1) await route.fulfill({status:422,json:{error:code}})
        else {
          accepted.push(data)
          await route.fulfill({json:{...data,revision:'a'.repeat(64)}})
        }
        return true
      },
    })
    await page.locator('#newEntry').click()
    await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
    const title = page.locator('#editTitle'), text = page.locator('#editText')
    const status = page.locator('#editStatus')
    await title.fill('新标题')
    await text.fill('第一行\n第二行😀')
    await page.locator('#saveEntry').click()
    await status.filter({hasText:'保存失败'}).waitFor()
    await page.clock.runFor(2200)
    const refusal = await status.innerText()
    assert.doesNotMatch(refusal, /已保存|未确认/)
    assert.equal(await page.locator('#editHeading').innerText(),'新建普通日记')
    assert.equal(await title.inputValue(),'新标题')
    assert.equal(await text.inputValue(),'第一行\n第二行😀')
    assert.equal(posts.length,1)
    assert.deepEqual(posts[0],{id:posts[0].id,title:'新标题',text:'第一行\n第二行😀'})
    assert.equal(accepted.length,0)
    await (field === 'title' ? title : text).fill('已修正')
    await page.keyboard.press('Control+s')
    await status.filter({hasText:'已保存至手机'}).waitFor()
    await page.clock.runFor(2200)
    assert.equal(posts.length,2)
    assert.ok(posts[0].id)
    assert.deepEqual(accepted,[{...posts[0],[field]:'已修正'}])
    assert.equal(await page.locator('#editHeading').innerText(),'编辑普通日记')
    assert.ok(refusal.includes(label),refusal)
  })
}

for (const field of ['title', 'text']) {
  test('DN-187: block blank diary creation until ' + field + ' is supplied', async t => {
    const writes = []
    const page = await fixture(t, {
      async handle(route, req, path) {
        if (path !== '/api/diaries' || req.method() !== 'POST') return false
        const data = req.postDataJSON()
        writes.push(data)
        if (!data.title.trim() && !data.text.replaceAll('\u0085', '').trim()) {
          await route.fulfill({status:422, json:{error:'blank_diary'}})
        } else {
          await route.fulfill({json:{id:data.id, revision:'a'.repeat(64)}})
        }
        return true
      },
    })
    await page.locator('#newEntry').click()
    await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
    const title = page.locator('#editTitle')
    const body = page.locator('#editText')
    await page.locator('#saveEntry').click()
    await title.fill('临时')
    await title.fill('　 ')
    const spaces = ' \n\u0085\uFEFF'
    await body.fill(spaces)
    await page.clock.runFor(2500)
    await page.keyboard.press('Control+s')
    await page.locator('#saveEntry').click()
    assert.equal(writes.length, 0)
    assert.match(await page.locator('#editStatus').innerText(), /标题或正文.*未提交/)
    assert.equal(await title.inputValue(), '　 ')
    assert.equal(await body.inputValue(), spaces)
    const content = ' 日记😀 '
    if (field === 'title') {
      await body.fill('')
      await title.fill(content)
      await page.locator('#saveEntry').click()
    } else {
      await title.fill('')
      await body.fill(content)
      await page.clock.runFor(2100)
    }
    await page.locator('#editStatus').filter({hasText:'已保存至手机'}).waitFor()
    assert.equal(writes.length, 1)
    assert.deepEqual([writes[0].title, writes[0].text], field === 'title' ? [content,''] : ['',content])
  })
}

test('DN-187: clearing an existing diary still updates its original revision', async t => {
  const id = '11111111-1111-4111-8111-111111111111'
  const revision = 'a'.repeat(64)
  const writes = []
  const page = await fixture(t, {
    diaries:[{id, title:'原记录', preview:'正文', date:'2026-01-01'}],
    async handle(route, req, path) {
      if (path !== '/api/diaries/'+id) return false
      if (req.method() === 'GET') {
        await route.fulfill({json:{id, revision, title:'原记录', text:'正文', editable:true}})
      } else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await route.fulfill({json:{id, revision:'b'.repeat(64)}})
      } else return false
      return true
    },
  })
  await page.getByText('原记录',{exact:true}).click()
  await page.locator('#editStatus').filter({hasText:'已载入'}).waitFor()
  await page.locator('#editTitle').fill('')
  await page.locator('#editText').fill('')
  await page.locator('#saveEntry').click()
  await page.locator('#editStatus').filter({hasText:'已保存至手机'}).waitFor()
  assert.deepEqual(writes, [{title:'', text:'', revision}])
})

test('DN-184: keyboard navigation reaches a namesake long record without month or day controls', async t => {
  const topic = (id, text) => ({id, title:'观察', months:[{
    month:'2026-12', days:1, count:1,
    preview:[{time:'2026-12-01T08:00:00', text}],
  }]})
  const topics = [topic('a', '甲\n'.repeat(120)), topic('b', '乙的记录')]
  let reads = 0
  const page = await fixture(t, {
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics}})
      return true
    },
  })
  const months = page.locator('[data-view=months]')
  await months.click()
  const target = page.locator('#records section').nth(1)
  await target.waitFor()
  assert.ok((await target.boundingBox()).y > page.viewportSize().height)
  const index = page.getByText('按长期记录跳转', {exact:true})
  assert.equal(await index.count(), 1)
  await page.locator('#toggleAppendTime').focus()
  await page.keyboard.press('Tab')
  await page.keyboard.press('Enter')
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  assert.equal(await page.locator(':focus').innerText(), '2. 观察')
  await page.keyboard.press('Enter')
  assert.equal(await target.locator('h2:focus').count(), 1)
  assert.equal(await target.locator('article').getAttribute('data-topic'), 'b')
  assert.match(await target.innerText(), /乙的记录/)
  assert.ok((await target.boundingBox()).y < page.viewportSize().height)
  assert.equal(reads, 1)
  await page.locator('[data-view=diaries]').click()
  assert.equal(await index.count(), 0)
  topics.pop()
  await months.click()
  await page.locator('#records section').waitFor()
  assert.equal(await index.count(), 0)
  assert.equal(reads, 2)
})

test('DN-013: hiding times keeps confirmed dates in a mixed long record preview', async t => {
  const preview = [
    {time:'2028-02-27T08:10:00.000', text:'甲'},
    {time:'2028-02-28T09:00:00.000Z', text:'乙'},
    {time:'2028-02-29T10:20:43.123456', text:'丙'},
  ]
  let reads = 0
  const page = await fixture(t, {
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics:[{id:'a', title:'观察', months:[
        {month:'2028-02', days:3, count:3, preview},
      ]}]}})
      return true
    },
  })
  const months = page.locator('[data-view=months]')
  const toggle = page.locator('#toggleAppendTime')
  const lines = page.locator('#records article p')
  const full = preview.map(p => p.time+' '+p.text)
  const dates = ['2028-02-27 甲', '乙', '2028-02-29 丙']
  await months.click()
  await lines.last().waitFor()
  assert.deepEqual(await lines.allInnerTexts(), full)
  await toggle.click()
  assert.deepEqual(await lines.allInnerTexts(), dates)
  assert.equal(await page.locator('#records h3').count(), 0)
  assert.equal(reads, 1)
  await page.locator('[data-view=diaries]').click()
  await months.click()
  await lines.last().waitFor()
  assert.deepEqual(await lines.allInnerTexts(), dates)
  await toggle.click()
  assert.deepEqual(await lines.allInnerTexts(), full)
  assert.equal(reads, 2)
})

test('DN-016: live refresh keeps the open quarter and keyboard target by topic and month', async t => {
  const topic = (id, keys) => ({id, title:'同名', months:keys.map(month => ({
    month, days:1, count:1, preview:[{time:month+'-01T08:00:00', text:id+' '+month}],
  }))})
  const a = topic('A', ['2027-01','2026-11'])
  let topics = [a, topic('B', ['2027-01','2026-11'])], socket, reads = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics}})
      return true
    },
  })
  await page.locator('[data-view=months]').click()
  const sections = page.locator('#records section')
  const original = sections.nth(1)
  await original.getByText('2026 年 · 季度索引').click()
  await page.keyboard.press('Tab')
  await page.keyboard.press('Enter')
  await page.keyboard.press('Tab')
  const focused = page.locator('#records button:focus')
  assert.equal(await focused.innerText(), '2026-11 预览')
  topics = [topic('B', ['2027-01','2026-12','2026-11']), a]
  socket.send(JSON.stringify({type:'welcome', epoch:'fixture', sequence:0}))
  const first = sections.first()
  await first.getByText('B 2026-12', {exact:false}).last().waitFor()
  assert.equal(await first.locator('details[open]').count(), 2)
  assert.equal(await sections.nth(1).locator('details[open]').count(), 0)
  assert.equal(await first.locator('button:focus').innerText(), '2026-11 预览')
  await page.keyboard.press('Enter')
  assert.match(await first.locator('article:focus').innerText(), /B 2026-11/)
  assert.equal(reads, 2)
  await first.getByText('2026-11 预览').focus()
  topics = [topic('B', ['2027-01','2026-12']), a]
  socket.send(JSON.stringify({type:'invalidate', epoch:'fixture', sequence:1}))
  await first.getByText(/B 2026-11/).waitFor({state:'detached'})
  assert.equal(await focused.count(), 0)
  assert.equal(await first.locator('details[open]').count(), 2)
  assert.equal(reads, 3)
})

async function reapproveDiary(t,phoneChanged,{editable=true}={}) {
  const original = {id:'a',title:'原日记',text:'手机正文',revision:'a'.repeat(64),editable:true}
  const updated = {...original,text:'手机新正文',revision:'c'.repeat(64),editable}
  const writes = [], reads = []
  let phone = original
  let approved = false, requests = 0, release
  const gate = new Promise(resolve => { release = resolve })
  const page = await fixture(t, {
    session: () => ({authorized:true,csrf:approved ? 'renewed' : 'initial'}),
    onSocket(ws) {
      if (!approved || !phoneChanged) return
      ws.send(JSON.stringify({type:'welcome',epoch:'fixture',sequence:1}))
      ws.send(JSON.stringify({type:'reset',epoch:'fixture',sequence:1,reason:'new_or_unknown_cursor'}))
    },
    diaries(route) {
      const items = [{id:'a',title:original.title,preview:phone.text,date:'2027-01-01'}]
      if (phone !== original) items.unshift({id:'b',title:original.title,preview:'同名另一篇',date:'2027-01-02'})
      return route.fulfill({json:{items}})
    },
    async handle(route,req,path) {
      if (path === '/api/diaries/a' && req.method() === 'GET') {
        reads.push(phone.revision)
        await route.fulfill({json:phone})
      } else if (path === '/api/diaries/a' && req.method() === 'PUT') {
        writes.push([req.headers()['x-moodiary-csrf'],req.postDataJSON()])
        if (writes.length === 1) {
          await gate
          await route.fulfill({status:401,json:{error:'pairing_required'}})
        } else if (req.postDataJSON().revision !== phone.revision) {
          await route.fulfill({status:409,json:{error:'stale_revision'}})
        } else await route.fulfill({json:{id:'a',revision:'b'.repeat(64)}})
      } else if (path === '/api/pair/request' && req.method() === 'POST') {
        requests++
        await route.fulfill({status:202,json:{id:'pair',code:'123456'}})
      } else if (path === '/api/pair/status' && req.method() === 'GET') {
        approved = true
        await route.fulfill({json:{state:'approved'}})
      } else return false
      return true
    },
  })
  const body = page.locator('#editText'), save = page.locator('#saveEntry')
  await page.locator('[data-diary-id=a]').click()
  await page.locator('#editStatus').filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('第一次输入')
  const pending = page.waitForRequest(r => r.method() === 'PUT')
  await save.click()
  await pending
  await body.fill('等待时的新输入')
  release()
  await page.waitForFunction(() => !document.querySelector('#saveEntry').disabled)
  assert.ok(await page.locator('#workspace').isHidden())
  assert.match(await page.locator('#pairState').innerText(),/重新连接.*未提交草稿/)
  await page.clock.runFor(5000)
  assert.deepEqual([requests,writes.length],[0,1])
  await page.locator('#pairButton').click()
  await page.locator('#pairState').filter({hasText:'123456'}).waitFor()
  if (phoneChanged) phone = updated
  await page.clock.runFor(2100)
  await page.locator('[data-diary-id=a][aria-current=true]').waitFor()
  await page.clock.runFor(5000)
  assert.equal(await body.inputValue(),'等待时的新输入')
  assert.deepEqual([requests,writes.length],[1,1])
  return {page,body,save,original,updated,writes,reads}
}

test('DN-191/DN-187: pairing_required during save returns to approval without resending the draft', async t => {
  const {page,body,save,original,writes} = await reapproveDiary(t,false)
  await save.click()
  await page.locator('#editStatus').filter({hasText:'已保存至手机'}).waitFor()
  const base = {title:original.title,revision:original.revision}
  assert.deepEqual(writes,[['initial',{...base,text:'第一次输入'}],['renewed',{...base,text:'等待时的新输入'}]])
})

test('DN-191/DN-187: reapproval detects a newer phone revision without rebinding the draft to a namesake', async t => {
  const {page,body,save,original,updated,writes,reads} = await reapproveDiary(t,true)
  const status = page.locator('#editStatus')
  await status.filter({hasText:'编辑冲突'}).waitFor()
  const current = page.locator('[data-diary-id=a][aria-current=true]')
  assert.equal(await page.locator('#records button.entry').first().getAttribute('data-diary-id'),'b')
  assert.ok((await current.innerText()).includes(updated.text))
  assert.equal(await body.inputValue(),'等待时的新输入')
  await body.fill('继续整理草稿')
  await page.clock.runFor(5000)
  assert.equal(writes.length,1)
  assert.match(await status.innerText(),/自动保存已暂停/)
  page.once('dialog',dialog => dialog.dismiss())
  await current.click()
  assert.equal(await body.inputValue(),'继续整理草稿')
  assert.deepEqual(reads,[original.revision,updated.revision])
  page.once('dialog',dialog => dialog.accept())
  await current.click()
  await status.filter({hasText:'已载入'}).waitFor()
  assert.equal(await body.inputValue(),updated.text)
  assert.deepEqual(reads,[original.revision,updated.revision,updated.revision])
  assert.equal(writes.length,1)
  await body.fill('基于手机新版编辑')
  await save.click()
  await status.filter({hasText:'已保存至手机'}).waitFor()
  assert.deepEqual(writes,[
    ['initial',{title:original.title,text:'第一次输入',revision:original.revision}],
    ['renewed',{title:updated.title,text:'基于手机新版编辑',revision:updated.revision}],
  ])
})

test('DN-191/DN-187: reapproval locks the unsaved draft when the phone reports a read-only diary', async t => {
  const {page,body,save,original,updated,writes,reads} = await reapproveDiary(t,true,{editable:false})
  const status = page.locator('#editStatus')
  await status.filter({hasText:/只读|编辑冲突/}).waitFor()
  const current = page.locator('[data-diary-id=a][aria-current=true]')
  await body.press('Control+s')
  await page.clock.runFor(3000)
  assert.equal(writes.length,1)
  assert.ok(await save.isDisabled())
  assert.match(await status.innerText(),/只读/)
  for (const field of [body,page.locator('#editTitle')]) {
    assert.ok(await field.isEnabled())
    assert.ok(!await field.isEditable())
  }
  page.once('dialog',dialog => dialog.dismiss())
  await current.click()
  assert.equal(await body.inputValue(),'等待时的新输入')
  assert.deepEqual(reads,[original.revision,updated.revision])
  page.once('dialog',dialog => dialog.accept())
  await current.click()
  await status.filter({hasText:'禁止编辑'}).waitFor()
  assert.equal(await body.inputValue(),updated.text)
  assert.deepEqual(reads,[original.revision,updated.revision,updated.revision])
  assert.ok(!await body.isEditable())
  assert.ok(await save.isDisabled())
  await body.press('Control+s')
  await page.clock.runFor(3000)
  assert.equal(writes.length,1)
})

for (const stalled of ['pair/request','session']) {
  test('DN-187/DN-191: recover a copyable unconfirmed draft after a stalled manual reconnect at '+stalled,
    {timeout:15000}, async t => {
    const original = {id:'a',title:'原日记',text:'原文',revision:'a'.repeat(64),editable:true}
    const draft = '仅本页的草稿\n第二行 📝'
    const sockets = [], writes = []
    let sessions = 0, lists = 0, requests = 0
    const page = await fixture(t, {
      onSocket: ws => sockets.push(ws),
      session: () => ++sessions === 2 ? {authorized:false} :
        {authorized:true,csrf:sessions === 1 ? 'initial' : 'renewed'},
      diaries(route) {
        lists++
        return route.fulfill({json:{items:[{id:original.id,title:original.title,preview:original.text,date:'2027-01-01'}]}})
      },
      async handle(route,req,path) {
        if (path === '/api/diaries/a' && req.method() === 'GET') {
          await route.fulfill({json:original})
        } else if (path === '/api/diaries/a' && req.method() === 'PUT') {
          writes.push([req.headers()['x-moodiary-csrf'],req.postDataJSON()])
          if (writes.length === 1) await route.abort('internetdisconnected')
          else await route.fulfill({json:{...original,text:draft,revision:'b'.repeat(64)}})
        } else if (path === '/api/pair/request' && req.method() === 'POST') {
          await route.fulfill({status:202,json:{id:'try'+requests,code:String(200000+requests)}})
        } else if (path === '/api/pair/status' && req.method() === 'GET') {
          await route.fulfill({json:{state:'approved'}})
        } else return false
        return true
      },
    })
    page.on('request',req => { if (new URL(req.url()).pathname === '/api/pair/request') requests++ })
    const body = page.locator('#editText'), status = page.locator('#editStatus')
    const connect = page.getByRole('button',{name:'请求连接'}), state = page.locator('#pairState')
    async function checkDraftCopy() {
      assert.match(await status.innerText(),/仅本浏览器未提交草稿.*未确认/)
      assert.doesNotMatch(await status.innerText(),/已保存/)
      assert.equal(await body.inputValue(),draft)
      await body.press('Control+a')
      await page.keyboard.press('Control+c')
      const scratch = await browser.newPage()
      try {
        await scratch.setContent('<textarea></textarea>')
        await scratch.locator('textarea').press('Control+v')
        assert.ok(await scratch.locator('textarea').inputValue() === draft)
      } finally { await scratch.close() }
    }
    await page.locator('[data-diary-id=a]').click()
    await status.filter({hasText:'已载入'}).waitFor()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    await body.fill(draft)
    await page.keyboard.press('Control+s')
    await status.filter({hasText:'仅本浏览器未提交草稿'}).waitFor()
    await checkDraftCopy()
    await sockets[0].close({code:1000})
    await connect.waitFor()
    let hold
    const pending = new Promise(resolve => { hold = resolve })
    await page.route('**/api/'+stalled,route => hold(route),{times:1})
    await connect.click()
    if (stalled === 'session') {
      await state.filter({hasText:'200001'}).waitFor()
      await page.clock.runFor(2100)
    }
    const late = await pending
    await page.clock.runFor(61000)
    assert.ok(await connect.isEnabled(),'the only way back to the draft is still disabled')
    assert.match(await state.innerText(),/超时.*重新/)
    assert.ok(await page.locator('#workspace').isHidden())
    assert.equal(await page.locator('#records').textContent(),'')
    assert.deepEqual([requests,lists,writes.length,sockets.length],[1,1,1,1])
    await connect.click()
    await state.filter({hasText:'200002'}).waitFor()
    await late.fulfill({json:stalled === 'session' ? {authorized:true,csrf:'late'} : {id:'old',code:'200001'}})
    await page.clock.runFor(1000)
    assert.match(await state.innerText(),/200002/)
    assert.ok(await page.locator('#workspace').isHidden())
    await page.clock.runFor(1100)
    await page.locator('[data-diary-id=a][aria-current=true]').waitFor()
    await page.clock.runFor(3000)
    await checkDraftCopy()
    assert.equal(writes.length,1)
    await page.locator('#saveEntry').click()
    await status.filter({hasText:'已保存至手机'}).waitFor()
    const payload = {title:original.title,text:draft,revision:original.revision}
    assert.deepEqual(writes,[['initial',payload],['renewed',payload]])
  })
}

test('DN-191: a stalled poll cannot keep an expired code or overwrite a manual retry', async t => {
  let requests = 0, checks = 0, release, finished
  const gate = new Promise(resolve => { release = resolve })
  const late = new Promise(resolve => { finished = resolve })
  const polls = []
  const page = await fixture(t, {
    session: () => ({authorized:++checks === 2, csrf:'fixture'}),
    diaries:[{id:'a',title:'批准后可见',preview:'合成',date:'2027-01-01'}],
    async handle(route,req,path) {
      if (path === '/api/pair/request' && req.method() === 'POST') {
        requests++
        await route.fulfill({status:202,json:{id:'attempt'+requests,code:String(100000+requests)}})
      } else if (path === '/api/pair/status' && req.method() === 'GET') {
        const id = new URL(req.url()).searchParams.get('id')
        polls.push(id)
        if (id === 'attempt1') {
          await gate
          await route.fulfill({status:410,json:{state:'expired'}})
          finished()
        } else await route.fulfill({json:{state:'approved'}})
      } else return false
      return true
    },
  })
  const button = page.locator('#pairButton'), state = page.locator('#pairState')
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await button.click()
  await state.filter({hasText:'100001'}).waitFor()
  const started = page.waitForRequest('**/api/pair/status?id=attempt1')
  await page.clock.runFor(2100)
  await started
  assert.ok(await button.isDisabled())
  await page.clock.runFor(60000)
  try {
    await state.filter({hasText:'等待手机确认超时'}).waitFor()
    assert.ok(await button.isEnabled(),'manual retry unavailable after the phone code lifetime')
    assert.doesNotMatch(await state.innerText(),/100001/)
    assert.equal(requests,1)
    await button.click()
    await state.filter({hasText:'100002'}).waitFor()
  } finally { release() }
  await late
  await page.clock.runFor(1000)
  assert.match(await state.innerText(),/100002/)
  assert.ok(await button.isDisabled())
  assert.ok(await page.locator('#workspace').isHidden())
  assert.equal(checks,1)
  await page.clock.runFor(1100)
  await page.getByText('批准后可见').waitFor()
  assert.deepEqual(polls,['attempt1','attempt2'])
  assert.deepEqual([requests,checks],[2,2])
})

test('DN-191: retire a consumed pairing code when approval yields no session, then retry manually', async t => {
  let checks = 0, requests = 0, polls = 0, reads = 0
  const page = await fixture(t, {
    session: () => ++checks === 3 ? {authorized:true, csrf:'fixture'} : {authorized:false},
    diaries:[{id:'a', title:'合成记录', preview:'正文', date:'2026-01-01'}],
    async handle(route, req, path) {
      if (path === '/api/pair/request' && req.method() === 'POST') {
        requests++
        await route.fulfill({status:202, json:{id:'pair'+requests, code:String(100000+requests)}})
      } else if (path === '/api/pair/status' && req.method() === 'GET') {
        polls++
        await route.fulfill({json:{state:'approved'}})
      } else return false
      return true
    },
  })
  page.on('request', req => { if (new URL(req.url()).pathname === '/api/diaries') reads++ })
  await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
  const request = page.getByRole('button', {name:'请求连接'})
  const state = page.locator('#pairState')
  await request.click()
  await state.filter({hasText:'100001'}).waitFor()
  await page.clock.runFor(2100)
  await page.locator('#pairButton:enabled').waitFor()
  assert.equal(await page.locator('#workspace').isHidden(), true)
  assert.doesNotMatch(await state.innerText(), /100001/)
  assert.match(await state.innerText(), /重新/)
  await page.clock.runFor(65000)
  assert.deepEqual([requests, polls, checks, reads], [1,1,2,0])
  await request.click()
  await state.filter({hasText:'100002'}).waitFor()
  await page.clock.runFor(2100)
  await page.getByText('合成记录').waitFor()
  assert.deepEqual([requests, polls, checks, reads], [2,2,3,1])
  assert.equal(await state.textContent(), '')
})

test('DN-015/DN-187: a duplicate month within one topic cannot hijack a pending jump', async t => {
  const month = (key,text) => ({month:key,days:1,count:1,
    preview:[{time:key+'-01T08:00:00',text}]})
  const jan = month('2027-01','一月')
  const dec = month('2026-12','原十二月')
  const other = {id:'a',title:'同名',months:[month('2026-12','另一主题')]}
  let months = [jan,dec], reads = 0
  const page = await fixture(t, {
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics:[other,{id:'b',title:'同名',months}]}})
      return true
    },
  })
  const refresh = page.locator('[data-view=months]')
  const records = page.locator('#records')
  const picker = records.locator('select[data-topic=b]')
  const selected = records.locator('article:focus')
  await refresh.click()
  await picker.selectOption('2026-12')
  const original = await picker.elementHandle()
  months = [jan,month('2026-12','错误预览'),dec]
  await refresh.click()
  await page.waitForFunction(el => !el.isConnected || document.querySelector('#records .notice'), original)
  await records.locator('[data-month-jump]').click()
  assert.match(await selected.innerText(), /原十二月/)
  assert.match(await records.locator('.notice').innerText(), /可能已过期/)
  assert.doesNotMatch(await records.innerText(), /错误预览/)

  months = [jan,month('2026-12','已更新十二月')]
  await refresh.click()
  await records.locator('.notice').waitFor({state:'detached'})
  assert.equal(await selected.getAttribute('data-topic'), 'b')
  assert.equal(await selected.getAttribute('data-month'), '2026-12')
  assert.match(await selected.innerText(), /已更新十二月/)
  assert.equal(await records.locator('article[data-month="2026-12"]').count(), 2)
  assert.equal(reads, 3)
})

test('DN-015: a pending month selection survives live refresh without jumping to a replacement', async t => {
  const topic = (id, keys) => ({id, title:'同名', months:keys.map(month => ({
    month, days:1, count:1, preview:[{time:month+'-01T08:00:00', text:id+' '+month}],
  }))})
  const a = topic('A', ['2027-01','2026-12'])
  let topics = [a, topic('B', ['2027-01','2026-12'])], reads = 0, socket
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics}})
      return true
    },
  })
  await page.locator('[data-view=months]').click()
  const sections = page.locator('#records section')
  await sections.nth(1).locator('select').focus()
  await page.keyboard.press('End')
  assert.equal(await sections.nth(1).locator('select').inputValue(), '2026-12')
  topics = [topic('B', ['2027-02','2027-01','2026-12']), a]
  socket.send(JSON.stringify({type:'welcome', epoch:'fixture', sequence:0}))
  const first = sections.first()
  const picker = first.locator('select')
  const jump = first.getByRole('button', {name:'跳转', exact:true})
  await first.getByText(/B 2027-02/).waitFor()
  assert.equal(await picker.inputValue(), '2026-12')
  assert.ok(await picker.evaluate(el => el === document.activeElement))
  assert.equal(await sections.nth(1).locator('select').inputValue(), '2027-01')
  await page.keyboard.press('Tab')
  topics = [topic('B', ['2027-03','2027-02','2027-01','2026-12']), a]
  socket.send(JSON.stringify({type:'invalidate', epoch:'fixture', sequence:1}))
  await first.getByText(/B 2027-03/).waitFor()
  assert.ok(await jump.evaluate(el => el === document.activeElement))
  await page.keyboard.press('Enter')
  assert.match(await first.locator('article:focus').innerText(), /B 2026-12/)
  await picker.selectOption('2027-02')
  await jump.focus()
  topics = [topic('B', ['2027-04','2027-03','2027-01']), a]
  socket.send(JSON.stringify({type:'invalidate', epoch:'fixture', sequence:2}))
  await first.getByText(/B 2027-04/).waitFor()
  assert.equal(await picker.inputValue(), '')
  assert.ok(await picker.evaluate(el => el === document.activeElement))
  assert.ok(await jump.isDisabled())
  await picker.selectOption('2027-01')
  await jump.click()
  assert.match(await first.locator('article:focus').innerText(), /B 2027-01/)
  assert.equal(reads, 4)
})

async function selectLastPreviewLine(page,body) {
  await body.focus()
  await page.keyboard.press('Control+End')
  await body.scrollIntoViewIfNeeded()
  await page.waitForFunction(() => {
    const el = document.querySelector('#editText')
    return el.scrollHeight-el.clientHeight-el.scrollTop <= 1
  })
  // Drag backwards across the last visible line of the read-only textarea.
  const point = await body.evaluate(el => {
    const rect = el.getBoundingClientRect()
    const style = getComputedStyle(el)
    return {x:rect.left+el.clientLeft+parseFloat(style.paddingLeft),
      y:rect.top+el.clientTop+el.clientHeight-parseFloat(style.paddingBottom)-parseFloat(style.fontSize)/2}
  })
  await page.mouse.move(point.x+120,point.y)
  await page.mouse.down()
  await page.mouse.move(point.x+1,point.y,{steps:10})
  await page.mouse.up()
}

for (const editable of [false,true]) {
  test('DN-184/DN-187: live recovery clears only the matching retry hint, editable='+editable, async t => {
    const diaries = ['a','b'].map(id => ({id,title:'同名',preview:id,date:'2027-01-01'}))
    let socket, sequence = 0
    const reads = []
    const page = await fixture(t, {
      diaries, onSocket: ws => { socket = ws },
      async handle(route,req,path) {
        if (req.method() !== 'GET' || !['/api/diaries/a','/api/diaries/b'].includes(path)) return false
        const id = path.split('/').pop()
        const attempt = reads.push(id)
        await route.fulfill([2,4].includes(attempt) ? {status:503,json:{error:'unavailable'}} :
          {json:{id,title:'同名',text:id+sequence,revision:String(attempt).repeat(64),editable}})
        return true
      },
    })
    const a = page.locator('[data-diary-id=a]'), b = page.locator('[data-diary-id=b]')
    const body = page.locator('#editText')
    const waitText = text => page.waitForFunction(value => document.querySelector('#editText').value === value,text)
    async function refreshA() {
      diaries.reverse()
      socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:++sequence,id:'a',kind:'updated'}))
      await waitText('a'+sequence)
      await page.waitForFunction(id => document.querySelector('#records button.entry')?.dataset.diaryId === id, diaries[0].id)
      assert.equal(await a.getAttribute('aria-current'),'true')
      assert.equal(await body.evaluate(el => el.readOnly),!editable)
    }
    await a.click()
    await waitText('a0')
    await a.press('Enter')
    await a.getByText(/打开失败，点击重试/).waitFor()
    assert.equal(await body.inputValue(),'a0')
    assert.doesNotMatch(await page.locator('#editStatus').innerText(),/删除|原日记不可用/)
    await refreshA()
    assert.equal(await a.locator('[data-read-state]').count(),0)

    await b.press('Enter')
    await b.getByText(/打开失败，点击重试/).waitFor()
    await refreshA()
    assert.match(await b.innerText(),/打开失败，点击重试/)
    await b.press('Enter')
    await waitText('b2')
    assert.equal(await b.getAttribute('aria-current'),'true')
    assert.deepEqual(reads,['a','a','a','b','a','b'])
  })
}

test('DN-184/DN-187: retry the original read-only preview outside the latest 200 without opening a namesake', async t => {
  const original = {id:'a',title:'同名',text:'原预览',revision:'a'.repeat(64),editable:false}
  const items = Array.from({length:200},(_,i) => ({
    id:'d'+i,title:'同名',preview:'摘要',date:'2027-01-02',
  }))
  const replies = [{json:original},{status:503,json:{error:'offline'}},
    {json:{...original,id:'d0',text:'另一篇',editable:true}},
    {json:{...original,text:'恢复后的预览',revision:'b'.repeat(64)}}]
  let socket, capped = false
  const reads = []
  const page = await fixture(t, {
    diaries:route => route.fulfill({json:{items:capped ? items :
      [...items.slice(1),{...items[0],id:'a',date:'2027-01-01'}]}}),
    onSocket:ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/a') return false
      reads.push(path)
      await route.fulfill(replies.shift())
      return true
    },
  })
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  const retry = page.getByRole('button',{name:'重试读取当前日记'})
  await page.locator('[data-diary-id=a]').click()
  await status.filter({hasText:'禁止编辑'}).waitFor()
  capped = true
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
  await page.locator('[data-diary-id=d0]').waitFor()
  await status.filter({hasText:/刷新失败.*旧内容/}).waitFor()
  assert.equal(await page.locator('[data-diary-id=a]').count(),0)
  assert.equal(await page.locator('#records button.entry').count(),200)
  assert.equal(await body.inputValue(),original.text)
  assert.ok(await retry.isVisible())
  const wrong = page.waitForResponse('**/api/diaries/a')
  await retry.press('Enter')
  await (await wrong).finished()
  await status.filter({hasText:/刷新失败.*旧内容/}).waitFor()
  assert.equal(await body.inputValue(),original.text)
  assert.ok(!await body.isEditable())
  await retry.click()
  await status.filter({hasText:/已从手机刷新正文.*只读/}).waitFor()
  assert.equal(await body.inputValue(),'恢复后的预览')
  assert.ok(!await body.isEditable())
  assert.ok(await page.locator('#saveEntry').isDisabled())
  assert.ok(await retry.isHidden())
  assert.equal(await page.locator('#records [aria-current=true]').count(),0)
  assert.deepEqual(reads,Array(4).fill('/api/diaries/a'))
})

test('DN-186: a draft can retry a notified phone revision independently of list and save results', async t => {
  const diary = {id:'a',title:'原题',text:'原文',revision:'a'.repeat(64),editable:true}
  const replies = [{json:diary},{status:503,json:{error:'offline'}},
    {json:{...diary,revision:null,text:'无法核对'}},{json:diary}]
  const writes = []
  let socket
  const page = await fixture(t, {
    diaries:[{id:'a',title:diary.title,preview:'摘要',date:'2027-01-01'}],
    onSocket:ws => { socket = ws },
    async handle(route,req,path) {
      if (path !== '/api/diaries/a') return false
      if (req.method() === 'GET' && replies.length) await route.fulfill(replies.shift())
      else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await route.fulfill({json:{id:'a',revision:'b'.repeat(64)}})
      } else return false
      return true
    },
  })
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  const check = page.locator('#liveReadState')
  const retry = page.getByRole('button',{name:'重试读取当前日记'})
  await page.locator('[data-diary-id=a]').click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('草稿')
  const failed = page.waitForResponse('**/api/diaries/a')
  const list = page.waitForResponse('**/api/diaries')
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
  await (await failed).finished()
  await page.clock.runFor(250)
  await (await list).finished()
  await page.locator('#lastSync').filter({hasText:'列表已刷新'}).waitFor()
  assert.ok(await retry.isVisible(),'a refreshed list does not confirm the current diary revision')
  assert.match(await check.innerText(),/读取失败.*未确认/)
  await body.fill('继续补写')
  await retry.press('Enter')
  await check.filter({hasText:/无法核对.*未知/}).waitFor()
  assert.doesNotMatch(await status.innerText(),/已保存|冲突|删除/)
  await retry.click()
  await check.filter({hasText:/已读取.*修订一致/}).waitFor()
  assert.ok(await retry.isHidden())
  assert.equal(await body.inputValue(),'继续补写')
  assert.match(await status.innerText(),/未保存/)
  assert.equal(replies.length,0)
  assert.deepEqual(writes,[])
  await page.locator('#saveEntry').click()
  await status.filter({hasText:'已保存至手机'}).waitFor()
  assert.deepEqual(writes,[{title:diary.title,text:'继续补写',revision:diary.revision}])
  assert.equal(await check.textContent(),'')
})

test('DN-186: a late manual phone check cannot clear a newer revision warning or replace input', async t => {
  const original = {id:'a',title:'日记',text:'原文',revision:'a'.repeat(64),editable:true}
  let socket, hold, reads = 0
  const retryRoute = new Promise(resolve => { hold = resolve })
  const page = await fixture(t, {
    diaries:[{id:'a',title:original.title,preview:'摘要',date:'2027-01-01'}],
    onSocket:ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/a') return false
      if (++reads === 1) await route.fulfill({json:original})
      else if (reads === 2) await route.fulfill({status:503,json:{error:'offline'}})
      else if (reads === 3) hold(route)
      else await route.fulfill({json:{...original,text:'手机改写',revision:'b'.repeat(64)}})
      return true
    },
  })
  const body = page.locator('#editText'), check = page.locator('#liveReadState')
  const notify = sequence => socket.send(JSON.stringify({
    type:'invalidate',epoch:'fixture',sequence,id:'a',kind:'updated',
  }))
  await page.locator('[data-diary-id=a]').click()
  await page.locator('#editStatus').filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('电脑草稿')
  notify(1)
  await page.getByRole('button',{name:'重试读取当前日记'}).click()
  const held = await retryRoute
  assert.match(await check.innerText(),/正在核对/)
  await body.fill('等待时的新输入')
  notify(2)
  await check.filter({hasText:/修订不同/}).waitFor()
  const late = page.waitForResponse('**/api/diaries/a')
  await held.fulfill({json:original})
  await (await late).finished()
  await page.clock.runFor(3000)
  assert.match(await check.innerText(),/修订不同/)
  assert.match(await page.locator('#editStatus').innerText(),/编辑冲突/)
  assert.equal(await body.inputValue(),'等待时的新输入')
  assert.equal(await page.locator('[aria-current=true]').getAttribute('data-diary-id'),'a')
  assert.equal(reads,4)
})

test('DN-186/DN-187: failed live editable refresh exposes stale text and retries the original diary', async t => {
  const diaries = ['a','b'].map(id => ({id,title:'同名',preview:id,date:'2027-01-01'}))
  let socket
  const reads = []
  const page = await fixture(t, {
    diaries, onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/a') return false
      const n = reads.push(path)
      await route.fulfill(n === 2 ? {status:503,json:{error:'unavailable'}} :
        {json:{id:'a',title:'同名',text:n === 1 ? '旧正文' : '手机新正文',revision:String(n).repeat(64),editable:true}})
      return true
    },
  })
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  const retry = page.getByRole('button',{name:'重试读取当前日记'})
  await page.locator('[data-diary-id=a]').click()
  await status.filter({hasText:'可安全编辑'}).waitFor()
  diaries.reverse()
  const failure = page.waitForResponse(r => r.url().endsWith('/api/diaries/a') && r.status() === 503)
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
  await (await failure).finished()
  await page.waitForFunction(() => document.querySelector("#records button.entry")?.dataset.diaryId === "b")
  await status.filter({hasText:/刷新失败.*旧内容/}).waitFor({timeout:3000})
  assert.equal(await body.inputValue(),'旧正文')
  assert.doesNotMatch(await status.innerText(),/可安全编辑|已删除|版本冲突/)
  await retry.click()
  await status.filter({hasText:'可安全编辑'}).waitFor()
  assert.equal(await body.inputValue(),'手机新正文')
  assert.equal(await retry.count(),0)
  assert.equal(await page.locator('[aria-current=true][data-diary-id]').getAttribute('data-diary-id'),'a')
  assert.deepEqual(reads,Array(3).fill('/api/diaries/a'))
})

test('DN-184/DN-187: manual recovery of a read-only diary keeps the unchanged reading passage', async t => {
  const original = {id:'a',title:'同名',text:'前文\n'.repeat(120)+'阅读位置',revision:'a'.repeat(64),editable:false}
  const appended = {...original,text:original.text+'\n手机补充'.repeat(40),revision:'b'.repeat(64)}
  const replies = [{json:original},{status:503,json:{error:'offline'}},{json:appended},
    {json:{...appended,text:'替换开头'+appended.text,revision:'c'.repeat(64)}}]
  let socket, reads = 0
  const page = await fixture(t, {
    diaries:['b','a'].map(id => ({id,title:'同名',preview:id,date:'2027-01-01'})),
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/a') return false
      await route.fulfill(replies[reads++])
      return true
    },
  })
  const row = page.locator('[data-diary-id=a]'), body = page.locator('#editText')
  const status = page.locator('#editStatus')
  await row.click()
  await status.filter({hasText:'禁止编辑'}).waitFor()
  await selectLastPreviewLine(page,body)
  const selection = () => body.evaluate(el => el.value.slice(el.selectionStart,el.selectionEnd))
  assert.equal(await selection(),'阅读位置')
  await page.waitForFunction(() => document.querySelector('#editText').scrollTop > 0)
  const offset = await body.evaluate(el => el.scrollTop)
  const refreshed = page.waitForResponse('**/api/diaries')
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
  await refreshed
  await status.filter({hasText:/刷新失败.*旧内容/}).waitFor()
  assert.equal(await body.inputValue(),original.text)
  assert.equal(await selection(),'阅读位置')
  await row.click()
  await status.filter({hasText:'禁止编辑'}).waitFor()
  assert.equal(await body.inputValue(),appended.text)
  assert.equal(await body.evaluate(el => el.scrollTop),offset)
  assert.equal(await selection(),'阅读位置')
  assert.equal(await row.getAttribute('aria-current'),'true')
  assert.ok(!await body.isEditable())
  await row.click()
  await page.waitForFunction(() => document.querySelector('#editText').value.startsWith('替换开头'))
  assert.equal(await selection(),'')
  assert.ok(await page.locator('#saveEntry').isDisabled())
  assert.equal(reads,4)
})

test('DN-187: read-only diary stays locked and keeps its viewport across phone updates and reset', async t => {
  const diaries = ['a','b'].map(id => ({id,title:'同名',preview:id,date:'2027-01-01'}))
  const text = '正文\n'.repeat(150)+'选中原文'
  let socket, sequence = 0, reply = {json:{id:'a', title:'同名', text, revision:'a'.repeat(64), editable:false}}
  const reads = []
  const page = await fixture(t, {
    diaries, onSocket: ws => { socket = ws },
    async handle(route, req, path) {
      if (req.method() !== 'GET' || !path.startsWith('/api/diaries/')) return false
      reads.push(path)
      await route.fulfill(reply)
      return true
    },
  })
  const body = page.locator('#editText')
  const status = page.locator('#editStatus')
  await page.locator('[data-diary-id=a]').click()
  await status.filter({hasText:'禁止编辑'}).waitFor()
  await selectLastPreviewLine(page,body)
  const selection = () => body.evaluate(el => [
    el.selectionStart,el.selectionEnd,el.selectionDirection,
    el.value.slice(el.selectionStart,el.selectionEnd),
  ])
  const selected = [text.length-4,text.length,'backward','选中原文']
  assert.deepEqual(await selection(),selected)
  const offset = await body.evaluate(el => el.scrollTop)
  async function notify(id, type='invalidate') {
    const refreshed = page.waitForResponse('**/api/diaries')
    socket.send(JSON.stringify({type, epoch:'fixture', sequence:++sequence, id, kind:'updated'}))
    await refreshed
  }
  await notify('b')
  assert.deepEqual(reads, ['/api/diaries/a'])
  reply = {status:503, json:{error:'offline'}}
  await notify('a')
  assert.equal(await body.inputValue(), text)
  await status.filter({hasText:/刷新失败.*旧内容/}).waitFor()
  await page.locator('#lastSync').filter({hasText:'列表已刷新'}).waitFor()
  reply = {json:{id:'b',title:'同名',text:'其他正文',revision:'d'.repeat(64),editable:false}}
  await notify('a')
  assert.equal(await body.inputValue(), text)
  assert.match(await status.innerText(), /刷新失败.*旧内容/)
  assert.deepEqual(await selection(),selected)
  reply = {json:{...reply.json,id:'a',title:'只改标题',text,revision:'e'.repeat(64)}}
  await notify('a')
  assert.equal(await page.locator('#editTitle').inputValue(),'只改标题')
  assert.deepEqual(await selection(),selected)
  reply = {json:{id:'a',title:'更新',text:text+'新内容',revision:'b'.repeat(64),editable:false}}
  await notify('a')
  assert.deepEqual(await selection(),selected)
  assert.equal(await body.inputValue(), text+'新内容')
  assert.equal(await page.locator('#editTitle').inputValue(), '更新')
  assert.equal(await body.evaluate(el => el.scrollTop), offset)
  assert.ok(await body.evaluate(el => el.readOnly && document.activeElement === el))
  assert.ok(await page.locator('#saveEntry').isDisabled())
  reply = {json:{...reply.json, text:text+'再次更新', revision:'c'.repeat(64),editable:true}}
  await notify('a','reset')
  assert.equal(await body.inputValue(), text+'再次更新')
  assert.ok(await body.evaluate(el => el.readOnly))
  assert.equal(await body.evaluate(el => el.scrollTop), offset)
  assert.match(await status.innerText(), /只读/)
  assert.deepEqual(await selection(),selected)
  // A later occurrence is not a safe replacement for the selected text.
  const changed = text.slice(0,-4)+'修改原文，选中原文'
  reply = {json:{...reply.json,text:changed,revision:'f'.repeat(64)}}
  await notify('a')
  assert.equal(await body.inputValue(),changed)
  assert.equal((await selection())[3],'')
  assert.ok(await body.evaluate(el => el.readOnly && document.activeElement === el))
  assert.equal(await body.evaluate(el => el.scrollTop),offset)
  await page.keyboard.press('Control+s')
  assert.ok(await page.locator('#saveEntry').isDisabled())
  assert.deepEqual(reads, Array(7).fill('/api/diaries/a'))
})

for (const source of ['month', 'quarter', 'day']) {
  test('DN-184: Shift+Tab returns to the original '+source+' index after a preview jump', async t => {
    const topic = id => ({id, title:'同名', months:['2027-01','2026-12','2026-11'].map(month => ({
      month, days:2, count:2, preview:[1,2].map(day => ({
        time:month+'-0'+day+'T08:00:00', text:id+' '+month+' '+day,
      })),
    }))})
    const topics = [topic('A'), topic('B')]
    let reads = 0, interrupted = false
    const page = await fixture(t, {
      async handle(route, req, path) {
        if (req.method() !== 'GET' || path !== '/api/months') return false
        reads++
        if (interrupted) await route.abort('connectionreset')
        else await route.fulfill({json:{topics}})
        return true
      },
    })
    const refresh = page.locator('[data-view=months]')
    await refresh.click()
    const section = page.locator('#records section').filter({hasText:'B 2026-12'})
    const row = section.locator('article[data-month="2026-12"]')
    let origin
    if (source === 'month') {
      await section.locator('select').selectOption('2026-12')
      origin = section.getByRole('button', {name:'跳转',exact:true})
    } else if (source === 'quarter') {
      await section.getByText('2026 年 · 季度索引').click()
      await section.getByText('第 4 季度').click()
      origin = section.getByRole('button', {name:'2026-12 预览'})
    } else {
      await row.locator('summary').click()
      origin = row.getByRole('button', {name:'2026-12-01'})
    }
    await origin.focus()
    await page.keyboard.press('Enter')
    const target = section.locator(source === 'day' ? 'h3:focus' : 'article:focus')
    assert.match(await target.innerText(), /2026-12/)
    await page.keyboard.press('Shift+Tab')
    assert.ok(await origin.evaluate(el => el === document.activeElement), await page.locator(':focus').innerText())
    assert.equal(reads, 1)
    await page.keyboard.press('Enter')
    topics.reverse()
    await refresh.click()
    await page.locator('#records section').first().getByText(/B 2026-12 1/).waitFor()
    assert.match(await target.innerText(), /2026-12/)
    await page.keyboard.press('Shift+Tab')
    assert.ok(await origin.evaluate(el => el === document.activeElement))
    assert.equal(reads, 2)

    if (source === 'day') return
    await page.keyboard.press('Enter')
    interrupted = true
    await refresh.click()
    await page.locator('#records .notice').filter({hasText:'可能已过期'}).waitFor()
    assert.match(await row.innerText(), /B 2026-12 1/)
    interrupted = false
    const december = topics[0].months[1]
    topics[0].months = [december]
    december.preview[0].text = 'B 2026-12 已重读'
    topics.reverse()
    await refresh.click()
    await target.filter({hasText:'B 2026-12 已重读'}).waitFor()
    assert.equal(await target.getAttribute('data-topic'),'B')
    assert.equal(await target.getAttribute('data-month'),'2026-12')
    assert.equal(await page.locator('#records .notice').count(),0)
    await page.keyboard.press('Shift+Tab')
    assert.ok(await origin.isVisible(), 'lost the original '+source+' return control')
    assert.ok(await origin.evaluate(el => el === document.activeElement))
    assert.equal(reads,4)
  })
}

test('DN-184/DN-187: keyboard New starts at the title and saves one distinct diary after ACK', async t => {
  const original = {id:'a',title:'同名',text:'原正文',editable:true,revision:'a'.repeat(64)}
  const items = [{id:'a',title:original.title,preview:original.text,date:'2027-01-01'}]
  const posts = []
  let release
  const gate = new Promise(resolve => { release = resolve })
  const page = await fixture(t, {
    diaries:items,
    async handle(route,req,path) {
      if (path === '/api/diaries/a' && req.method() === 'GET') {
        await route.fulfill({json:original})
      } else if (path === '/api/diaries' && req.method() === 'POST') {
        const draft = req.postDataJSON()
        posts.push(draft)
        await gate
        items.unshift({id:draft.id,title:draft.title,preview:draft.text,date:'2027-01-02'})
        await route.fulfill({json:{id:draft.id,revision:'b'.repeat(64)}})
      } else return false
      return true
    },
  })
  const press = key => page.keyboard.press(key)
  async function tabTo(target,key='Tab') {
    await target.waitFor()
    for (let i=0; i<12; i++) {
      if (await target.evaluate(el => el === document.activeElement)) return
      await press(key)
    }
    assert.fail('Keyboard could not reach '+target)
  }
  const originalRow = page.locator('[data-diary-id=a]')
  await tabTo(originalRow)
  await press('Enter')
  await page.locator('[data-diary-id=a][aria-current=true]').waitFor()
  await tabTo(page.locator('#newEntry'),'Shift+Tab')
  await press('Enter')
  assert.equal(await page.locator(':focus').getAttribute('id'),'editTitle')
  await page.keyboard.insertText('同名')
  await press('Tab')
  assert.equal(await page.locator(':focus').getAttribute('id'),'editText')
  await page.keyboard.insertText('新正文')
  await press('Control+s')
  const status = page.locator('#editStatus')
  await status.filter({hasText:'正在保存'}).waitFor()
  assert.equal(await page.locator('#records [aria-current=true]').count(),0)
  // Starting another diary cannot discard a write already sent to the phone.
  const prompts = []
  page.on('dialog',dialog => {
    prompts.push(dialog.message())
    return dialog.accept()
  })
  try {
    await tabTo(page.locator('#newEntry'))
    await press('Enter')
    assert.deepEqual(prompts,[])
    assert.match(await status.innerText(),/正在保存.*新建/)
    assert.equal(await page.locator('#editText').inputValue(),'新正文')
  } finally { release() }
  await status.filter({hasText:'已保存至手机'}).waitFor()
  const current = page.locator('#records [aria-current=true]')
  await current.waitFor()
  const id = await current.getAttribute('data-diary-id')
  assert.ok(id && id !== original.id)
  assert.deepEqual(posts,[{id,title:'同名',text:'新正文'}])
  assert.match(await originalRow.innerText(),/原正文/)
  assert.match(await current.innerText(),/新正文/)
  await tabTo(page.locator('#newEntry'))
  await press('Enter')
  assert.equal(await page.locator(':focus').getAttribute('id'),'editTitle')
  assert.equal(await page.locator('#editText').inputValue(),'')
  assert.deepEqual(prompts,[])
  assert.equal(posts.length,1)
})

test('DN-184/DN-187: a failed manual refresh at a distant diary offers keyboard recovery by ID', async t => {
  const items = Array.from({length:200}, (_,i) => ({
    id:'entry-'+i,title:'同名',preview:'相同摘要',date:'2027-01-01',
  }))
  let release, lists = 0
  let gate = new Promise(resolve => { release = resolve })
  const reads = []
  const page = await fixture(t, {
    async diaries(route) {
      if (++lists === 2 || lists === 4) {
        await gate
        await route.fulfill({status:503,json:{error:'unavailable'}})
      } else await route.fulfill({json:{items:lists === 1 ? items : [...items].reverse()}})
    },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/entry-197') return false
      reads.push(path)
      await route.fulfill({json:{id:'entry-197',title:'同名',text:'原文',revision:'a'.repeat(64),editable:false}})
      return true
    },
  })
  const refresh = page.locator('[data-view=diaries]'), locate = page.locator('#locateDiary')
  const current = page.locator('[data-diary-id="entry-197"][aria-current=true]')
  const body = page.locator('#editText'), status = page.locator('#lastSync')
  await page.locator('[data-diary-id="entry-197"]').click()
  await page.locator('#editStatus').filter({hasText:'禁止编辑'}).waitFor()
  const pending = page.waitForRequest('**/api/diaries')
  await refresh.click()
  await pending
  await locate.press('Enter')
  assert.ok(await current.evaluate(el => el === document.activeElement))
  assert.ok((await status.boundingBox()).y < 0)
  release()
  await status.filter({hasText:'列表刷新失败'}).waitFor()
  assert.equal(await page.locator('#records button.entry[inert]').count(),200)
  assert.match(await page.locator('#records .notice[role=alert]').innerText(),/可能已过期/)
  assert.equal(await body.inputValue(),'原文')
  assert.ok(!await body.isEditable())
  assert.ok(await refresh.evaluate(el => el === document.activeElement))
  const box = await status.boundingBox()
  assert.ok(box.y >= 0 && box.y + box.height <= page.viewportSize().height)
  await page.keyboard.press('Enter')
  await status.filter({hasText:'列表已刷新'}).waitFor()
  assert.equal(await page.locator('#records .notice').count(),0)
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  assert.ok(await locate.evaluate(el => el === document.activeElement))
  await page.keyboard.press('Enter')
  assert.ok(await current.evaluate(el => el === document.activeElement))
  assert.equal(await page.locator('#records button.entry').nth(2).getAttribute('data-diary-id'),'entry-197')
  // The same failure must not steal focus if the reader returned to the body.
  const next = page.waitForRequest('**/api/diaries')
  gate = new Promise(resolve => { release = resolve })
  await refresh.click()
  await next
  await body.focus()
  release()
  await status.filter({hasText:'列表刷新失败'}).waitFor()
  assert.ok(await body.evaluate(el => el === document.activeElement))
  assert.equal(await body.inputValue(),'原文')
  assert.equal(lists,4)
  assert.deepEqual(reads,['/api/diaries/entry-197'])
})

test('DN-329: simple diary layouts share the selected draft, selection and pending phone save', async t => {
  const diaries = ['first','second'].map(id => ({id,title:'同名',preview:'摘要',date:'2027-01-01'}))
  const reads = [], writes = []
  let release
  const gate = new Promise(resolve => { release = resolve })
  const page = await fixture(t, {
    diaries,
    async handle(route, req, path) {
      if (!path.startsWith('/api/diaries/')) return false
      const id = path.split('/').pop()
      if (req.method() === 'GET') {
        reads.push(id)
        await route.fulfill({json:{id,title:'同名',text:'原文',revision:'a'.repeat(64),editable:true}})
      } else if (req.method() === 'PUT') {
        const data = req.postDataJSON()
        writes.push({id,...data})
        await gate
        await route.fulfill({json:{id,...data,revision:'b'.repeat(64),editable:true}})
      } else return false
      return true
    },
  })
  const nav = page.locator('nav'), list = page.locator('#records'), editor = page.locator('#editZone')
  const row = list.locator('[data-diary-id="second"]')
  await row.waitFor()
  const layouts = page.getByRole('group',{name:'工作台布局'})
  const mode = label => layouts.getByRole('button',{name:label})
  assert.equal(await layouts.count(), 1)
  assert.equal(await mode('三栏').getAttribute('aria-pressed'), 'true')
  const left = async el => (await el.boundingBox()).x
  assert.ok(await left(nav) < await left(list) && await left(list) < await left(editor))
  await mode('双栏').press('Enter')
  assert.equal(await left(nav), await left(list))
  assert.ok(await left(list) < await left(editor))
  await row.click()
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  await page.waitForFunction(() => document.querySelector('#editText').value === '原文')
  const original = await body.elementHandle()
  const text = '原文追加\n选中'
  await body.fill(text)
  await page.keyboard.press('Shift+ArrowLeft')
  await page.keyboard.press('Shift+ArrowLeft')
  await mode('专注').click()
  assert.ok(await nav.isHidden() && await list.isHidden())
  assert.ok(await original.evaluate(el => el === document.activeElement))
  assert.equal(await body.evaluate(el => el.value.slice(el.selectionStart,el.selectionEnd)), '选中')
  assert.match(await status.innerText(), /未保存/)
  assert.deepEqual(writes, [])
  const sending = page.waitForRequest(req => req.method() === 'PUT')
  await page.locator('#saveEntry').click()
  await sending
  await mode('三栏').click()
  assert.ok(await original.evaluate(el => el === document.querySelector('#editText')))
  assert.equal(await body.inputValue(), text)
  assert.match(await status.innerText(), /正在保存/)
  release()
  await status.filter({hasText:'已保存至手机'}).waitFor()
  await mode('专注').click()
  await page.locator('#locateDiary').press('Enter')
  assert.ok(await row.evaluate(el => el === document.activeElement))
  assert.equal(await mode('双栏').getAttribute('aria-pressed'), 'true')
  assert.deepEqual(reads, ['second'])
  assert.deepEqual(writes, [{id:'second',title:'同名',text,revision:'a'.repeat(64)}])
})

test('DN-184: open a distant diary into view and return without stealing focus on late reads', async t => {
  const diaries = Array.from({length:200}, (_, i) => ({
    id:'entry-'+i, title:'同名', preview:'相同摘要', date:'2027-01-01',
  }))
  const reads = []
  let release
  const gate = new Promise(resolve => { release = resolve })
  const page = await fixture(t, {
    diaries,
    async handle(route, req, path) {
      if (req.method() !== 'GET' || !path.startsWith('/api/diaries/')) return false
      const id = path.split('/').pop()
      reads.push(id)
      if (id === 'entry-198') await gate
      await route.fulfill({json:{id,title:'同名',text:'正文 '+id,revision:'a'.repeat(64),editable:id !== 'entry-197'}})
      return true
    },
  })
  const rows = page.locator('#records button.entry')
  const body = page.locator('#editText')
  const status = page.locator('#editStatus')
  await rows.nth(197).focus()
  assert.ok((await body.boundingBox()).y < 0)
  await page.keyboard.press('Enter')
  await status.filter({hasText:'禁止编辑'}).waitFor()
  assert.equal(await body.inputValue(), '正文 entry-197')
  const box = await body.boundingBox()
  assert.ok(box.y >= 0 && box.y + box.height <= page.viewportSize().height)
  assert.equal(await body.isEditable(), false)
  await page.keyboard.press('Tab')
  assert.equal(await page.locator(':focus').getAttribute('id'), 'locateDiary')
  await page.keyboard.press('Enter')
  assert.ok(await rows.nth(197).evaluate(el => el === document.activeElement))
  const pending = page.waitForRequest('**/api/diaries/entry-198')
  await page.keyboard.press('Tab')
  await page.keyboard.press('Enter')
  await pending
  await page.keyboard.press('Tab')
  release()
  await status.filter({hasText:'已载入'}).waitFor()
  assert.ok(await rows.nth(199).evaluate(el => el === document.activeElement))
  assert.ok((await body.boundingBox()).y < 0)
  await rows.nth(199).click()
  await page.waitForFunction(() => document.querySelector('#editText').value === '正文 entry-199')
  assert.ok((await body.boundingBox()).y >= 0)
  assert.ok(await body.isEditable())
  // At the start of the list the save controls can remain visible above
  // the first row even though the entire diary body has scrolled away.
  await page.locator('#newEntry').evaluate(el => el.scrollIntoView({block:'start'}))
  assert.ok(await body.evaluate(el => el.getBoundingClientRect().bottom <= 0))
  assert.ok(await page.locator('#saveEntry').evaluate(el => el.getBoundingClientRect().bottom > 0))
  await rows.first().click()
  await page.waitForFunction(() => document.querySelector('#editText').value === '正文 entry-0')
  const first = await body.boundingBox()
  assert.ok(first.y >= 0 && first.y + first.height <= page.viewportSize().height)
  assert.equal(await page.locator(':focus').getAttribute('id'),'editHeading')
  await page.keyboard.press('Tab')
  await page.keyboard.press('Enter')
  assert.ok(await rows.first().evaluate(el => el === document.activeElement))
  assert.deepEqual(reads, ['entry-197','entry-198','entry-199','entry-0'])
})

test('DN-184: a keyboard return survives reorder and offers refresh when its row leaves the latest 200', async t => {
  const diaries = Array.from({length:200}, (_,i) => ({
    id:'entry-'+i,title:'同名',preview:'相同摘要',date:'2027-01-01',
  }))
  const target = diaries[199]
  let socket, reads = 0
  const page = await fixture(t, {
    diaries, onSocket:ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/'+target.id) return false
      reads++
      await route.fulfill({json:{id:target.id,title:target.title,text:'目标正文',revision:'a'.repeat(64),editable:false}})
      return true
    },
  })
  const row = page.locator('[data-diary-id=entry-199]')
  const body = page.locator('#editText'), locate = page.locator('#locateDiary')
  const refresh = page.locator('[data-view=diaries]')
  const notify = sequence => socket.send(JSON.stringify({
    type:'invalidate',epoch:'fixture',sequence,id:'entry-0',kind:'updated',
  }))
  await row.focus()
  await page.keyboard.press('Enter')
  await page.locator('#editStatus').filter({hasText:'禁止编辑'}).waitFor()
  await body.focus()
  diaries.splice(150,0,diaries.pop())
  notify(1)
  await page.waitForFunction(() => document.querySelectorAll('#records button.entry')[150]?.dataset.diaryId === 'entry-199')
  await page.keyboard.press('Shift+Tab')
  assert.ok(await locate.evaluate(el => document.activeElement === el))
  await page.keyboard.press('Enter')
  assert.ok(await row.evaluate(el => document.activeElement === el))

  diaries[150] = {...target,id:'replacement'}
  notify(2)
  await page.locator('[data-diary-id=replacement]').waitFor()
  assert.ok(await refresh.evaluate(el => document.activeElement === el))
  assert.ok(await locate.isHidden())
  assert.match(await page.locator('#lastSync').innerText(),/不在当前列表/)
  assert.equal(await body.inputValue(),'目标正文')
  assert.ok(!await body.isEditable())
  diaries[150] = target
  await page.keyboard.press('Enter')
  await row.waitFor()
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  assert.ok(await locate.evaluate(el => document.activeElement === el))
  await page.keyboard.press('Enter')
  assert.ok(await row.evaluate(el => document.activeElement === el))
  assert.equal(await row.getAttribute('aria-current'),'true')
  assert.equal(reads,1)
})

test('DN-184: follow the activated diary across a live list rebuild during keyboard opening', async t => {
  const diaries = Array.from({length:60}, (_, i) => ({
    id:'entry-'+i, title:'同名', preview:'相同摘要', date:'2027-01-01',
  }))
  let socket, release
  const gate = new Promise(resolve => { release = resolve })
  let reads = 0
  const page = await fixture(t, {
    diaries, onSocket: ws => { socket = ws },
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/entry-59') return false
      reads++
      await gate
      await route.fulfill({json:{id:'entry-59',title:'同名',text:'目标正文',revision:'a'.repeat(64),editable:false}})
      return true
    },
  })
  const row = page.locator('[data-diary-id="entry-59"]')
  const body = page.locator('#editText')
  await row.focus()
  const pending = page.waitForRequest('**/api/diaries/entry-59')
  await page.keyboard.press('Enter')
  await pending
  diaries[0].preview = '手机已更新'
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,
    kind:'updated',id:'entry-0',source:'local'}))
  await page.locator('#records').getByText('手机已更新').waitFor()
  assert.ok(await row.evaluate(el => el === document.activeElement))
  assert.ok((await body.boundingBox()).y < 0)
  release()
  await page.locator('#editStatus').filter({hasText:'禁止编辑'}).waitFor()
  assert.equal(await body.inputValue(), '目标正文')
  assert.equal(await page.locator(':focus').getAttribute('id'), 'editHeading')
  const box = await body.boundingBox()
  assert.ok(box.y >= 0 && box.y + box.height <= page.viewportSize().height)
  assert.equal(reads, 1)
})

for (const interruption of ['simulated cache return','HTTP fails first','socket closes first']) {
 for (const mode of ['without draft','with draft','read-only preview']) {
  test('DN-186: '+interruption+' resumes an interrupted phone check '+mode, async t => {
    const draft = mode === 'with draft'
    const preview = mode === 'read-only preview'
    const prefix = preview ? '只读段落\n'.repeat(150) : ''
    const diary = {id:'a',title:'原日记',preview:'摘要',date:'2027-01-01'}
    const sockets = [], pending = []
    const requests = [0,1].map(() => new Promise(resolve => pending.push(resolve)))
    let reads = 0
    const version = key => ({json:{...diary,editable:!preview,text:prefix+'正文'+key,revision:key.repeat(64)}})
    const page = await fixture(t, {
      diaries:[diary], onSocket: ws => sockets.push(ws),
      async handle(route,req,path) {
        if (req.method() !== 'GET' || path !== '/api/diaries/a') return false
        if (++reads === 1) await route.fulfill(version('a'))
        else if (reads <= 3) pending[reads-2](route)
        else await route.fulfill(version('c'))
        return true
      },
    })
    const status = page.locator('#editStatus')
    const body = page.locator('#editText')
    await page.locator('[data-diary-id=a]').click()
    await status.filter({hasText:preview?'禁止编辑':'已载入'}).waitFor()
    let offset
    if (preview) {
      await body.press('Control+End')
      await page.waitForFunction(() => document.querySelector('#editText').scrollTop > 0)
      offset = await body.evaluate(el => el.scrollTop)
    }
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    if (draft) await body.fill('本机草稿')
    for (const sequence of [1,2]) {
      sockets[0].send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence,id:'a',kind:'updated'}))
      await requests[sequence-1]
    }
    const transition = type => page.evaluate(name =>
      window.dispatchEvent(new PageTransitionEvent(name,{persisted:true})),type)
    const finish = async (i,key) => {
      const route = await requests[i]
      const done = page.waitForEvent('requestfinished', req => req === route.request())
      await route.fulfill(version(key))
      await done
    }
    if (interruption === 'simulated cache return') {
      await transition('pagehide')
      await finish(1,'c')
      await transition('pageshow')
    } else {
      const abortRead = async () => {
        const route = await requests[1]
        const failed = page.waitForEvent('requestfailed', req => req === route.request())
        await route.abort('internetdisconnected')
        await failed
        await page.clock.runFor(50)
      }
      if (interruption === 'HTTP fails first') await abortRead()
      const session = page.waitForResponse('**/api/session')
      await sockets[0].close({code:1000})
      await page.locator('#conn').filter({hasText:'实时连接中断'}).waitFor()
      await (await session).finished()
      if (interruption === 'socket closes first') await abortRead()
    }
    await page.locator('#conn').filter({hasText:'已连接实时同步通道'}).waitFor()
    assert.equal(sockets.length,2)
    // Both notifications were already delivered. A current cursor has no replay.
    const url = new URL(sockets[1].url())
    const welcome = {epoch:'fixture',sequence:2}
    sockets[1].send(JSON.stringify({...welcome,type:'welcome'}))
    if (url.searchParams.get('epoch') !== welcome.epoch) {
      sockets[1].send(JSON.stringify({...welcome,type:'reset',reason:'new_or_unknown_cursor'}))
    } else assert.equal(url.searchParams.get('since'),'2')
    if (draft) await status.filter({hasText:'编辑冲突'}).waitFor()
    else await page.waitForFunction(text => document.querySelector('#editText').value === text,prefix+'正文c')
    await finish(0,'b')
    await page.clock.runFor(2500)
    assert.equal(await body.inputValue(),draft?'本机草稿':prefix+'正文c')
    if (preview) {
      assert.equal(await body.evaluate(el => el.scrollTop),offset)
      assert.ok(await body.evaluate(el => el.readOnly && !el.disabled))
      assert.ok(await page.locator('#saveEntry').isDisabled())
      assert.match(await status.innerText(),/已从手机刷新正文.*只读/)
    }
    if (draft) assert.match(await status.innerText(),/编辑冲突/)
    assert.equal(await page.locator('[aria-current=true]').getAttribute('data-diary-id'),'a')
    assert.equal(reads,4)
  })
 }
}

test('DN-187: history cache return rechecks session before restoring one live channel', async t => {
  const diaries = [{id:'a', title:'首次', date:'2027-01-01', preview:'合成'}]
  const sockets = []
  let checks = 0, reads = 0, resume
  const gate = new Promise(resolve => { resume = resolve })
  const page = await fixture(t, {
    diaries, onSocket: ws => sockets.push(ws),
    async session() {
      const check = ++checks
      if (check === 2) await gate
      return check <= 2 ? {authorized:true, csrf:'fixture'} : {authorized:false}
    },
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/lan-editor/') return false
      await route.fulfill({contentType:'text/html', body:'<meta charset=utf-8><p>合成目标页</p>'})
      return true
    },
  })
  await page.getByText('首次').waitFor()
  page.on('request', req => { if (new URL(req.url()).pathname === '/api/diaries') reads++ })
  await page.evaluate(() => {
    window.restores = 0
    window.addEventListener('pageshow', e => { if (e.persisted) window.restores++ })
  })
  const back = async count => {
    await page.getByText('合成目标页').waitFor()
    await page.goBack({waitUntil:'commit'})
    await page.waitForFunction(n => window.restores === n, count)
  }
  const workspace = page.locator('#workspace')
  await page.locator('a[href="/lan-editor/"]').click()
  await back(1)
  try {
    assert.ok(await workspace.isHidden())
    assert.deepEqual([sockets.length, reads], [1,0])
  } finally {
    resume()
  }
  await page.locator('#conn').filter({hasText:'已连接实时同步通道'}).waitFor()
  assert.deepEqual([checks, sockets.length, reads], [2,2,1])
  diaries[0].title = '手机已更新'
  sockets[1].send(JSON.stringify({type:'invalidate', epoch:'fixture', sequence:1}))
  await page.getByText('手机已更新').waitFor()
  await page.goForward({waitUntil:'commit'})
  await back(2)
  await page.locator('#pairState').filter({hasText:'请重新连接手机'}).waitFor()
  assert.ok(await workspace.isHidden())
  assert.equal(await page.locator('#records').innerText(), '')
  assert.deepEqual([checks, sockets.length, reads], [3,2,2])
})

for (const monthly of [false,true]) {
  test('DN-324: returning after a list failure restores only that category until retry, monthly='+monthly, async t => {
    const diaries = [{id:'a',title:'普通标题',preview:'普通摘要',date:'2027-01-01'}]
    const entry = {time:'2027-01-01T12:00:00',text:'长期预览'}
    const topics = [{id:'a',title:'长期主题',months:[{month:'2027-01',days:1,count:1,preview:[entry]}]}]
    const page = await fixture(t, {
      diaries,
      async handle(route,req,path) {
        if (req.method() !== 'GET' || path !== '/api/months') return false
        await route.fulfill({json:{topics}})
        return true
      },
    })
    await page.getByText('普通标题').waitFor()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    const body = page.locator('#editText'), list = page.locator('#records')
    await body.fill('尚未提交的输入')
    const diaryTab = page.locator('[data-view=diaries]'), monthTab = page.locator('[data-view=months]')
    const current = monthly ? monthTab : diaryTab, other = monthly ? diaryTab : monthTab
    const expected = monthly ? '长期预览' : '普通摘要', foreign = monthly ? '普通摘要' : '长期预览'
    if (monthly) await current.click()
    await list.getByText(expected).waitFor()
    await page.route(monthly ? '**/api/months' : '**/api/diaries', route => route.abort('connectionreset'), {times:2})
    await current.click()
    await list.locator('.notice').waitFor()
    await other.click()
    await list.getByText(foreign).waitFor()
    await current.click()
    await page.locator('#lastSync').filter({hasText:'刷新失败'}).waitFor()
    assert.ok((await list.innerText()).includes(expected))
    assert.ok(!(await list.innerText()).includes(foreign))
    assert.match(await list.locator('.notice').innerText(),monthly ? /可能已过期.*「长期记录」刷新/ : /可能已过期.*「普通日记」刷新/)
    if (monthly) assert.ok(await body.isHidden())
    else assert.equal(await list.locator('button.entry[inert]').count(),1)
    if (monthly) entry.text = '最新预览'
    else diaries[0].preview = '最新预览'
    await current.click()
    await list.getByText('最新预览').waitFor()
    assert.equal(await list.locator('.notice,[inert]').count(),0)
    if (monthly) await diaryTab.click()
    await body.waitFor()
    assert.equal(await body.inputValue(),'尚未提交的输入')
  })
}

test('DN-324/DN-191: reapproval cannot recover a previous session’s inactive category', async t => {
  let denied = false
  const page = await fixture(t, {
    diaries:route => route.fulfill(denied ? {status:403,json:{error:'pairing_required'}} : {json:{items:[]}}),
    async handle(route,req,path) {
      if (path === '/api/months' && req.method() === 'GET') {
        await route.fulfill({json:{topics:[{id:'a',title:'之前的主题',months:[]}]}})
      } else if (path === '/api/pair/request' && req.method() === 'POST') {
        await route.fulfill({status:202,json:{id:'pair',code:'123456'}})
      } else if (path === '/api/pair/status' && req.method() === 'GET') {
        denied = false
        await route.fulfill({json:{state:'approved'}})
      } else return false
      return true
    },
  })
  const months = page.locator('[data-view=months]')
  await months.click()
  await page.getByText('之前的主题').waitFor()
  denied = true
  await page.locator('[data-view=diaries]').click()
  await page.locator('#pairButton').click()
  await page.locator('#lastSync').filter({hasText:'普通日记列表已刷新'}).waitFor()
  await page.route('**/api/months',route => route.abort('connectionreset'),{times:1})
  await months.click()
  await page.locator('#lastSync').filter({hasText:'长期记录列表刷新失败'}).waitFor()
  assert.doesNotMatch(await page.locator('#records').textContent(),/之前的主题/)
})

test('DN-186/DN-324: reconnect restores usable diary rows when a creation notice outlives its list read', async t => {
  const original = {id:'a',title:'同名',preview:'原摘要',date:'2027-01-01'}
  const created = {...original,id:'b',preview:'新增摘要',date:'2027-01-02'}
  const sockets = [], details = []
  let reads = 0
  const page = await fixture(t, {
    onSocket: ws => sockets.push(ws),
    async diaries(route) {
      if (++reads === 3) return route.abort('internetdisconnected')
      return route.fulfill({json:{items:reads < 3 ? [original] : [created,original]}})
    },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/b') return false
      details.push(path)
      await route.fulfill({json:{...created,text:'新增正文',editable:true,revision:'b'.repeat(64)}})
      return true
    },
  })
  const connected = page.locator('#conn').filter({hasText:'已连接实时同步通道'})
  const rows = page.locator('#records button.entry')
  const notice = page.locator('#records .notice')
  await connected.waitFor()
  const first = await rows.first().elementHandle()
  const welcome = {type:'welcome',epoch:'fixture',sequence:0}
  sockets[0].send(JSON.stringify(welcome))
  sockets[0].send(JSON.stringify({...welcome,type:'reset',reason:'new_or_unknown_cursor'}))
  await first.waitForElementState('hidden')
  sockets[0].send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,kind:'created',id:'b',source:'local'}))
  await notice.filter({hasText:'可能已过期'}).waitFor()
  assert.equal(await rows.first().evaluate(el => el.inert),true)
  const session = page.waitForResponse('**/api/session')
  await sockets[0].close({code:1000})
  await (await session).finished()
  await connected.waitFor()
  assert.equal(sockets.length,2)
  // The phone already delivered sequence 1. No replay, reset or manual refresh follows.
  const cursor = new URL(sockets[1].url()).searchParams
  assert.equal(cursor.get('epoch'),'fixture')
  assert.equal(cursor.get('since'),'1')
  sockets[1].send(JSON.stringify({...welcome,sequence:1}))
  await notice.waitFor({state:'detached'})
  assert.deepEqual(await rows.evaluateAll(nodes => nodes.map(el => [el.dataset.diaryId,el.inert])),
    [['b',false],['a',false]])
  assert.deepEqual(details,[])
  await rows.filter({hasText:'新增摘要'}).click()
  await page.locator('#editStatus').filter({hasText:'已载入'}).waitFor()
  assert.equal(await page.locator('#editText').inputValue(),'新增正文')
  assert.equal(await page.locator('[aria-current=true]').getAttribute('data-diary-id'),'b')
  assert.deepEqual(details,['/api/diaries/b'])
  assert.equal(reads,4)
})

test('DN-187: manual list recovery keeps the draft and reports the live channel independently', async t => {
  const sockets = []
  const diaries = [{id:'a', title:'原列表', preview:'合成', date:'2027-01-01'}]
  const page = await fixture(t, {diaries, onSocket: ws => sockets.push(ws)})
  await page.getByText('原列表').waitFor()
  await page.getByText('已连接实时同步通道', {exact:true}).waitFor()
  await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
  const body = page.locator('#editText')
  const refresh = page.locator('[data-view=diaries]')
  const list = page.locator('#lastSync')
  const channel = page.locator('#conn')
  await body.fill('尚未提交的输入')
  const checked = page.waitForResponse('**/api/session')
  await sockets[0].close({code:1000})
  await (await checked).finished()
  await page.getByText(/实时连接中断/).waitFor()
  await page.route('**/api/diaries', route => route.abort('internetdisconnected'), {times:1})
  await refresh.click()
  await list.filter({hasText:'列表刷新失败'}).waitFor()
  await page.locator('#records .notice').waitFor()
  assert.equal(await body.inputValue(), '尚未提交的输入')
  diaries[0].title = '恢复后的列表'
  await refresh.click()
  await page.getByText('恢复后的列表').waitFor()
  assert.equal(await page.locator('#records .notice').count(), 0)
  assert.equal(sockets.length, 1)
  assert.match(await channel.innerText(), /实时连接中断/)
  assert.match(await list.innerText(), /列表已刷新/)
  assert.doesNotMatch(await list.innerText(), /已连接/)
  await page.clock.runFor(1200)
  await channel.filter({hasText:'已连接实时同步通道'}).waitFor()
  assert.equal(sockets.length, 2)
  assert.match(await list.innerText(), /列表已刷新/)
  assert.equal(await body.inputValue(), '尚未提交的输入')
  assert.doesNotMatch(await page.locator('#editStatus').innerText(), /已保存/)
})

test('DN-186/DN-187: phone date change moves the open legacy diary behind its namesake', async t => {
  const original = {id:'a',title:'同名',preview:'甲正文',date:'2026-03-01T09:12:13.456'}
  const sibling = {...original,id:'b',preview:'乙正文',date:'2026-02-28T09:12:13.456'}
  const moved = {...original,date:'2026-02-27T09:12:13.456'}
  let socket, changed = false, lists = 0, details = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async diaries(route) {
      lists++
      // The phone orders the list by diary time, not by last modification.
      await route.fulfill({json:{items:changed?[sibling,moved]:[original,sibling]}})
    },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/a') return false
      details++
      await route.fulfill({json:{id:original.id,title:original.title,text:original.preview,
        editable:false,revision:(changed?'c':'a').repeat(64)}})
      return true
    },
  })
  const rows = page.locator('#records button.entry')
  const current = page.locator('#records [aria-current=true]')
  await rows.first().click()
  await page.locator('#editStatus').filter({hasText:'禁止编辑'}).waitFor()
  assert.equal(await current.locator('time').innerText(),original.date)
  changed = true
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:original.id,kind:'updated'}))
  await page.locator('#editStatus').filter({hasText:'已从手机刷新正文'}).waitFor()
  await current.locator('time').filter({hasText:moved.date}).waitFor()
  assert.deepEqual(await rows.evaluateAll(nodes => nodes.map(row =>
    [row.dataset.diaryId,row.querySelector('time').textContent])),[[sibling.id,sibling.date],[original.id,moved.date]])
  await page.locator('#locateDiary').click()
  assert.ok(await rows.last().evaluate(row => row === document.activeElement))
  assert.equal(await current.getAttribute('data-diary-id'),original.id)
  assert.equal(await page.locator('#editText').inputValue(),original.preview)
  assert.equal(await page.locator('#editText').isEditable(),false)
  assert.ok(await page.locator('#saveEntry').isDisabled())
  assert.deepEqual([lists,details],[2,2])
})

test('DN-186/DN-187: phone rename to a namesake survives late list and previous diary reads', async t => {
  const a = {id:'a',title:'同名',text:'甲正文',editable:true,revision:'a'.repeat(64)}
  const b = {id:'b',title:'乙旧标题',text:'乙正文',editable:true,revision:'b'.repeat(64)}
  const previous = {...a,title:'甲旧标题',revision:'e'.repeat(64)}
  const renamed = {...b,title:a.title,revision:'c'.repeat(64)}
  const row = d => ({id:d.id,title:d.title,preview:d.text,date:'2027-01-01'})
  let socket, lists = 0, release
  const gate = new Promise(resolve => { release = resolve })
  const reads = [], writes = []
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async diaries(route) {
      const n = ++lists
      if (n === 2) await gate
      await route.fulfill({json:{items:(n === 1 ? [previous,b] : n === 2 ? [a,b] : [renamed,a]).map(row)}})
    },
    async handle(route,req,path) {
      if (req.method() === 'PUT' && path === '/api/diaries/b') {
        writes.push(req.postDataJSON())
        await route.fulfill({json:{id:b.id,revision:'d'.repeat(64)}})
        return true
      }
      if (req.method() !== 'GET' || !['/api/diaries/a','/api/diaries/b'].includes(path)) return false
      const id = path.slice(-1)
      reads.push(id)
      const version = reads.filter(value => value === id).length
      if (id === a.id && version === 2) await gate
      const versions = id === a.id ? [previous,a] : [b,renamed]
      await route.fulfill({json:versions[version-1]})
      return true
    },
  })
  const title = page.locator('#editTitle'), body = page.locator('#editText')
  const notify = (id,sequence) => socket.send(JSON.stringify({
    type:'invalidate',epoch:'fixture',sequence,id,kind:'updated',
  }))
  await page.locator('[data-diary-id=a]').click()
  await page.waitForFunction(() => document.querySelector('#editText').value === '甲正文')
  const oldDetail = page.waitForRequest('**/api/diaries/a')
  const oldList = page.waitForRequest('**/api/diaries')
  notify(a.id,1)
  const stale = await Promise.all([oldDetail,oldList])
  const finished = stale.map(request => page.waitForEvent('requestfinished', r => r === request))
  await page.locator('[data-diary-id=b]').click()
  await page.waitForFunction(() => document.querySelector('#editTitle').value === '乙旧标题')
  notify(b.id,2)
  const current = page.locator('#records button.entry:first-child[data-diary-id=b][aria-current=true]')
  await current.waitFor()
  await page.waitForFunction(() => document.querySelector('#editTitle').value === '同名')
  release()
  await Promise.all(finished)
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
  assert.deepEqual(await page.locator('#records strong').allTextContents(),['同名','同名'])
  assert.equal(await current.locator('span').innerText(),b.text)
  assert.equal(await title.inputValue(),renamed.title)
  assert.equal(await body.inputValue(),b.text)
  assert.deepEqual(reads,['a','a','b','b'])
  assert.deepEqual(writes,[])
  await body.fill('乙续写')
  await page.locator('#saveEntry').click()
  await page.locator('#editStatus').filter({hasText:'已保存至手机'}).waitFor()
  assert.deepEqual(writes,[{title:renamed.title,text:'乙续写',revision:renamed.revision}])
})

for (const editable of [true,false]) {
  test('DN-186: returning from long records keeps the in-flight phone rename, editable='+editable, async t => {
    const original = {id:'aaaaaaaa-1234-4567-8901-123456789012',title:'原标题',text:'原日记正文',
      revision:'a'.repeat(64),editable}
    const sibling = {id:'bbbbbbbb-1234-4567-8901-123456789012',title:'同名',text:'另一篇正文'}
    const renamed = {...original,title:sibling.title,revision:'b'.repeat(64)}
    const row = d => ({id:d.id,title:d.title,preview:d.text,date:'2027-01-01'})
    let socket, release, reads = 0, phone = original
    const gate = new Promise(resolve => { release = resolve })
    const writes = []
    const page = await fixture(t, {
      onSocket:ws => { socket = ws },
      diaries:route => route.fulfill({json:{items:[sibling,phone].map(row)}}),
      async handle(route,req,path) {
        if (path === '/api/months' && req.method() === 'GET') {
          await route.fulfill({json:{topics:[{id:'topic',title:'只读主题',months:[]}]}})
          return true
        }
        if (path !== '/api/diaries/'+original.id) return false
        if (req.method() === 'GET') {
          if (++reads === 2) await gate
          await route.fulfill({json:phone})
        } else if (editable && req.method() === 'PUT') {
          writes.push(req.postDataJSON())
          await route.fulfill({json:{id:original.id,revision:'c'.repeat(64)}})
        } else return false
        return true
      },
    })
    const body = page.locator('#editText'), title = page.locator('#editTitle')
    const current = page.locator('[data-diary-id="'+original.id+'"][aria-current=true]')
    await page.getByText(original.title,{exact:true}).click()
    await current.waitFor()
    assert.equal(await title.inputValue(),original.title)
    await page.locator('[data-view=months]').click()
    await page.getByText('只读主题',{exact:true}).waitFor()
    phone = renamed
    const request = page.waitForRequest('**/api/diaries/'+original.id)
    socket.send(JSON.stringify({type:'invalidate',kind:'updated',epoch:'fixture',sequence:1,id:original.id}))
    const pending = await request
    const finished = page.waitForEvent('requestfinished',req => req === pending)
    try {
      await page.locator('[data-view=diaries]').click()
      await current.locator('strong').filter({hasText:renamed.title}).waitFor()
      assert.equal(await page.locator('#records strong').count(),2)
    } finally {
      release()
    }
    await finished
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
    assert.equal(await title.inputValue(),renamed.title)
    assert.equal(await body.inputValue(),original.text)
    assert.equal(await body.isEditable(),editable)
    assert.equal(await page.locator('#saveEntry').isEnabled(),editable)
    await page.locator('#locateDiary').click()
    // A scheduled list refresh can replace the row between handle lookup and evaluation.
    // Read identity, uniqueness and focus together in the live DOM.
    const focusedRows = await page.evaluate(() =>
      Array.from(document.querySelectorAll('#records [aria-current=true]'),
        row => [row.dataset.diaryId,row === document.activeElement]))
    assert.deepEqual(focusedRows,[[original.id,true]])
    assert.equal(reads,2)
    assert.deepEqual(writes,[])
    if (editable) {
      await body.fill('原日记续写')
      await page.locator('#saveEntry').click()
      await page.locator('#editStatus').filter({hasText:'已保存至手机'}).waitFor()
      assert.deepEqual(writes,[{title:renamed.title,text:'原日记续写',revision:renamed.revision}])
    }
  })
}

test('DN-187: typing through a manual list reorder saves the latest draft only to the opened diary', async t => {
  const [a,b] = ['a','b'].map(id => ({id,title:'同名',preview:id,date:'2027-01-01'}))
  const revision = 'b'.repeat(64)
  const writes = []
  let lists = 0, reads = 0, release
  const gate = new Promise(resolve => { release = resolve })
  const page = await fixture(t, {
    async diaries(route) {
      if (++lists === 2) await gate
      await route.fulfill({json:{items:lists === 1 ? [a,b] : [b,a]}})
    },
    async handle(route,req,path) {
      if (path !== '/api/diaries/b') return false
      if (req.method() === 'GET') {
        reads++
        await route.fulfill({json:{id:b.id,title:b.title,text:'原文',revision,editable:true}})
      } else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await route.fulfill({json:{id:b.id,revision:'c'.repeat(64)}})
      } else return false
      return true
    },
  })
  const rows = page.locator('#records button.entry')
  const status = page.locator('#editStatus')
  const body = page.locator('#editText')
  await rows.nth(1).click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('草稿')
  const pending = page.waitForRequest('**/api/diaries')
  await page.locator('[data-view=diaries]').click()
  await pending
  await body.press('Control+End')
  await page.keyboard.insertText('，刷新期间续写')
  release()
  await page.locator('#records button.entry:first-child[data-diary-id=b][aria-current=true]').waitFor()
  assert.equal(await body.inputValue(), '草稿，刷新期间续写')
  assert.ok(await body.evaluate(el => el === document.activeElement))
  assert.match(await status.innerText(), /未保存/)
  assert.deepEqual(writes, [])
  await page.locator('#saveEntry').click()
  await status.filter({hasText:'已保存至手机'}).waitFor()
  await page.clock.runFor(3000)
  assert.equal(reads, 1)
  assert.deepEqual(writes, [{title:'同名',text:'草稿，刷新期间续写',revision}])
})

test('DN-187: distinguish the phone diary page limit from proof of more history', async t => {
  const source = Array.from({length:201}, (_, i) => ({
    id:'d'+i, title:'日记'+i, preview:'合成摘要', date:new Date(Date.UTC(2027,0,1-i)).toISOString(),
  }))
  // As in GET /api/diaries, only the most recent 200 items reach the browser.
  const diaries = source.slice(0,199)
  const page = await fixture(t, {diaries})
  const rows = page.locator('#records button.entry')
  const refresh = page.locator('[data-view=diaries]')
  const range = page.locator('#records').getByText(/最多显示.*200/)
  await rows.nth(198).waitFor()
  assert.equal(await range.count(), 0)
  let reads = 0
  page.on('request', req => { if (new URL(req.url()).pathname === '/api/diaries') reads++ })
  let message
  for (const size of [200,201]) {
    const phone = source.slice(0,size)
    diaries.splice(0,diaries.length,...phone.slice(0,200))
    const old = await rows.first().elementHandle()
    await refresh.click()
    await page.waitForFunction(el => !el.isConnected, old)
    assert.equal(await rows.count(), 200)
    assert.equal(await range.count(), 1)
    assert.equal(await rows.last().getAttribute('data-diary-id'), 'd199')
    const label = await range.innerText()
    assert.doesNotMatch(label, /还有更多|已显示全部|共 200/)
    if (size === 200) message = label
    else {
      assert.equal(phone.length - diaries.length, 1)
      assert.equal(label, message)
      assert.equal(await page.locator('[data-diary-id=d200]').count(), 0)
    }
  }
  await page.route('**/api/diaries', route => route.abort(), {times:1})
  await refresh.click()
  await page.locator('#records .notice').waitFor()
  assert.equal(await rows.count(), 200)
  assert.ok(await rows.first().evaluate(el => el.inert))
  diaries.length = 0
  await refresh.click()
  await rows.first().waitFor({state:'detached'})
  assert.equal(await range.count(), 0)
  assert.equal(await page.locator('#records .notice').count(), 0)
  assert.match(await page.locator('#lastSync').innerText(), /列表已刷新/)
  assert.equal(reads, 4)
})

test('DN-187: duplicate diary IDs cannot redirect the current marker to a different preview', async t => {
  const a = {id:'a',title:'同名',preview:'原文甲',date:'2027-01-01'}
  const b = {...a,id:'b',preview:'原文乙'}
  const diaries = [a,b]
  const reads = []
  const page = await fixture(t, {
    diaries,
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/a') return false
      reads.push(path)
      await route.fulfill({json:{id:a.id,title:a.title,text:a.preview,revision:'a'.repeat(64),editable:false}})
      return true
    },
  })
  const refresh = page.locator('[data-view=diaries]')
  const current = page.locator('#records [aria-current=true]')
  await page.locator('[data-diary-id=a]').click()
  await current.waitFor()
  const original = await current.elementHandle()
  diaries.splice(0,2,{...b,id:'a'},a)
  await refresh.click()
  await page.waitForFunction(row => !row.isConnected || row.inert, original)
  assert.match(await current.innerText(), /原文甲/)
  assert.equal(await page.locator('#editText').inputValue(), a.preview)
  await page.locator('#records .notice').waitFor()
  assert.equal(await page.locator('#records .entry:not([inert])').count(), 0)
  assert.ok(await page.locator('#locateDiary').isHidden())

  diaries.splice(0,2,b,a)
  await refresh.click()
  await page.locator('#records .notice').waitFor({state:'detached'})
  await page.locator('#locateDiary').click()
  assert.equal(await page.locator(':focus').getAttribute('data-diary-id'), 'a')
  assert.match(await current.innerText(), /原文甲/)
  assert.deepEqual(reads, ['/api/diaries/a'])
})

test('DN-184: pending diary opens coalesce and failed reads retry on the same row', async t => {
  const diaries = ['a','b'].map(id => ({id,title:'同名',preview:'摘要',date:'2027-01-01'}))
  const reads = []
  let release, gate
  const page = await fixture(t, {
    diaries,
    async handle(route, req, path) {
      if (req.method() !== 'GET' || !path.startsWith('/api/diaries/')) return false
      const id = path.split('/').pop()
      const attempt = reads.push(id)
      if (id === 'a') await gate
      await route.fulfill(attempt === 1 ? {status:503,json:{error:'unavailable'}} :
        {json:{id,title:'同名',text:'正文 '+id,revision:'a'.repeat(64),editable:true}})
      return true
    },
  })
  const a = page.locator('[data-diary-id="a"]')
  const b = page.locator('[data-diary-id="b"]')
  const body = page.locator('#editText')
  async function startRead() {
    gate = new Promise(resolve => { release = resolve })
    const pending = page.waitForRequest('**/api/diaries/a')
    await a.press('Enter')
    await pending
  }
  async function finishRead() {
    const response = page.waitForResponse('**/api/diaries/a')
    release()
    await (await response).finished()
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
  }
  assert.equal(await page.locator('[aria-current=true]').count(), 0)
  await startRead()
  await a.press('Enter')
  await finishRead()
  assert.deepEqual(reads, ['a'])
  await a.filter({hasText:'重试'}).waitFor()
  assert.equal(await a.getAttribute('aria-current'), null)
  assert.equal(await body.inputValue(), '')
  await a.press('Enter')
  await page.locator('[data-diary-id=a][aria-current=true]').waitFor()
  assert.equal(await body.inputValue(), '正文 a')
  assert.doesNotMatch(await a.innerText(), /重试|正在读取/)

  await startRead()
  assert.equal(await a.getAttribute('aria-busy'), 'true')
  assert.match(await a.innerText(), /正在读取/)
  await b.click()
  await page.locator('[data-diary-id=b][aria-current=true]').waitFor()
  await finishRead()
  assert.equal(await body.inputValue(), '正文 b')
  await startRead()
  await body.fill('保留草稿')
  await finishRead()
  assert.equal(await body.inputValue(), '保留草稿')
  assert.equal(await b.getAttribute('aria-current'), 'true')
  assert.equal(await a.getAttribute('aria-busy'), null)
  assert.deepEqual(reads, ['a','a','a','b','a'])
})

test('DN-184/DN-187: a stalled diary open releases the selected row for retry without dropping the draft', {timeout:15000}, async t => {
  const diaries = ['a','b'].map(id => ({id,title:'同名',preview:id,date:'2027-01-01'}))
  const reads = []
  let held
  const pending = new Promise(resolve => { held = resolve })
  const page = await fixture(t, {
    diaries,
    async handle(route,req,path) {
      const item = diaries.find(d => path === '/api/diaries/'+d.id)
      if (!item || req.method() !== 'GET') return false
      reads.push(item.id)
      if (reads.length === 2) held(route)
      else await route.fulfill({json:{...item,editable:true,text:'正文 '+item.id,revision:item.id.repeat(64)}})
      return true
    },
  })
  const a = page.locator('[data-diary-id=a]'), b = page.locator('[data-diary-id=b]')
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  await a.press('Enter')
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('甲的未提交草稿')
  page.once('dialog',d => d.accept())
  await b.press('Enter')
  const late = await pending
  await page.clock.fastForward(29999)
  assert.equal(await b.getAttribute('aria-busy'),'true')
  await b.press('Enter')
  assert.deepEqual(reads,['a','b'])
  await page.clock.runFor(1001)
  assert.equal(await b.getAttribute('aria-busy'),null,await b.innerText())
  assert.match(await b.innerText(),/打开失败，点击重试/)
  assert.match(await status.innerText(),/超时.*草稿/)
  assert.doesNotMatch(await status.innerText(),/已删除|已保存/)
  assert.equal(await a.getAttribute('aria-current'),'true')
  assert.equal(await body.inputValue(),'甲的未提交草稿')
  page.once('dialog',d => d.dismiss())
  await b.press('Enter')
  assert.deepEqual(reads,['a','b'])
  assert.equal(await body.inputValue(),'甲的未提交草稿')
  page.once('dialog',d => d.accept())
  await b.press('Enter')
  await page.locator('[data-diary-id=b][aria-current=true]').waitFor()
  await late.fulfill({json:{...diaries[1],editable:true,text:'过时正文',revision:'c'.repeat(64)}})
  await page.clock.runFor(3000)
  assert.equal(await body.inputValue(),'正文 b')
  assert.doesNotMatch(await b.innerText(),/重试|正在读取/)
  assert.deepEqual(reads,['a','b','b'])
})

test('DN-186/DN-187: editing and saving the original diary keeps a failed switch retry on the selected ID', async t => {
  const diaries = ['a','b','c'].map(key => ({
    id:key.repeat(8)+'-1111-4111-8111-111111111111', title:'同名', preview:'原文', date:'2027-01-01',
  }))
  const [a,b] = diaries
  const reads = [], writes = []
  const page = await fixture(t, {
    diaries,
    async handle(route, req, path) {
      const item = diaries.find(d => path === '/api/diaries/'+d.id)
      if (!item) return false
      if (req.method() === 'GET') {
        reads.push(item.id)
        if (item === b && reads.length === 2) {
          // The HTTP server closes a failed detail read with an empty 500.
          await route.fulfill({status:500,body:''})
        } else {
          await route.fulfill({json:{id:item.id,title:item.title,text:item.preview,
            editable:true,revision:item.id[0].repeat(64)}})
        }
      } else if (req.method() === 'PUT') {
        const data = req.postDataJSON()
        writes.push({id:item.id,...data})
        item.preview = data.text
        // At the post-save refresh the two indistinguishable alternatives trade places.
        diaries.splice(1,2,diaries[2],diaries[1])
        await route.fulfill({json:{...data,id:item.id,revision:'d'.repeat(64)}})
      } else return false
      return true
    },
  })
  const rows = page.locator('#records button.entry')
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  const current = page.locator('#records [aria-current=true]')
  const retry = rows.filter({hasText:'打开失败，点击重试'})
  await rows.nth(0).click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('原日记的草稿')
  page.once('dialog', d => d.accept())
  await rows.nth(1).click()
  await status.filter({hasText:'打开失败'}).waitFor()
  const failure = await status.innerText()
  assert.doesNotMatch(failure,/已保存|已删除/)
  assert.equal(await current.getAttribute('data-diary-id'),a.id)
  assert.equal(await retry.getAttribute('data-diary-id'),b.id)
  assert.equal(await body.inputValue(),'原日记的草稿')
  assert.ok(await body.isEditable())
  assert.deepEqual(writes,[])
  await body.fill('原日记继续编辑')
  const retryTargets = () => retry.evaluateAll(rows => rows.map(row=>row.dataset.diaryId))
  const afterEdit = await retryTargets()
  await page.keyboard.press('Control+s')
  await status.filter({hasText:'已保存至手机'}).waitFor()
  await page.clock.runFor(2500)
  await page.locator('#records button.entry:last-child[data-diary-id="'+b.id+'"]').waitFor()
  assert.deepEqual(writes,[{id:a.id,title:a.title,text:'原日记继续编辑',revision:'a'.repeat(64)}])
  assert.equal(await current.getAttribute('data-diary-id'),a.id)
  assert.deepEqual([afterEdit,await retryTargets()],[[b.id],[b.id]])
  assert.match(failure,/当前内容不变|草稿仍保留/)
  await retry.press('Enter')
  await page.locator('#records [aria-current=true][data-diary-id="'+b.id+'"]').waitFor()
  assert.equal(await body.inputValue(),b.preview)
  assert.equal(await retry.count(),0)
  assert.match(await status.innerText(),/已载入/)
  assert.deepEqual(reads,[a.id,b.id,b.id])
  assert.equal(writes.length,1)
})

for (const event of ['invalidate','reset','switch reset']) {
  test('DN-187: a late diary read cannot undo a newer read-only phone version on '+event, async t => {
    const diary = {id:'a',title:'原记录',preview:'旧正文',date:'2027-01-01'}
    const switching = event === 'switch reset'
    const target = switching ? 'b' : 'a'
    let socket, release, reads = 0
    const gate = new Promise(resolve => { release = resolve })
    const page = await fixture(t, {
      diaries:switching?[diary,{...diary,id:target}]:[diary], onSocket: ws => { socket = ws },
      async handle(route,req,path) {
        if (req.method() !== 'GET' || !path.startsWith('/api/diaries/')) return false
        const id = path.split('/').pop()
        if (switching && id === 'a') {
          await route.fulfill({json:{id,title:diary.title,editable:true,text:'原记录',revision:'c'.repeat(64)}})
          return true
        }
        const attempt = ++reads
        if (attempt === (switching?1:2)) await gate
        const latest = attempt === (switching?2:3)
        await route.fulfill({json:{id,title:diary.title,editable:!latest,
          text:latest?'手机富文本预览':'旧正文',revision:(latest?'b':'a').repeat(64)}})
        return true
      },
    })
    const row = page.locator('[data-diary-id='+target+']')
    const body = page.locator('#editText')
    const status = page.locator('#editStatus')
    await page.locator('[data-diary-id=a]').click()
    await status.filter({hasText:'已载入'}).waitFor()
    assert.ok(await body.isEditable())
    const pending = page.waitForRequest('**/api/diaries/'+target)
    await row.click()
    const stale = await pending
    const finished = page.waitForEvent('requestfinished', req => req === stale)
    socket.send(JSON.stringify(event !== 'invalidate'
      ? {type:'reset',epoch:'fixture',sequence:1,reason:'new_or_unknown_cursor'}
      : {type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
    await status.filter({hasText:'禁止编辑'}).waitFor()
    assert.equal(await body.inputValue(),'手机富文本预览')
    release()
    await finished
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
    assert.equal(await body.inputValue(),'手机富文本预览')
    assert.equal(await body.isEditable(),false)
    assert.ok(await page.locator('#saveEntry').isDisabled())
    assert.equal(await row.getAttribute('aria-busy'),null)
    assert.equal(await row.getAttribute('aria-current'),'true')
    assert.equal(reads,switching?2:3)
  })
}

for (const missing of [true,false]) {
  test('DN-187: reconnect during switch keeps the original draft on target '+(missing?'absence':'read failure'), async t => {
    const diaries = ['a','b','c'].map(id => ({id,title:'同名',preview:id,date:'2027-01-01'}))
    let socket, release, targetReads = 0
    const gate = new Promise(resolve => { release = resolve })
    const page = await fixture(t, {
      diaries, onSocket: ws => { socket = ws },
      async handle(route,req,path) {
        if (req.method() !== 'GET' || !['/api/diaries/a','/api/diaries/b'].includes(path)) return false
        const id = path.slice(-1)
        if (id === 'b' && ++targetReads === 2) {
          await route.fulfill(missing ? {status:404,json:{error:'diary_not_found'}} :
            {status:503,json:{error:'temporary_failure'}})
          return true
        }
        if (id === 'b') await gate
        await route.fulfill({json:{id,title:'同名',text:id,revision:id.repeat(64),editable:true}})
        return true
      },
    })
    const body = page.locator('#editText')
    const target = page.locator('[data-diary-id=b]')
    const status = page.locator('#editStatus')
    await page.locator('[data-diary-id=a]').click()
    await status.filter({hasText:'已载入'}).waitFor()
    await page.clock.install()
    await body.fill('原日记未提交输入')
    page.once('dialog', dialog => dialog.accept())
    const pending = page.waitForRequest('**/api/diaries/b')
    await target.click()
    const stale = await pending
    const finished = page.waitForEvent('requestfinished', req => req === stale)
    await socket.close({code:1000})
    await page.locator('#conn').filter({hasText:'实时连接中断'}).waitFor()
    await page.locator('#conn').filter({hasText:'已连接实时同步通道'}).waitFor()
    socket.send(JSON.stringify({type:'reset',epoch:'fixture',sequence:1,reason:'replay_window_expired'}))
    await status.filter({hasText:'打开失败'}).waitFor()
    release()
    await finished
    await page.clock.runFor(2500)
    assert.equal(targetReads,2)
    assert.equal(await page.locator('[aria-current=true]').getAttribute('data-diary-id'),'a')
    assert.equal(await body.inputValue(),'原日记未提交输入')
    assert.ok(await body.isEditable())
    assert.equal(await target.getAttribute('aria-busy'),null)
    assert.equal((await target.innerText()).includes('重试'),!missing)
    if (missing) assert.match(await status.innerText(),/所选日记.*不可用.*当前内容不变/)
    else assert.doesNotMatch(await status.innerText(),/已删除|不可用|停止保存/)
  })
}

for (const scenario of ['updated','deleted','missing','draft','target update','target delete']) {
  test('DN-187: phone event during diary switch - '+scenario, async t => {
    const diaries = ['a','b'].map(id => ({id,title:'同名',preview:id,date:'2027-01-01'}))
    let socket, release
    const gate = new Promise(resolve => { release = resolve })
    const reads = []
    const page = await fixture(t, {
      diaries, onSocket: ws => { socket = ws },
      async handle(route, req, path) {
        if (req.method() !== 'GET' || !path.startsWith('/api/diaries/')) return false
        const id = path.split('/').pop()
        const attempt = reads.push(id)
        if (attempt === 2) await gate
        const missing = id === 'a' && attempt > 1 && scenario === 'missing'
        await route.fulfill(missing ? {status:404,json:{error:'diary_not_found'}} :
          {json:{id,title:'同名',text:id+attempt,revision:String(attempt).repeat(64),editable:true}})
        return true
      },
    })
    const body = page.locator('#editText')
    const status = page.locator('#editStatus')
    await page.locator('[data-diary-id=a]').click()
    await status.filter({hasText:'已载入'}).waitFor()
    const pending = page.waitForRequest('**/api/diaries/b')
    const first = page.waitForResponse('**/api/diaries/b')
    await page.locator('[data-diary-id=b]').click()
    await pending
    if (scenario === 'draft') await body.fill('原记录的新输入')
    const target = scenario.startsWith('target')
    const deleted = scenario === 'deleted' || scenario === 'target delete'
    const refresh = page.waitForResponse('**/api/diaries')
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,
      id:target?'b':'a',kind:deleted?'deleted':'updated'}))
    await refresh
    if (scenario === 'deleted' || scenario === 'missing') {
      await status.filter({hasText:'已停止保存'}).waitFor()
      assert.ok(await body.isDisabled())
    }
    if (scenario === 'target delete') await status.filter({hasText:'所选日记已在手机端删除'}).waitFor()
    if (scenario === 'target update') await page.locator('[data-diary-id=b][aria-current=true]').waitFor()
    if (scenario === 'draft') await status.filter({hasText:'编辑冲突'}).waitFor()
    release()
    await (await first).finished()
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
    const stay = scenario === 'draft' || scenario === 'target delete'
    assert.equal(await page.locator('[aria-current=true]').getAttribute('data-diary-id'), stay?'a':'b')
    assert.equal(await body.inputValue(), ({
      draft:'原记录的新输入','target delete':'a1','target update':'b3',
    })[scenario] || 'b2')
    assert.ok(await body.isEditable())
    assert.equal(await page.locator('[aria-busy=true]').count(), 0)
    assert.deepEqual(reads, deleted ? ['a','b'] : ['a','b',target?'b':'a'])
  })
}

test('DN-015/DN-186: earlier-day append keeps the reading offset when date headings regroup', async t => {
  const earlier = {time:'2027-01-04T09:00:00.000',text:'前一日'}
  const reading = {time:'2027-01-05T10:00:00.000',text:'今日正文\n'+'连续阅读\n'.repeat(90)}
  const month = {month:'2027-01',days:3,count:3,preview:[
    {time:'2027-01-01T08:00:00.000Z',text:'历史条目'},earlier,reading,
  ]}
  let socket, reads = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics:[{id:'a',title:'合成记录',months:[month]}]}})
      return true
    },
  })
  await page.locator('[data-view=months]').click()
  const article = page.locator('article[data-topic=a]')
  const line = article.locator('p').filter({hasText:'今日正文'})
  await article.locator('summary').click()
  await article.locator('[data-preview-day="2027-01-04"]').click()
  assert.equal(await line.getAttribute('data-day'),'2027-01-05')
  await page.mouse.wheel(0,Math.round((await line.boundingBox()).y + 450))
  await page.waitForFunction(() => document.querySelector('p[data-day="2027-01-05"]').getBoundingClientRect().top < -400)
  const before = (await line.boundingBox()).y

  // Only the latest three events are sent. The UTC entry drops out of the preview.
  month.preview = [earlier,{time:'2027-01-04T18:00:00.000',text:'补记\n'+'较早日期\n'.repeat(65)},reading]
  month.count++
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
  await article.locator('h3[data-day="2027-01-05"] + p').filter({hasText:'今日正文'}).waitFor()
  const after = (await line.boundingBox()).y
  assert.ok(Math.abs(after-before)<=1,'paragraph moved from '+before+' to '+after)
  assert.equal(await line.evaluate(p => document.elementFromPoint(innerWidth/2,innerHeight/2)?.closest('p')===p),true)
  assert.equal(reads,2)

  // Without block IDs two identical events cannot be distinguished.
  const scroll = await page.evaluate(() => scrollY)
  month.preview = [month.preview[1],reading,{...reading}]
  month.count++
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:2,id:'a',kind:'updated'}))
  await line.nth(1).waitFor()
  assert.equal(await page.evaluate(() => scrollY),scroll)
  assert.equal(reads,3)
})

test('DN-015: a live append keeps the visible preview paragraph at its reading offset', async t => {
  const entry = (hour, text) => ({time:'2027-01-01T'+hour+':00:00.000', text})
  const reading = entry('10', '阅读中\n'+'长段落\n'.repeat(80))
  const topic = (id, preview) => ({id,title:'同名',months:[{
    month:'2027-01',days:1,count:preview.length,preview,
  }]})
  const tail = entry('11','后文\n'.repeat(60))
  const a = topic('a',[entry('09','前文\n'.repeat(50)),reading,tail])
  const b = topic('b',[reading])
  let socket, reads = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics:[a,b]}})
      return true
    },
  })
  await page.locator('[data-view=months]').click()
  const line = page.locator('article[data-topic=a] p').filter({hasText:'阅读中'})
  await line.waitFor()
  await page.mouse.wheel(0, Math.round((await line.boundingBox()).y + 450))
  await page.waitForFunction(() => document.elementFromPoint(innerWidth/2,innerHeight/2)
    ?.closest('p')?.textContent.includes('阅读中'))
  const before = (await line.boundingBox()).y
  assert.ok(before < -400)
  async function append(hour) {
    const month = a.months[0]
    month.preview.shift()
    month.preview.push(entry(hour,'新增'+hour))
    month.count++
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:reads,id:'a',kind:'updated'}))
    await page.getByText('新增'+hour,{exact:false}).last().waitFor()
  }
  await append('12')
  const after = (await line.boundingBox()).y
  assert.ok(Math.abs(after-before) <= 1, 'paragraph moved from '+before+' to '+after)
  const scroll = await page.evaluate(() => scrollY)
  await append('13')
  assert.equal(await line.count(), 0)
  assert.equal(await page.evaluate(() => scrollY), scroll)
  assert.ok((await page.locator('article[data-topic=b] p').boundingBox()).y > page.viewportSize().height)
  assert.equal(reads, 3)
})

test('DN-187: invalid first diary revision keeps the new draft until a valid retry binds the update', async t => {
  const id = '11111111-2222-4333-8444-555555555555'
  const revision = '0123456789abcdef'.repeat(4)
  const writes = []
  let reads = 0
  const page = await fixture(t, {
    diaries:[{id,title:'手机标题',preview:'摘要',date:'2027-01-01'}],
    async handle(route,req,path) {
      if (path !== '/api/diaries/'+id) return false
      if (req.method() === 'GET') {
        const first = ++reads === 1
        await route.fulfill({json:{id,title:'手机标题',editable:true,
          text:first?'不可绑定的内容':'确认正文',revision:first?'x'+revision.slice(1):revision}})
      } else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await route.fulfill({json:{id,revision:'b'.repeat(64)}})
      } else return false
      return true
    },
  })
  const row = page.locator('[data-diary-id="'+id+'"]')
  const status = page.locator('#editStatus')
  const title = page.locator('#editTitle')
  const body = page.locator('#editText')
  await row.waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await title.fill('本地标题')
  await body.fill('尚未提交')
  page.once('dialog', d => d.accept())
  await row.click()
  await status.filter({hasText:'与请求不符'}).waitFor()
  await page.clock.runFor(3000)
  assert.equal(reads, 1)
  assert.deepEqual(writes, [])
  assert.match(await row.innerText(), /重试/)
  assert.equal(await row.getAttribute('aria-current'), null)
  assert.equal(await page.locator('#editHeading').innerText(), '新建普通日记')
  assert.equal(await title.inputValue(), '本地标题')
  assert.equal(await body.inputValue(), '尚未提交')

  page.once('dialog', d => d.accept())
  await row.click()
  await status.filter({hasText:'已载入'}).waitFor()
  assert.equal(reads, 2)
  assert.equal(await row.getAttribute('aria-current'), 'true')
  assert.equal(await body.inputValue(), '确认正文')
  await body.fill('确认后修改')
  await page.locator('#saveEntry').click()
  await status.filter({hasText:'已保存至手机'}).waitFor()
  assert.deepEqual(writes, [{title:'手机标题',text:'确认后修改',revision}])
})

test('DN-187: failed reopen keeps the draft and conflict visible until a valid phone read', async t => {
  const original = {id:'a',title:'同名',text:'原文',editable:true,revision:'a'.repeat(64)}
  const latest = {...original,text:'手机新版本',revision:'b'.repeat(64)}
  const reads = [
    {json:original},
    {status:503,json:{error:'offline'}},
    {json:{...latest,id:'b'}},
    {json:latest},
  ]
  const writes = []
  const page = await fixture(t, {
    diaries:[{id:'a',title:original.title,preview:original.text,date:'2027-01-01'}],
    async handle(route, req, path) {
      if (path !== '/api/diaries/a') return false
      if (req.method() === 'GET' && reads.length) {
        await route.fulfill(reads.shift())
      } else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await route.fulfill(writes.length === 1
          ? {status:409,json:{error:'stale_revision'}}
          : {json:{id:'a',revision:'c'.repeat(64)}})
      } else return false
      return true
    },
  })
  const row = page.locator('[data-diary-id=a]')
  const status = page.locator('#editStatus')
  const body = page.locator('#editText')
  const title = page.locator('#editTitle')
  await row.click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('待保存')
  await page.locator('#saveEntry').click()
  await status.filter({hasText:'编辑冲突'}).waitFor()
  for (const reason of ['offline','与请求不符']) {
    await title.fill('草稿标题')
    await body.fill('最新草稿 '+reason)
    page.once('dialog', d => d.accept())
    await row.click()
    await status.filter({hasText:reason}).waitFor()
    assert.match(await status.innerText(), /编辑冲突.*自动保存已暂停/)
    assert.match(await row.innerText(), /重试/)
    assert.equal(await title.inputValue(), '草稿标题')
    assert.equal(await body.inputValue(), '最新草稿 '+reason)
    await body.fill('继续输入')
    await page.clock.runFor(3000)
    assert.equal(writes.length, 1)
  }
  page.once('dialog', d => d.accept())
  await row.click()
  await status.filter({hasText:'已载入'}).waitFor()
  assert.equal(await body.inputValue(), latest.text)
  await body.fill('新版本上的修改')
  await page.clock.runFor(2200)
  await status.filter({hasText:'已保存至手机'}).waitFor()
  assert.equal(writes.length, 2)
  assert.deepEqual(writes[1], {title:latest.title,text:'新版本上的修改',revision:latest.revision})
})

test('DN-187: inspect phone content before discarding a conflicting browser draft', async t => {
  const original = {id:'a',title:'原题',text:'原文',editable:true,revision:'a'.repeat(64)}
  const phone = {...original,title:'手机标题',text:'<b>手机原文</b>\n第二段',revision:'b'.repeat(64)}
  const latest = {...phone,text:'再次修改',revision:'c'.repeat(64)}
  const reads = [
    {json:original}, {json:{...phone,id:'b',text:'其他日记'}},
    {json:phone}, {json:latest}, {json:latest},
  ]
  const writes = [], prompts = []
  const page = await fixture(t, {
    diaries:[{id:'a',title:original.title,preview:original.text,date:'2027-01-01'}],
    async handle(route,req,path) {
      if (path !== '/api/diaries/a') return false
      if (req.method() === 'GET' && reads.length) await route.fulfill(reads.shift())
      else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await route.fulfill({status:409,json:{error:'stale_revision'}})
      } else return false
      return true
    },
  })
  page.on('dialog',d => { prompts.push(d.message()); return d.accept() })
  const title = page.locator('#editTitle'), body = page.locator('#editText')
  const status = page.locator('#editStatus')
  const view = page.getByRole('button',{name:'查看手机内容（只读）'})
  const panel = page.getByRole('region',{name:'手机内容（只读）'})
  await page.locator('[data-diary-id=a]').click()
  await status.filter({hasText:'已载入'}).waitFor()
  assert.ok(await view.isHidden())
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await title.fill('电脑标题')
  await body.fill('电脑草稿')
  await page.locator('#saveEntry').click()
  await status.filter({hasText:'编辑冲突'}).waitFor()
  assert.ok(await view.isVisible(),'inspect without agreeing to discard the local draft')
  await view.press('Enter')
  await panel.getByText(/读取失败/).waitFor()
  assert.doesNotMatch(await panel.innerText(),/其他日记|手机标题/)
  await panel.getByRole('button',{name:'重试'}).click()
  await panel.getByText(phone.title,{exact:true}).waitFor()
  assert.equal(await panel.locator('p').last().textContent(),phone.text)
  assert.equal(await panel.locator('b,input,textarea,[contenteditable]').count(),0)
  await body.fill('继续编辑的草稿')
  await page.getByRole('button',{name:'收起手机内容'}).click()
  assert.ok(await panel.isHidden())
  await view.click()
  await panel.getByText(latest.text,{exact:true}).waitFor()
  await page.clock.runFor(3000)
  assert.equal(await title.inputValue(),'电脑标题')
  assert.equal(await body.inputValue(),'继续编辑的草稿')
  assert.match(await status.innerText(),/编辑冲突.*未提交草稿/)
  assert.deepEqual(prompts,[])
  assert.deepEqual(writes,[{title:'电脑标题',text:'电脑草稿',revision:original.revision}])
  await page.locator('#reloadConflict').click()
  await status.filter({hasText:'已载入'}).waitFor()
  assert.equal(prompts.length,1)
  assert.match(prompts[0],/放弃.*草稿/)
  assert.ok(await panel.isHidden() && await view.isHidden())
  assert.equal(await body.inputValue(),latest.text)
  assert.equal(reads.length,0)
  assert.equal(writes.length,1)
})

test('DN-187: phone inspection expires on a new phone edit and on revocation', async t => {
  const original = {id:'a',title:'日记',text:'原文',editable:true,revision:'a'.repeat(64)}
  const phone = {...original,text:'旧手机快照',revision:'b'.repeat(64)}
  const latest = {...phone,text:'新手机快照',revision:'c'.repeat(64)}
  let socket, reads = 0
  const page = await fixture(t,{
    diaries:[{id:'a',title:original.title,preview:original.text,date:'2027-01-01'}],
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (path !== '/api/diaries/a' || req.method() !== 'GET') return false
      reads++
      await route.fulfill({json:reads === 1 ? original : reads <= 3 ? phone : latest})
      return true
    },
  })
  await page.locator('[data-diary-id=a]').click()
  await page.locator('#editStatus').filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await page.locator('#editText').fill('我的草稿')
  const view = page.getByRole('button',{name:'查看手机内容（只读）'})
  const snapshot = page.locator('#phoneSnapshot')
  for (const [sequence,record] of [[1,phone],[2,latest]]) {
    const refresh = page.waitForResponse('**/api/diaries/a')
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence,id:'a',kind:'updated'}))
    await (await refresh).finished()
    await view.waitFor()
    assert.equal(await snapshot.textContent(),'')
    await view.click()
    await snapshot.getByText(record.text,{exact:true}).waitFor()
    assert.equal(await page.locator('#editText').inputValue(),'我的草稿')
  }
  await socket.close({code:1008,reason:'session revoked'})
  await page.locator('#pair').waitFor()
  assert.equal(await snapshot.textContent(),'')
  assert.equal(await page.locator('#editText').inputValue(),'我的草稿')
  assert.equal(reads,5)
})

test('DN-187: a conflicted draft can reopen its phone version beyond the latest 200', async t => {
  const original = {id:'a',title:'同名',text:'旧原文',editable:true,revision:'a'.repeat(64)}
  const latest = {...original,title:'手机标题',text:'手机新正文',revision:'b'.repeat(64)}
  const row = (id,day) => ({id,title:original.title,preview:id,date:new Date(Date.UTC(2027,0,day)).toISOString()})
  const items = Array.from({length:200},(_,i) => row(i === 199 ? original.id : 'd'+i,200-i))
  const writes = []
  let release
  const delay = new Promise(resolve => { release = resolve })
  let reads = 0
  const page = await fixture(t, {
    diaries:route => route.fulfill({json:{items:items.slice(0,200)}}),
    async handle(route,req,path) {
      if (path !== '/api/diaries/a') return false
      if (req.method() === 'GET') {
        reads++
        if (reads === 3) await delay
        await route.fulfill(reads === 2 ? {status:503,json:{error:'offline'}} :
          {json:reads === 1 ? original : latest})
      } else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await route.fulfill(writes.length === 1 ? {status:409,json:{error:'stale_revision'}} :
          {json:{id:original.id,revision:'c'.repeat(64)}})
      } else return false
      return true
    },
  })
  const title = page.locator('#editTitle'), body = page.locator('#editText')
  const status = page.locator('#editStatus')
  await page.locator('[data-diary-id=a]').click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('本页未提交')
  items.unshift(row('b',201))
  await page.getByRole('button',{name:'普通日记',exact:true}).click()
  await page.locator('[data-diary-id=b]').waitFor()
  assert.equal(await page.locator('#records button.entry').count(),200)
  assert.equal(await page.locator('[data-diary-id=a]').count(),0)
  await page.locator('#saveEntry').click()
  await status.filter({hasText:'编辑冲突'}).waitFor()
  const reload = page.getByRole('button',{name:/读取手机版本/})
  assert.ok(await reload.isVisible(),'the current diary must be recoverable without its list row')
  const prompts = []
  page.on('dialog',d => {
    prompts.push(d.message())
    return prompts.length === 1 ? d.dismiss() : d.accept()
  })
  await reload.press('Enter')
  assert.match(prompts[0],/草稿.*手机版本/)
  assert.equal(reads,1)
  assert.equal(await body.inputValue(),'本页未提交')
  await title.fill('本地标题')
  await reload.click()
  await status.filter({hasText:/打开失败.*编辑冲突/}).waitFor()
  await page.clock.runFor(3000)
  assert.equal(await title.inputValue(),'本地标题')
  assert.equal(await body.inputValue(),'本页未提交')
  assert.equal(writes.length,1)
  const pending = page.waitForRequest('**/api/diaries/a')
  const delayed = page.waitForResponse('**/api/diaries/a')
  await reload.click()
  await pending
  try {
    assert.ok(await reload.isDisabled())
    await body.fill('确认重读后又输入')
  } finally {
    release()
  }
  await (await delayed).finished()
  await page.clock.runFor(3000)
  assert.equal(await body.inputValue(),'确认重读后又输入')
  assert.match(await status.innerText(),/编辑冲突.*未提交草稿/)
  assert.equal(writes.length,1)
  await reload.click()
  await status.filter({hasText:'已载入'}).waitFor()
  assert.deepEqual([reads,prompts.length],[4,4])
  assert.ok(await reload.isHidden())
  assert.equal(await title.inputValue(),latest.title)
  assert.equal(await body.inputValue(),latest.text)
  assert.equal(await page.locator('#records [aria-current=true]').count(),0)
  await body.fill('根据新版本编辑')
  await page.clock.runFor(2200)
  await status.filter({hasText:'已保存至手机'}).waitFor()
  assert.deepEqual(writes,[
    {title:original.title,text:'本页未提交',revision:original.revision},
    {title:latest.title,text:'根据新版本编辑',revision:latest.revision},
  ])
})

test('DN-184: live preview refresh preserves a mouse selection only in unchanged original text', async t => {
  const entry = (hour,text) => ({time:'2027-01-01T'+hour+':00:00.000',text})
  const topic = id => ({id,title:'同名',months:[{month:'2027-01',days:1,count:2,
    preview:[entry('09','前文'),entry('10','开头 原文片段 结尾')]}]})
  const a = topic('a'), b = topic('b')
  let topics = [a,b], socket, reads = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics}})
      return true
    },
  })
  await page.locator('[data-view=months]').click()
  const line = page.locator('article[data-topic=a] p').filter({hasText:'原文片段'})
  await line.scrollIntoViewIfNeeded()
  const box = await line.evaluate(p => {
    const range = new Range()
    range.setStart(p.lastChild,3)
    range.setEnd(p.lastChild,7)
    const {left,right,top,height} = range.getBoundingClientRect()
    return {left,right,y:top+height/2}
  })
  await page.mouse.move(box.right-1,box.y)
  await page.mouse.down()
  await page.mouse.move(box.left+1,box.y,{steps:10})
  await page.mouse.up()
  const selected = () => page.evaluate(() => {
    const s = getSelection()
    return [s.toString(),s.anchorNode?.parentElement?.closest('article')?.dataset.topic,s.anchorOffset,s.focusOffset]
  })
  const expected = ['原文片段','a',7,3]
  assert.deepEqual(await selected(),expected)
  async function refresh(marker) {
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:reads,id:'a',kind:'updated'}))
    await page.locator('article[data-topic=a] p').filter({hasText:marker}).waitFor()
  }
  topics = [b,a]
  const month = a.months[0]
  month.preview.push(entry('11','刚追加'))
  month.count++
  await refresh('刚追加')
  assert.deepEqual(await selected(),expected)
  month.preview[1].text = '开头 已经修改 结尾'
  await refresh('已经修改')
  assert.equal((await selected())[0], '')
  // A forward selection spanning all three entries must also match in between.
  const lines = page.locator('article[data-topic=a] p')
  await lines.last().scrollIntoViewIfNeeded()
  const points = await lines.evaluateAll(nodes => [nodes[0],nodes[2]].map(p => {
    const range = new Range()
    range.selectNodeContents(p.lastChild)
    const {left,right,top,height} = range.getBoundingClientRect()
    return {left,right,y:top+height/2}
  }))
  await page.mouse.move(points[0].left+1,points[0].y)
  await page.mouse.down()
  await page.mouse.move(points[1].right-1,points[1].y,{steps:10})
  await page.mouse.up()
  const across = await selected()
  assert.match(across[0], /前文.*已经修改.*刚追加/s)
  topics = [a,b]
  await refresh('已经修改')
  await page.locator('#records article').first().filter({hasText:'刚追加'}).waitFor()
  assert.deepEqual(await selected(),across)
  month.preview[1].text = '中间段落变化'
  await refresh('中间段落变化')
  assert.equal((await selected())[0], '')
  assert.equal(reads,5)
})

for (const field of ['title','text']) {
  test('DN-187: IME composition stays local until confirmed in '+field, async t => {
    const writes = []
    const original = {id:'a',title:'标题',text:'正文',editable:true,revision:'a'.repeat(64)}
    const page = await fixture(t, {
      diaries:[{...original,preview:original.text,date:'2027-01-01'}],
      async handle(route, req, path) {
        if (path !== '/api/diaries/a') return false
        if (req.method() === 'GET') await route.fulfill({json:original})
        else if (req.method() === 'PUT') {
          writes.push(req.postDataJSON())
          if (writes.length === 1) await route.fulfill({json:{id:'a',revision:'b'.repeat(64)}})
          else if (writes.length === 2) await route.abort('internetdisconnected')
          else await route.fulfill({status:409,json:{error:'stale_revision'}})
        } else return false
        return true
      },
    })
    await page.locator('[data-diary-id=a]').click()
    const status = page.locator('#editStatus')
    await status.filter({hasText:'已载入'}).waitFor()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    const input = page.locator(field === 'title' ? '#editTitle' : '#editText')
    await input.press('End')
    // Chromium generates composition events. No native input method is required.
    const cdp = await page.context().newCDPSession(page)
    const compose = text => cdp.send('Input.imeSetComposition', {
      text,selectionStart:text.length,selectionEnd:text.length,
    })
    const waitIdle = async () => {
      await page.clock.runFor(2600)
      await page.waitForTimeout(100)
    }
    await compose('zhong')
    assert.equal(await input.inputValue(),original[field]+'zhong')
    await waitIdle()
    assert.deepEqual(writes,[])
    await page.keyboard.press('Control+s')
    await page.keyboard.press('Meta+s')
    await compose('')
    await waitIdle()
    assert.equal(await input.inputValue(),original[field])
    assert.deepEqual(writes,[])

    await page.keyboard.insertText('，')
    await compose('zhong')
    await waitIdle()
    assert.deepEqual(writes,[])
    await cdp.send('Input.insertText',{text:'中'})
    await waitIdle()
    await status.filter({hasText:'已保存至手机'}).waitFor()
    const confirmed = original[field]+'，中'
    assert.deepEqual(writes,[{title:original.title,text:original.text,revision:original.revision,[field]:confirmed}])
    await compose('wen')
    await cdp.send('Input.insertText',{text:'文'})
    await page.keyboard.press('Control+s')
    await status.filter({hasText:'仅本浏览器未提交草稿'}).waitFor()
    assert.equal(await input.inputValue(),confirmed+'文')
    assert.equal(writes[1].revision,'b'.repeat(64))
    await page.keyboard.press('Meta+s')
    await status.filter({hasText:'编辑冲突'}).waitFor()
    await compose('zi')
    await cdp.send('Input.insertText',{text:'字'})
    await waitIdle()
    assert.match(await status.innerText(),/编辑冲突/)
    assert.equal(await input.inputValue(),confirmed+'文字')
    assert.equal(writes.length,3)
  })
}

test('DN-187: create ACK during IME composition cannot save or requeue a cancelled candidate', async t => {
  const writes = []
  let release
  const gate = new Promise(resolve => { release = resolve })
  const page = await fixture(t, {
    async handle(route, req, path) {
      if (path !== '/api/diaries' || req.method() !== 'POST') return false
      const data = req.postDataJSON()
      writes.push(data)
      await gate
      await route.fulfill({json:{id:data.id,revision:'a'.repeat(64)}})
      return true
    },
  })
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  await body.fill('已确认')
  const sent = page.waitForRequest(req => req.method() === 'POST')
  await page.keyboard.press('Control+s')
  await sent
  const cdp = await page.context().newCDPSession(page)
  await cdp.send('Input.imeSetComposition',{text:'pin',selectionStart:3,selectionEnd:3})
  release()
  await page.locator('#editHeading').filter({hasText:'编辑普通日记'}).waitFor()
  assert.equal(await body.inputValue(),'已确认pin')
  assert.doesNotMatch(await status.innerText(),/已保存至手机/)
  await cdp.send('Input.imeSetComposition',{text:'',selectionStart:0,selectionEnd:0})
  await status.filter({hasText:'已保存至手机'}).waitFor()
  await page.waitForTimeout(2200)
  assert.equal(await body.inputValue(),'已确认')
  assert.equal(writes.length,1)
  assert.equal(writes[0].text,'已确认')
})

for (const field of ['title','text']) {
  test('DN-187: native undo and redo compare both fields to the last phone ACK - '+field, async t => {
    const original = {id:'a',title:'标题',text:'正文',editable:true,revision:'a'.repeat(64)}
    const writes = []
    let release
    const gate = new Promise(resolve => { release = resolve })
    const page = await fixture(t, {
      diaries:[{...original,preview:original.text,date:'2027-01-01'}],
      async handle(route, req, path) {
        if (path !== '/api/diaries/a') return false
        if (req.method() === 'GET') await route.fulfill({json:original})
        else if (req.method() === 'PUT') {
          writes.push(req.postDataJSON())
          if (writes.length === 1) {
            await gate
            await route.fulfill({json:{id:'a',revision:'b'.repeat(64)}})
          } else await route.fulfill({status:409,json:{error:'stale_revision'}})
        } else return false
        return true
      },
    })
    await page.locator('[data-diary-id=a]').click()
    const status = page.locator('#editStatus')
    await status.filter({hasText:'已载入'}).waitFor()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    const idle = async () => {
      await page.clock.runFor(2400)
      await page.waitForTimeout(100)
    }
    const input = page.locator(field === 'title' ? '#editTitle' : '#editText')
    const other = page.locator(field === 'title' ? '#editText' : '#editTitle')
    await input.press('End')
    await page.keyboard.type('X')
    await input.press('Control+z')
    assert.equal(await input.inputValue(),original[field])
    const undone = await status.innerText()
    await idle()
    assert.deepEqual(writes,[])
    assert.doesNotMatch(undone,/未保存|正在保存/)
    await input.press('Control+Shift+z')
    assert.equal(await input.inputValue(),original[field]+'X')
    assert.match(await status.innerText(),/未保存/)
    await idle()
    assert.equal(writes.length,1)
    assert.equal(writes[0][field],original[field]+'X')
    await input.press('Control+z')
    await input.press('Control+Shift+z')
    release()
    await status.filter({hasText:'已保存至手机'}).waitFor()
    await idle()
    assert.equal(writes.length,1)
    await input.press('Control+z')
    assert.match(await status.innerText(),/未保存/)
    await input.press('Control+Shift+z')
    assert.doesNotMatch(await status.innerText(),/未保存/)
    await other.press('End')
    await page.keyboard.type('Y')
    await input.press('End')
    await page.keyboard.type('Z')
    await input.press('Control+z')
    assert.equal(await input.inputValue(),original[field]+'X')
    assert.match(await status.innerText(),/未保存/)
    await idle()
    await status.filter({hasText:'编辑冲突'}).waitFor()
    assert.equal(writes[1].revision,'b'.repeat(64))
    assert.equal(writes[1][field === 'title' ? 'text' : 'title'],original[field === 'title' ? 'text' : 'title']+'Y')
    await other.press('Control+z')
    assert.equal(await other.inputValue(),original[field === 'title' ? 'text' : 'title'])
    await idle()
    assert.match(await status.innerText(),/编辑冲突/)
    assert.equal(writes.length,2)
  })
}

for (const field of ['title','text']) {
  test('DN-187: native undo stays within the selected diary - '+field, async t => {
    const entries = [
      {id:'a',title:'甲标题',text:'甲正文',revision:'a'.repeat(64),editable:true},
      {id:'b',title:'乙标题',text:'乙正文',revision:'b'.repeat(64),editable:true},
    ]
    const writes = []
    const page = await fixture(t, {
      diaries:entries.map(d => ({id:d.id,title:d.title,preview:d.text,date:'2027-01-01'})),
      async handle(route, req, path) {
        const diary = entries.find(d => path === '/api/diaries/'+d.id)
        if (!diary) return false
        if (req.method() === 'GET') await route.fulfill({json:diary})
        else if (req.method() === 'PUT') {
          writes.push([diary.id,req.postDataJSON()])
          await route.fulfill({json:{id:diary.id,revision:'c'.repeat(64)}})
        } else return false
        return true
      },
    })
    const input = page.locator(field === 'title' ? '#editTitle' : '#editText')
    const b = entries[1]
    await page.locator('[data-diary-id=a]').click()
    await page.locator('[data-diary-id=a][aria-current=true]').waitFor()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    // A's discarded edit happens to equal B. Setting .value alone may be a no-op.
    await input.press('Control+a')
    await page.keyboard.insertText(b[field])
    assert.equal(await input.inputValue(),b[field])
    page.once('dialog', d => d.dismiss())
    await page.locator('[data-diary-id=b]').click()
    assert.equal(await page.locator('[aria-current=true]').getAttribute('data-diary-id'),'a')
    assert.equal(await input.inputValue(),b[field])
    await input.press('Control+z')
    assert.equal(await input.inputValue(),entries[0][field])
    await input.press('Control+Shift+z')
    assert.equal(await input.inputValue(),b[field])
    page.once('dialog', d => d.accept())
    await page.locator('[data-diary-id=b]').click()
    await page.locator('[data-diary-id=b][aria-current=true]').waitFor()
    assert.ok(await page.locator('[data-diary-id=b]').evaluate(row => document.activeElement === row))
    await input.press('Control+z')
    assert.equal(await input.inputValue(),b[field])
    await page.clock.runFor(2400)
    assert.deepEqual(writes,[])
    await input.press('End')
    await page.keyboard.type('X')
    await input.press('Control+z')
    assert.equal(await input.inputValue(),b[field])
    await input.press('Control+Shift+z')
    assert.equal(await input.inputValue(),b[field]+'X')
    await page.clock.runFor(2400)
    await page.locator('#editStatus').filter({hasText:'已保存至手机'}).waitFor()
    assert.deepEqual(writes,[['b',{title:b.title,text:b.text,revision:b.revision,[field]:b[field]+'X'}]])

    await input.press('Control+a')
    await input.press('Backspace')
    page.once('dialog', d => d.accept())
    await page.locator('#newEntry').click()
    await input.press('Control+z')
    assert.equal(await input.inputValue(),'')
    assert.equal(await page.locator('[aria-current=true]').count(),0)
    await page.clock.runFor(2400)
    assert.equal(writes.length,1)
  })
}

test('DN-015: mixed preview navigation reaches only verified phone days in the chosen topic', async t => {
  const topic = id => ({id,title:'同名',months:[{
    month:'2028-02',days:3,count:3,preview:[
      {time:'2028-02-27T08:00:00.000',text:'前文\n'.repeat(70)},
      {time:'2028-02-28T09:00:00.000Z',text:'未知归属'},
      {time:'2028-02-29T10:00:00.123456',text:id+' 目标'},
    ],
  }]})
  let reads = 0
  const page = await fixture(t, {
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics:reads === 1 ? [topic('a'),topic('b')] : [topic('b'),topic('a')]}})
      return true
    },
  })
  const months = page.locator('[data-view=months]')
  await months.click()
  const row = page.locator('article[data-topic=b]')
  await row.waitFor()
  const buttons = row.locator('[data-preview-day]')
  assert.deepEqual(await buttons.allTextContents(),['2028-02-27','2028-02-29'])
  await page.locator('#toggleAppendTime').click()
  await row.locator('summary').click()
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  await page.keyboard.press('Enter')
  const target = row.locator('p:focus')
  assert.equal(await target.innerText(),'2028-02-29 b 目标')
  assert.equal(await row.locator('p').nth(1).innerText(),'未知归属')
  assert.ok((await target.boundingBox()).y < page.viewportSize().height)
  await months.click()
  await page.locator('#records section').first().locator('article[data-topic=b] p:focus').waitFor()
  assert.equal(await target.innerText(),'2028-02-29 b 目标')
  await page.keyboard.press('Shift+Tab')
  assert.ok(await buttons.last().evaluate(el => document.activeElement === el))
  await page.locator('#toggleAppendTime').click()
  await buttons.first().click()
  assert.match(await target.innerText(),/^2028-02-27T08:00:00.000 前文/)
  assert.equal(await row.locator('h3').count(),0)
  assert.equal(reads,2)
})

for (const mode of ['initial','remaining input','unknown ACK']) {
  test('DN-187: leave after native undo in a new diary - '+mode, async t => {
    const writes = []
    const page = await fixture(t, {
      async handle(route, req, path) {
        if (path !== '/api/diaries' || req.method() !== 'POST') return false
        writes.push(req.postDataJSON())
        await route.abort('internetdisconnected')
        return true
      },
    })
    await page.locator('#newEntry').click()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    const title = page.locator('#editTitle'), body = page.locator('#editText')
    const status = page.locator('#editStatus')
    const initial = await status.innerText()
    const remaining = mode === 'remaining input' ? ' ' : ''
    await title.click()
    await page.keyboard.insertText(remaining || 'Title')
    await body.click()
    await page.keyboard.insertText('Body')
    if (mode === 'unknown ACK') {
      await page.keyboard.press('Control+s')
      await status.filter({hasText:'未提交草稿'}).waitFor()
    }
    await body.press('Control+z')
    assert.equal(await body.inputValue(),'')
    assert.equal(await title.inputValue(),remaining || 'Title')
    if (!remaining) await title.press('Control+z')
    assert.equal(await title.inputValue(),remaining)
    await page.clock.runFor(2400)
    const message = await status.innerText()
    const dialogs = []
    page.on('dialog', async dialog => {
      dialogs.push(dialog.type())
      await dialog.accept()
    })
    await page.goto('about:blank')
    assert.deepEqual(dialogs,mode === 'initial' ? [] : ['beforeunload'])
    assert.equal(writes.length,mode === 'unknown ACK' ? 1 : 0)
    if (mode === 'initial') assert.equal(message,initial)
  })
}

test('DN-187: recover a failed first diary list and open the chosen ID without losing a draft', async t => {
  const items = ['a','b'].map(id => ({id,title:'同名',preview:id,date:'2027-01-01'}))
  let lists = 0, sockets = 0
  const details = []
  const page = await fixture(t, {
    diaries: route => ++lists === 1 ? route.abort('internetdisconnected') : route.fulfill({json:{items}}),
    onSocket: () => { sockets++ },
    async handle(route, req, path) {
      if (req.method() !== 'GET' || !path.startsWith('/api/diaries/')) return false
      const id = path.split('/').pop()
      details.push(id)
      await route.fulfill({json:{id,title:'同名',text:'原文 '+id,revision:'a'.repeat(64),editable:true}})
      return true
    },
  })
  const list = page.locator('#records'), channel = page.locator('#conn')
  await list.filter({hasText:'读取失败'}).waitFor()
  assert.match(await page.locator('#lastSync').innerText(),/列表刷新失败/)
  assert.doesNotMatch(await list.innerText(),/暂无|上次读取/)
  assert.equal(await list.locator('button').count(),0)
  await channel.filter({hasText:'已连接实时同步通道'}).waitFor()
  assert.equal(lists,1)
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  const body = page.locator('#editText')
  await body.fill('尚未提交')
  await page.locator('[data-view=diaries]').click()
  const target = list.locator('[data-diary-id=b]')
  await target.waitFor()
  assert.equal(await list.locator('button.entry').count(),2)
  assert.doesNotMatch(await list.innerText(),/读取失败/)
  assert.match(await page.locator('#lastSync').innerText(),/列表已刷新/)
  assert.equal(await body.inputValue(),'尚未提交')
  page.once('dialog', d => d.dismiss())
  await target.click()
  assert.deepEqual(details,[])
  assert.equal(await body.inputValue(),'尚未提交')
  page.once('dialog', d => d.accept())
  await target.press('Enter')
  await page.locator('#editStatus').filter({hasText:'已载入'}).waitFor()
  await page.clock.runFor(2500)
  assert.equal(await body.inputValue(),'原文 b')
  assert.equal(await target.getAttribute('aria-current'),'true')
  assert.deepEqual(details,['b'])
  assert.equal(lists,2)
  assert.equal(sockets,1)
  assert.match(await channel.innerText(),/已连接实时同步通道/)
})

test('DN-187: a pending first list cannot block live updates after manual refresh', async t => {
  let release, started, lists = 0, details = 0
  const gate = new Promise(resolve => { release = resolve })
  const requested = new Promise(resolve => { started = resolve })
  const sockets = []
  const page = await fixture(t, {
    async diaries(route) {
      const n = ++lists
      if (n === 1) {
        started()
        await gate
      }
      const id = n === 1 ? 'old' : 'b'
      await route.fulfill({json:{items:[{id,title:n === 3 ? '实时更新' : '同名',preview:id,date:'2027-01-01'}]}})
    },
    onSocket: ws => sockets.push(ws),
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/b') return false
      const updated = ++details > 1
      await route.fulfill({json:{id:'b',title:updated ? '实时更新' : '同名',text:updated ? '手机新正文' : '原文',
        revision:(updated ? 'b' : 'a').repeat(64),editable:true}})
      return true
    },
  })
  const target = page.locator('[data-diary-id=b]')
  try {
    await requested
    await page.locator('[data-view=diaries]').click()
    await target.click()
    await page.locator('#editStatus').filter({hasText:'已载入'}).waitFor()
    assert.equal(await page.locator('#editText').inputValue(),'原文')
    await page.locator('#conn').filter({hasText:'已连接实时同步通道'}).waitFor({timeout:1500})
    assert.equal(sockets.length,1)
    sockets[0].send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,kind:'updated',id:'b'}))
    await target.filter({hasText:'实时更新'}).waitFor()
    await page.waitForFunction(() => document.querySelector('#editText').value === '手机新正文')
    const stale = page.waitForResponse('**/api/diaries')
    release()
    await (await stale).finished()
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
    assert.equal(await page.locator('[data-diary-id=old]').count(),0)
    assert.equal(await target.getAttribute('aria-current'),'true')
    assert.equal(await page.locator('#editText').inputValue(),'手机新正文')
    assert.equal(sockets.length,1)
    assert.equal(lists,3)
    assert.equal(details,2)
  } finally {
    release()
  }
})

test('DN-015/DN-184: reading a namesake through topic reorder keeps the paragraph and keyboard return', async t => {
  const topics = ['a','b'].map(id => ({id,title:'同名',months:[{
    month:'2027-01',days:1,count:1,
    preview:[{time:'2027-01-03T11:00:00.000',text:'相同正文\n'.repeat(90)}],
  }]}))
  let socket, reads = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics}})
      return true
    },
  })
  await page.locator('[data-view=months]').click()
  const index = page.locator('#records > details')
  await index.locator('summary').click()
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  await page.keyboard.press('Enter')
  const heading = page.locator('#records section:has(article[data-topic=b]) h2')
  const line = page.locator('article[data-topic=b] p')
  assert.ok(await heading.evaluate(el => el === document.activeElement))
  await page.mouse.wheel(0,600)
  await page.waitForFunction(() => document.querySelector('article[data-topic=b] p').getBoundingClientRect().top < -300)
  const before = (await line.boundingBox()).y
  topics.reverse()
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
  await page.locator('#records section').first().locator('article[data-topic=b]').waitFor()
  assert.ok(Math.abs((await line.boundingBox()).y-before)<=1)
  assert.ok(await line.evaluate(p => document.elementFromPoint(innerWidth/2,innerHeight/2)?.closest('p')===p))
  assert.ok(await heading.evaluate(el => el === document.activeElement))
  await page.keyboard.press('Shift+Tab')
  assert.equal(await index.locator('button:focus').innerText(),'1. 同名')
  await page.keyboard.press('Enter')
  assert.ok(await heading.evaluate(el => el === document.activeElement))
  assert.equal(reads,2)
})

test('DN-184: live reorder keeps a pending long record jump by ID until Enter', async t => {
  const topic = id => ({id, title:'观察', months:[{
    month:'2026-12', days:1, count:1, preview:[{time:'2026-12-01T08:00:00', text:id}],
  }]})
  let topics = [topic('a'),topic('b')], socket, reads = 0
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/months') return false
      reads++
      await route.fulfill({json:{topics}})
      return true
    },
  })
  await page.locator('[data-view=months]').click()
  const index = page.locator('#records > details')
  await index.locator('summary').click()
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  assert.equal(await index.locator('button:focus').innerText(),'2. 观察')
  topics.reverse()
  socket.send(JSON.stringify({type:'welcome',epoch:'fixture',sequence:0}))
  await page.locator('#records section').first().locator('article[data-topic=b]').waitFor()
  assert.equal(await index.evaluate(el => el.open),true)
  assert.equal(await index.locator('button:focus').innerText(),'1. 观察')
  await page.keyboard.press('Enter')
  assert.equal(await page.locator('#records section:has(h2:focus) article').getAttribute('data-topic'),'b')

  // Native backward navigation lands on the last index item, a different namesake.
  await page.keyboard.press('Shift+Tab')
  assert.equal(await index.locator('button:focus').innerText(),'1. 观察')
  await page.keyboard.press('Enter')
  assert.equal(await page.locator('#records section:has(h2:focus) article').getAttribute('data-topic'),'b')
  assert.equal(reads,2)

  await index.locator('summary').focus()
  await page.keyboard.press('Tab')
  topics = [topic('c'),topic('a')]
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1}))
  await page.locator('article[data-topic=c]').waitFor()
  assert.equal(await index.locator('button:focus').count(),0)
  await page.keyboard.press('Enter')
  assert.equal(await page.locator('h2:focus').count(),0)
  assert.equal(reads,3)
})

test('DN-187: deletion of an open diary supersedes its delayed successful PUT and queued refresh', async t => {
  const original = {id:'a',title:'同名',text:'原文',editable:true,revision:'a'.repeat(64)}
  const diaries = ['a','b'].map(id => ({id,title:original.title,preview:id,date:'2027-01-01'}))
  const writes = []
  let socket, release, reads = 0
  const gate = new Promise(resolve => { release = resolve })
  const page = await fixture(t, {
    diaries, onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (path !== '/api/diaries/a') return false
      if (req.method() === 'GET') {
        reads++
        await route.fulfill({json:original})
      } else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await gate
        await route.fulfill({json:{id:original.id,revision:'b'.repeat(64)}})
      } else return false
      return true
    },
  })
  const body = page.locator('#editText'), title = page.locator('#editTitle')
  const status = page.locator('#editStatus'), save = page.locator('#saveEntry')
  await page.locator('[data-diary-id=a]').click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('已提交的版本')
  const pending = page.waitForRequest(r => r.method() === 'PUT')
  await save.click()
  const put = await pending
  await title.fill('后改标题')
  await body.fill('尚未提交的补写')
  // The phone committed the PUT, then deleted A before the HTTP response arrived.
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
  diaries.shift()
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:2,id:'a',kind:'deleted'}))
  await status.filter({hasText:'已在手机端删除'}).waitFor()
  const ack = page.waitForResponse(r => r.request() === put)
  release()
  const response = await ack
  assert.equal(response.status(),200)
  await response.finished()
  await page.clock.runFor(300)
  await page.locator('[data-diary-id=a]').waitFor({state:'detached'})
  await page.keyboard.press('Control+s')
  await page.clock.runFor(3000)
  assert.match(await status.innerText(), /已在手机端删除.*已停止保存/)
  assert.doesNotMatch(await status.innerText(), /已保存/)
  assert.equal(await title.inputValue(),'后改标题')
  assert.equal(await body.inputValue(),'尚未提交的补写')
  assert.equal(await title.isEditable(),false)
  assert.equal(await body.isEditable(),false)
  assert.ok(await save.isDisabled())
  assert.equal(await page.locator('[data-diary-id=b]').getAttribute('aria-current'),null)
  assert.equal(reads,1)
  assert.deepEqual(writes,[{title:original.title,text:'已提交的版本',revision:original.revision}])
})

for (const reset of [false,true]) for (const mode of ['newer phone edit','own update','newer phone edit with draft']) {
  test('DN-187: live update before the save ACK - '+(reset?'reset: ':'')+mode, async t => {
    const original = {id:'a',title:'合成日记',text:'原文',editable:true,revision:'a'.repeat(64)}
    const saved = {...original,text:'电脑提交',revision:'b'.repeat(64)}
    const phone = mode === 'own update' ? saved : {...saved,text:'手机后续修改',revision:'c'.repeat(64)}
    const draft = mode.endsWith('with draft')
    const writes = []
    let release, socket, reads = 0
    const gate = new Promise(resolve => { release = resolve })
    const page = await fixture(t, {
      diaries:[{id:'a',title:original.title,preview:'摘要',date:'2027-01-01'}],
      onSocket: ws => { socket = ws },
      async handle(route, req, path) {
        if (path !== '/api/diaries/a') return false
        if (req.method() === 'GET') {
          await route.fulfill({json:++reads === 1 ? original : phone})
          return true
        }
        if (req.method() !== 'PUT') return false
        writes.push(req.postDataJSON())
        if (writes.length === 1) await gate
        await route.fulfill({json:writes.length === 1 ? saved : {...phone,...writes[1],revision:'d'.repeat(64)}})
        return true
      },
    })
    const body = page.locator('#editText'), status = page.locator('#editStatus')
    await page.locator('[data-diary-id=a]').click()
    await status.filter({hasText:'已载入'}).waitFor()
    await body.fill(saved.text)
    const put = page.waitForRequest(r => r.method() === 'PUT')
    await page.locator('#saveEntry').click()
    await put
    if (draft) await body.fill('电脑继续写')
    if (reset) {
      const previous = socket
      await previous.close({code:1000})
      await page.locator('#conn').filter({hasText:'实时连接中断'}).waitFor()
      await page.locator('#conn').filter({hasText:'已连接实时同步通道'}).waitFor()
      assert.notEqual(socket,previous)
    }
    const refreshed = page.waitForResponse('**/api/diaries')
    socket.send(JSON.stringify(reset
      ? {type:'reset',epoch:'fixture',sequence:1,reason:'replay_window_expired'}
      : {type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
    await refreshed
    assert.doesNotMatch(await status.innerText(),/编辑冲突|已保存至手机/)
    assert.equal(reads,1)
    const checked = page.waitForResponse(r => r.request().method() === 'GET' && r.url().endsWith('/api/diaries/a'))
    release()
    await (await checked).finished()
    assert.equal(reads,2)
    if (draft) {
      await status.filter({hasText:'编辑冲突'}).waitFor()
      await page.waitForTimeout(2200)
      assert.equal(await body.inputValue(),'电脑继续写')
    } else {
      if (mode === 'own update') await status.filter({hasText:'已保存至手机'}).waitFor()
      else await page.waitForFunction(() => document.querySelector('#editText').value === '手机后续修改')
      assert.equal(await body.inputValue(),phone.text)
      assert.doesNotMatch(await status.innerText(),/编辑冲突/)
    }
    assert.equal(writes.length,1)
    assert.equal(writes[0].revision,original.revision)
    assert.equal(writes[0].text,saved.text)
    if (mode === 'newer phone edit') {
      await body.fill('继续编辑手机新版本')
      await page.locator('#saveEntry').click()
      await status.filter({hasText:'已保存至手机'}).waitFor()
      assert.equal(writes[1].revision,phone.revision)
    }
  })
}

test('DN-184/DN-187: undoing an over-limit paste restores the confirmed diary without a write or discard prompt', async t => {
  const text = ('中'.repeat(83)+'\n').repeat(799)+'中'.repeat(81)+'🚀'
  assert.equal(Buffer.byteLength(text),199997)
  const diary = {id:'a',title:'字节边界',text,editable:true,revision:'a'.repeat(64)}
  const page = await fixture(t, {
    diaries:[{id:diary.id,title:diary.title,preview:'合成',date:'2027-01-01'}],
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/a') return false
      await route.fulfill({json:diary})
      return true
    },
  })
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  const warning = page.locator('#lengthWarning')
  const writes = []
  page.on('request', req => { if (req.method() !== 'GET') writes.push(req.method()) })
  await page.locator('[data-diary-id=a]').click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  // Copy the final four-byte character from this synthetic diary.
  await body.press('Control+End')
  await page.keyboard.press('Shift+ArrowLeft')
  await page.keyboard.press('Control+c')
  await page.keyboard.press('Control+End')
  await page.keyboard.press('Control+v')
  assert.ok(await body.inputValue() === text+'🚀')
  assert.match(await warning.innerText(), /200001\/200000 字节/)
  await page.clock.runFor(2500)
  await body.press('Control+z')
  assert.ok(await body.inputValue() === text)
  assert.equal(await warning.textContent(),'')
  assert.match(await status.innerText(), /无待保存修改/)
  await page.clock.runFor(2500)
  assert.deepEqual(writes,[])
  const prompts = []
  page.on('dialog', async dialog => { prompts.push(dialog.type()); await dialog.dismiss() })
  await page.locator('#newEntry').click()
  assert.deepEqual(prompts,[])
  assert.equal(await body.inputValue(),'')
})

test('DN-184/DN-187: multiline plain-text paste replaces only the selected line and survives reload', async t => {
  const mixed = '中文与 English 👩🏽‍💻\n\n  第二段 📝\n末行🚀'
  const expected = '前文\n'+mixed+'\n后文'
  const source = {id:'11111111-2222-4333-8444-555555555551',title:'同名',text:mixed,
    editable:false,revision:'a'.repeat(64)}
  const target = {...source,id:'11111111-2222-4333-8444-555555555552',text:'前文\n要替换\n后文',
    editable:true,revision:'b'.repeat(64)}
  const reads = [], writes = []
  let saved = target
  const page = await fixture(t, {
    diaries:[source,target].map(({id,title}) => ({id,title,preview:'摘要',date:'2027-01-01'})),
    async handle(route,req,path) {
      if (req.method() === 'GET') {
        const diary = [source,saved].find(d => path === '/api/diaries/'+d.id)
        if (!diary) return false
        reads.push([diary.id,diary.revision])
        await route.fulfill({json:diary})
      } else if (req.method() === 'PUT' && path === '/api/diaries/'+target.id) {
        const data = req.postDataJSON()
        writes.push(data)
        saved = {...target,text:data.text,title:data.title,revision:'c'.repeat(64)}
        await route.fulfill({json:{id:saved.id,revision:saved.revision}})
      } else return false
      return true
    },
  })
  const row = id => page.locator('[data-diary-id="'+id+'"]')
  const body = page.locator('#editText')
  const status = page.locator('#editStatus')
  await row(source.id).click()
  await status.filter({hasText:'禁止编辑'}).waitFor()
  await body.press('Control+a')
  await page.keyboard.press('Control+c')
  await row(target.id).click()
  await status.filter({hasText:'已载入'}).waitFor()
  await body.press('Control+Home')
  await page.keyboard.press('ArrowDown')
  await page.keyboard.press('Shift+End')
  await page.keyboard.press('Control+v')
  assert.equal(await body.inputValue(),expected)
  await page.keyboard.press('Control+s')
  await status.filter({hasText:'已保存至手机'}).waitFor()
  await page.reload()
  await row(target.id).click()
  await status.filter({hasText:'已载入'}).waitFor()
  assert.equal(await row(target.id).getAttribute('aria-current'),'true')
  assert.equal(await body.inputValue(),expected)
  assert.deepEqual(reads,[[source.id,source.revision],[target.id,target.revision],[target.id,saved.revision]])
  assert.deepEqual(writes,[{title:target.title,text:expected,revision:target.revision}])
})

for (const field of ['title','text']) {
  test('DN-187: editing '+field+' preserves phone line breaks in the untouched field on retry', async t => {
    const diary = {id:'a',title:'甲\r\n乙',text:'一\r\n二\r三',revision:'a'.repeat(64),editable:true}
    const writes = []
    const page = await fixture(t, {
      diaries:[{id:diary.id,title:diary.title,preview:'一',date:'2027-01-01'}],
      async handle(route, req, path) {
        if (path !== '/api/diaries/a') return false
        if (req.method() === 'GET') {
          await route.fulfill({json:diary})
          return true
        }
        if (req.method() !== 'PUT') return false
        writes.push(req.postDataJSON())
        await route.fulfill(writes.length === 1 ? {status:500,json:{error:'write_failed_no_ack'}} :
          {json:{...diary,...writes[1],revision:'b'.repeat(64)}})
        return true
      },
    })
    const status = page.locator('#editStatus')
    await page.locator('[data-diary-id=a]').click()
    await status.filter({hasText:'已载入'}).waitFor()
    const input = page.locator(field === 'title' ? '#editTitle' : '#editText')
    await input.fill('手动修改')
    await page.locator('#saveEntry').click()
    await status.filter({hasText:'保存失败'}).waitFor()
    assert.equal(await input.inputValue(),'手动修改')
    await page.keyboard.press('Control+s')
    await status.filter({hasText:'已保存至手机'}).waitFor()
    const expected = {title:diary.title,text:diary.text,revision:diary.revision,[field]:'手动修改'}
    assert.deepEqual(writes,[expected,expected])
    await input.fill('再次修改')
    await input.fill('手动修改')
    assert.match(await status.innerText(),/无待保存修改/)
  })
}

test('DN-187: a phone read-only rejection stops queued saves and keeps the latest draft', async t => {
  const diary = {id:'a',title:'普通日记',text:'原文',revision:'a'.repeat(64),editable:true}
  let release, reads = 0
  const gate = new Promise(resolve => { release = resolve })
  const writes = []
  const page = await fixture(t, {
    diaries:[{id:'a',title:diary.title,preview:'原文',date:'2027-01-01'}],
    async handle(route, req, path) {
      if (path !== '/api/diaries/a') return false
      if (req.method() === 'GET') {
        await route.fulfill({json:++reads === 1 ? diary :
          {...diary,text:'手机富文本预览',editable:false,revision:'b'.repeat(64)}})
        return true
      }
      if (req.method() !== 'PUT') return false
      writes.push(req.postDataJSON())
      await gate
      await route.fulfill({status:409,json:{error:'complex_diary_read_only'}})
      return true
    },
  })
  const row = page.locator('[data-diary-id=a]'), status = page.locator('#editStatus')
  const body = page.locator('#editText'), title = page.locator('#editTitle'), save = page.locator('#saveEntry')
  await row.click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('提交的草稿')
  const pending = page.waitForRequest(r => r.method() === 'PUT')
  await save.click()
  await pending
  await title.fill('电脑新标题')
  await body.fill('等待期间的最新草稿')
  release()
  await status.filter({hasText:/保存失败|只读/}).waitFor()
  await page.clock.runFor(2500)
  await page.waitForTimeout(100)
  assert.equal(writes.length,1)
  assert.match(await status.innerText(),/只读/)
  assert.doesNotMatch(await status.innerText(),/已保存/)
  assert.ok(await save.isDisabled())
  assert.ok(await title.isEnabled())
  assert.ok(!await title.isEditable())
  assert.ok(await body.isEnabled())
  assert.ok(!await body.isEditable())
  await body.press('Control+s')
  page.once('dialog', d => d.dismiss())
  await row.click()
  assert.equal(reads,1)
  assert.equal(await title.inputValue(),'电脑新标题')
  assert.equal(await body.inputValue(),'等待期间的最新草稿')
  page.once('dialog', d => d.accept())
  await row.click()
  await page.waitForFunction(() => document.querySelector('#editText').value === '手机富文本预览')
  assert.ok(await save.isDisabled())
  assert.equal(writes.length,1)
  await page.locator('#newEntry').click()
  assert.ok(await title.isEditable())
  assert.ok(await body.isEditable())
})

test('DN-186: a reconnect reset cannot supersede a newer phone edit in flight', {timeout:12000}, async t => {
  const diary = {id:'a',title:'同一篇',editable:true}
  const version = (key,text) => ({json:{...diary,text,revision:key.repeat(64)}})
  const sockets = [], pending = []
  const routes = [0,1].map(() => new Promise(resolve => pending.push(resolve)))
  let reads = 0
  const page = await fixture(t, {
    diaries:[{id:'a',title:diary.title,preview:'摘要',date:'2027-01-01'}],
    onSocket: ws => sockets.push(ws),
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/a') return false
      if (++reads === 1) await route.fulfill(version('a','原文'))
      else pending[reads-2](route)
      return true
    },
  })
  await page.locator('[data-diary-id=a]').click()
  await page.locator('#editStatus').filter({hasText:'已载入'}).waitFor()
  await sockets[0].close({code:1000})
  await page.getByText(/实时连接中断/).waitFor()
  await page.getByText('已连接实时同步通道',{exact:true}).waitFor()
  const ws = sockets[1]
  const send = data => ws.send(JSON.stringify({epoch:'fixture',sequence:1,...data}))
  send({type:'welcome'})
  send({type:'reset',reason:'replay_window_expired'})
  const reset = await routes[0]
  send({type:'invalidate',sequence:2,kind:'updated',id:'a'})
  const update = await routes[1]
  async function reply(route, data) {
    const response = page.waitForResponse('**/api/diaries/a')
    await route.fulfill(data)
    await (await response).finished()
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
  }
  await reply(reset,version('b','重连时的旧版本'))
  await reply(update,version('c','手机最新版本'))
  assert.equal(await page.locator('#editText').inputValue(),'手机最新版本')
  assert.equal(await page.locator('[aria-current=true]').getAttribute('data-diary-id'),'a')
  assert.equal(reads,3)
  assert.equal(sockets.length,2)
})

for (const utcFirst of [true,false]) {
  test('DN-011: group adjacent same-day entries apart from a UTC preview, UTC first='+utcFirst, async t => {
    const local = ['甲','乙'].map(text => ({time:'2028-02-27T09:00:00.000',text}))
    const utc = {time:utcFirst?'2028-02-25T12:00:00.000Z':'2028-02-28T12:00:00.000Z',text:'归属不明'}
    const preview = utcFirst ? [utc,...local] : [...local,utc]
    let reads = 0, socket
    const page = await fixture(t, {
      onSocket: ws => { socket = ws },
      async handle(route, req, path) {
        if (req.method() !== 'GET' || path !== '/api/months') return false
        reads++
        await route.fulfill({json:{topics:[{id:'a',title:'观察',months:[
          {month:'2028-02',days:2,count:3,preview},
        ]}]}})
        return true
      },
    })
    await page.locator('[data-view=months]').click()
    const row = page.locator('article[data-topic=a]')
    await row.waitFor()
    const lines = row.locator('p')
    const original = preview.map(p => p.time+' '+p.text)
    assert.deepEqual(await lines.allInnerTexts(),original)
    await page.locator('#toggleAppendTime').click()
    assert.equal((await row.innerText()).split('2028-02-27').length-1,1)
    const group = row.getByRole('group',{name:'2028-02-27'})
    assert.deepEqual(await group.locator('p').allInnerTexts(),['甲','乙'])
    assert.deepEqual(await lines.allInnerTexts(),preview.map(p => p.text))
    assert.equal(await row.locator('time:visible').count(),0)
    await page.locator('#toggleAppendTime').click()
    assert.deepEqual(await lines.allInnerTexts(),original)
    assert.equal(reads,1)
    const selected = await lines.evaluateAll(nodes => {
      const selection = getSelection()
      selection.setBaseAndExtent(nodes[0].lastChild,0,nodes[2].lastChild,1)
      return selection.toString()
    })
    assert.ok(selected.includes('甲'))
    const refresh = page.waitForResponse('**/api/months')
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,kind:'updated',id:'a'}))
    await (await refresh).finished()
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
    assert.equal(await page.evaluate(() => getSelection().toString()),selected)
    assert.equal(reads,2)
  })
}

test('DN-020: a pending phone read for the previous diary cannot stall new diary autosave', async t => {
  const original = {id:'a',title:'旧日记',text:'原文',editable:true,revision:'a'.repeat(64)}
  let socket, release, reads = 0
  const gate = new Promise(resolve => { release = resolve })
  const writes = []
  const page = await fixture(t, {
    diaries:[{id:'a',title:original.title,preview:original.text,date:'2027-01-01'}],
    onSocket: ws => { socket = ws },
    async handle(route, req, path) {
      if (req.method() === 'GET' && path === '/api/diaries/a') {
        if (++reads === 1) await route.fulfill({json:original})
        else {
          await gate
          await route.fulfill({json:{...original,text:'旧日记手机更新',revision:'b'.repeat(64)}})
        }
        return true
      }
      if (req.method() !== 'POST' || path !== '/api/diaries') return false
      const input = req.postDataJSON()
      writes.push(input)
      await route.fulfill({json:{...input,revision:'c'.repeat(64),editable:true}})
      return true
    },
  })
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  await page.locator('[data-diary-id=a]').click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  const pending = page.waitForRequest('**/api/diaries/a')
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'updated'}))
  await pending
  try {
    await page.locator('#newEntry').click()
    await body.fill('新日记正文')
    await page.clock.runFor(4500)
    await status.filter({hasText:'已保存至手机'}).waitFor({timeout:2000})
    assert.equal(writes.length,1)
    assert.ok(writes[0].id)
    assert.notEqual(writes[0].id,original.id)
    assert.equal(writes[0].text,'新日记正文')
  } finally {
    const late = page.waitForResponse('**/api/diaries/a')
    release()
    await (await late).finished()
  }
  await page.clock.runFor(2500)
  assert.equal(await body.inputValue(),'新日记正文')
  assert.match(await status.innerText(),/已保存至手机/)
  assert.equal(writes.length,1)
  assert.equal(reads,2)
})

for (const [kind,reply,notice,committed = false] of [
  ['a non-diary 404 - unrelated JSON',{status:404,json:{error:'route_not_found'}},'保存失败'],
  ['a non-diary 404 - HTML',{status:404,contentType:'text/html',body:'<h1>Not Found</h1>'},'手机保存结果未确认'],
  ['HTTP 200 - HTML after commit',{status:200,contentType:'text/html',body:'<p>OK</p>'},'手机保存结果未确认',true],
]) {
  test('DN-187: manual diary update remains retryable after '+kind, async t => {
    const diary = {id:'a',title:'原题',text:'原文',revision:'a'.repeat(64),editable:true}
    const writes = []
    const original = {...diary}
    let reads = 0
    const page = await fixture(t, {
      diaries:[{id:diary.id,title:diary.title,preview:diary.text,date:'2027-01-01'}],
      async handle(route,req,path) {
        if (path !== '/api/diaries/a') return false
        if (req.method() === 'GET') {
          reads++
          await route.fulfill({json:diary})
        } else if (req.method() === 'PUT') {
          writes.push(req.postDataJSON())
          if (writes.length === 1) {
            if (committed) Object.assign(diary,writes[0],{revision:'b'.repeat(64)})
            await route.fulfill(reply)
          } else if (writes.at(-1).revision !== diary.revision) {
            await route.fulfill({status:409,json:{error:'stale_revision'}})
          } else await route.fulfill({json:{id:diary.id,revision:'b'.repeat(64)}})
        } else return false
        return true
      },
    })
    const status = page.locator('#editStatus'), save = page.locator('#saveEntry')
    const title = page.locator('#editTitle'), body = page.locator('#editText')
    await page.locator('[data-diary-id=a]').click()
    await status.filter({hasText:'已载入'}).waitFor()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    await title.fill('新标题')
    await body.fill('未提交正文')
    await save.click()
    await status.filter({hasText:notice}).waitFor()
    await page.clock.runFor(5000)
    assert.doesNotMatch(await status.innerText(),/已保存|已删除|已停止保存|原日记不可用/)
    assert.equal(await title.inputValue(),'新标题')
    assert.equal(await body.inputValue(),'未提交正文')
    assert.ok(await title.isEditable())
    assert.ok(await body.isEditable())
    assert.ok(await save.isEnabled())
    const first = {title:'新标题',text:'未提交正文',revision:original.revision}
    assert.deepEqual(writes,[first])
    if (committed) {
      // Reverting both fields cannot prove a clean draft when the phone ACK was lost.
      await title.fill(original.title)
      await body.fill(original.text)
      const prompts = []
      page.once('dialog', dialog => {
        prompts.push([dialog.type(),dialog.message()])
        return dialog.dismiss()
      })
      await page.locator('[data-diary-id=a]').click()
      assert.equal(prompts.length,1)
      assert.equal(prompts[0][0],'confirm')
      assert.match(prompts[0][1],/未保存.*放弃/)
      assert.equal(reads,1)
      assert.deepEqual(writes,[first])
      assert.equal(await title.inputValue(),original.title)
      assert.equal(await body.inputValue(),original.text)
      assert.match(await status.innerText(),/未保存/)
      await title.fill('新标题')
    }
    await body.fill('继续编辑后重试')
    await save.click()
    await status.filter({hasText:committed ? '编辑冲突' : '已保存至手机'}).waitFor()
    if (committed) {
      assert.equal(await body.inputValue(),'继续编辑后重试')
      await body.fill('冲突后保留的新草稿')
    }
    await page.clock.runFor(5000)
    if (committed) {
      assert.equal(reads,1)
      assert.match(await status.innerText(),/编辑冲突/)
      assert.doesNotMatch(await status.innerText(),/已保存/)
      assert.equal(await body.inputValue(),'冲突后保留的新草稿')
      assert.equal(await title.inputValue(),'新标题')
    }
    assert.deepEqual(writes,[first,{...first,text:'继续编辑后重试'}])
  })
}

for (const scenario of ['outside the latest 200 with valid detail','confirmed absence','temporary detail failure','temporary detail failure then save conflict',
  'temporary detail failure then missing on save']) {
  test('DN-187: simple diary reconnect with omitted row and '+scenario, async t => {
    const capped = scenario === 'outside the latest 200 with valid detail'
    const missing = scenario === 'confirmed absence'
    const conflict = scenario === 'temporary detail failure then save conflict'
    const missingOnSave = scenario === 'temporary detail failure then missing on save'
    let rejectSave
    const pending = (conflict || missingOnSave) && new Promise(resolve => { rejectSave = resolve })
    const diary = {id:'a',title:'同名',text:'原文',revision:'a'.repeat(64),editable:true}
    const row = (id,day) => ({id,title:diary.title,preview:id,date:new Date(Date.UTC(2027,0,day)).toISOString()})
    const items = capped
      ? Array.from({length:200},(_,i) => row(i === 199 ? diary.id : 'd'+i,200-i))
      : [row('a',2),row('b',1)]
    const writes = []
    let socket, reads = 0
    const page = await fixture(t, {
      diaries:route => route.fulfill({json:{items:items.slice(0,200)}}),
      onSocket: ws => { socket = ws },
      async handle(route,req,path) {
        if (path !== '/api/diaries/a') return false
        if (req.method() === 'GET') {
          if (++reads === 1 || capped) await route.fulfill({json:diary})
          else await route.fulfill(missing ? {status:404,json:{error:'diary_not_found'}} :
            {status:503,json:{error:'unavailable'}})
        } else if (req.method() === 'PUT') {
          writes.push(req.postDataJSON())
          if (pending) {
            await pending
            await route.fulfill(missingOnSave ? {status:404,json:{error:'diary_not_found'}} :
              {status:409,json:{error:'stale_revision'}})
          } else await route.fulfill({json:{id:diary.id,revision:'b'.repeat(64)}})
        } else return false
        return true
      },
    })
    const status = page.locator('#editStatus'), body = page.locator('#editText')
    const save = page.locator('#saveEntry')
    await page.locator('[data-diary-id=a]').click()
    await status.filter({hasText:'已载入'}).waitFor()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    const previous = socket
    const session = page.waitForResponse('**/api/session')
    await previous.close({code:1000})
    await page.locator('#conn').filter({hasText:'实时连接中断'}).waitFor()
    await (await session).finished()
    await body.fill('离线草稿')
    // All snapshots omit A. Only its own detail response can confirm absence.
    if (capped) items.unshift(row('b',201))
    else items.shift()
    await page.clock.runFor(1200)
    await page.locator('#conn').filter({hasText:'已连接实时同步通道'}).waitFor()
    assert.notEqual(socket,previous)
    const detail = page.waitForResponse('**/api/diaries/a')
    socket.send(JSON.stringify({type:'reset',epoch:'new',sequence:0,reason:'new_or_unknown_cursor'}))
    const response = await detail
    assert.equal(response.status(),capped ? 200 : missing ? 404 : 503)
    await response.finished()
    await page.clock.runFor(400)
    await page.locator('[data-diary-id=a]').waitFor({state:'detached'})
    if (capped) {
      const rows = page.locator('#records button.entry')
      assert.equal(await rows.count(),200)
      assert.equal(await rows.first().getAttribute('data-diary-id'),'b')
      assert.equal(await page.locator('#records [aria-current=true]').count(),0)
      assert.ok(await page.locator('#locateDiary').isHidden())
    }
    assert.equal(reads,2)
    assert.deepEqual(writes,[])
    assert.equal(await body.inputValue(),'离线草稿')
    if (!missing) {
      assert.doesNotMatch(await status.innerText(),/已删除|不可用|已停止保存|已保存至手机|版本冲突/)
      assert.ok(await body.isEditable())
      await body.fill('离线草稿补充')
      const sent = page.waitForRequest(req => req.method() === 'PUT' && new URL(req.url()).pathname === '/api/diaries/a')
      await save.click()
      await sent
      if (pending) {
        await body.fill('等待回执时补写')
        if (missingOnSave) await page.locator('#editTitle').fill('等待回执时改题')
        rejectSave()
        await status.filter({hasText:missingOnSave ? '已停止保存' : '编辑冲突'}).waitFor()
        assert.equal(await body.inputValue(),'等待回执时补写')
        if (conflict) await body.fill('冲突后继续补写')
      } else await status.filter({hasText:'已保存至手机'}).waitFor()
    }
    if (missing || missingOnSave) {
      await status.filter({hasText:'已停止保存'}).waitFor()
      assert.ok(await save.isDisabled())
      assert.ok(!await body.isEditable())
      await page.keyboard.press('Control+s')
    }
    await page.clock.runFor(5000)
    if (missingOnSave) {
      assert.equal(await page.locator('#editTitle').inputValue(),'等待回执时改题')
      assert.equal(await body.inputValue(),'等待回执时补写')
      assert.match(await status.innerText(),/已停止保存/)
      assert.doesNotMatch(await status.innerText(),/已保存至手机/)
    } else if (conflict) {
      assert.equal(await body.inputValue(),'冲突后继续补写')
      assert.match(await status.innerText(),/编辑冲突/)
      assert.doesNotMatch(await status.innerText(),/已保存至手机|已删除/)
    } else assert.equal(await body.inputValue(),missing ? '离线草稿' : '离线草稿补充')
    assert.deepEqual(writes,missing ? [] : [{title:diary.title,text:'离线草稿补充',revision:diary.revision}])
  })
}

test('DN-024/DN-186: phone batch restore keeps every namesake after a delayed partial list', async t => {
  const diaries = ['a','b','c','d'].map((id,i) => ({
    id,title:'同名',preview:'原文'+id,date:'2027-01-0'+(i+1),
  }))
  const reads = []
  let socket, release, lists = 0
  const gate = new Promise(resolve => { release = resolve })
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    async diaries(route) {
      const n = ++lists
      const items = diaries.slice(0,n === 1 ? 1 : n === 2 ? 2 : 4).reverse()
      if (n === 2) await gate
      await route.fulfill({json:{items}})
    },
    async handle(route,req,path) {
      const entry = diaries.find(d => path === '/api/diaries/'+d.id)
      if (!entry || req.method() !== 'GET') return false
      const {id,title,preview} = entry
      reads.push(id)
      await route.fulfill({json:{id,title,text:preview,revision:id.repeat(64),editable:true}})
      return true
    },
  })
  const rows = page.locator('#records button.entry')
  const current = page.locator('#records [aria-current=true]')
  const body = page.locator('#editText')
  await rows.first().click()
  await page.locator('[data-diary-id=a][aria-current=true]').waitFor()
  // Each successful restore emits an update. Hold the first partial snapshot.
  const notify = (id,sequence) => socket.send(JSON.stringify({
    type:'invalidate',epoch:'fixture',sequence,id,kind:'updated',
  }))
  const pending = page.waitForRequest('**/api/diaries')
  notify('b',1)
  const partial = await pending
  const finished = page.waitForEvent('requestfinished', r => r === partial)
  notify('c',2)
  notify('d',3)
  await page.locator('[data-diary-id=d]').waitFor()
  release()
  await finished
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
  assert.deepEqual(await rows.evaluateAll(nodes => nodes.map(n => n.dataset.diaryId)),['d','c','b','a'])
  assert.equal(await current.getAttribute('data-diary-id'),'a')
  assert.equal(await body.inputValue(),'原文a')
  assert.deepEqual(reads,['a'])
  for (const [index,id] of ['d','c','b'].entries()) {
    const row = rows.nth(index)
    assert.ok((await row.innerText()).includes('原文'+id))
    await row.click()
    await page.locator('[data-diary-id='+id+'][aria-current=true]').waitFor()
    assert.equal(await body.inputValue(),'原文'+id)
  }
  assert.deepEqual(reads,['a','d','c','b'])
})

test('DN-186/DN-187: phone trash and restore require a confirmed reread before replacing the diary draft', async t => {
  const original = {id:'a',title:'同名',text:'手机正文',revision:'a'.repeat(64),editable:true}
  const restored = {...original,revision:'c'.repeat(64)}
  const sibling = {id:'b',title:'同名',preview:'另一篇',date:'2027-01-02'}
  let socket, phone = original
  const reads = [], writes = []
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    diaries: route => route.fulfill({json:{items:phone ? [sibling,
      {id:phone.id,title:phone.title,preview:phone.text,date:'2027-01-01'}] : [sibling]}}),
    async handle(route,req,path) {
      if (path !== '/api/diaries/a') return false
      if (req.method() === 'GET') {
        reads.push(phone?.revision)
        await route.fulfill(phone ? {json:phone} : {status:404,json:{error:'diary_not_found'}})
      } else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await route.fulfill({json:{id:original.id,revision:'d'.repeat(64)}})
      } else return false
      return true
    },
  })
  const row = page.locator('[data-diary-id=a]')
  const body = page.locator('#editText'), status = page.locator('#editStatus')
  const save = page.locator('#saveEntry')
  await row.click()
  await status.filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  await body.fill('未提交草稿')
  // Visibility changes are DiaryUpdated events, not permanent deletes.
  const notify = sequence => socket.send(JSON.stringify({
    type:'invalidate',epoch:'fixture',sequence,id:original.id,kind:'updated',
  }))
  phone = null
  notify(1)
  await status.filter({hasText:'已停止保存'}).waitFor()
  await page.clock.runFor(2500)
  await row.waitFor({state:'detached'})
  assert.equal(await page.locator('[data-diary-id=b]').getAttribute('aria-current'),null)
  phone = restored
  await page.clock.resume()
  notify(2)
  await row.waitFor()
  await page.clock.runFor(2500)
  assert.ok(await save.isDisabled())
  assert.equal(await body.isEditable(),false)
  page.once('dialog',dialog => dialog.dismiss())
  await row.click()
  assert.equal(await body.inputValue(),'未提交草稿')
  assert.deepEqual(reads,[original.revision,undefined])
  assert.deepEqual(writes,[])
  page.once('dialog',dialog => dialog.accept())
  await row.click()
  await status.filter({hasText:'已载入'}).waitFor()
  assert.equal(await row.getAttribute('aria-current'),'true')
  assert.equal(await body.inputValue(),restored.text)
  assert.deepEqual(reads,[original.revision,undefined,restored.revision])
  assert.deepEqual(writes,[])
  await body.fill('恢复后主动编辑')
  await save.click()
  await status.filter({hasText:'已保存至手机'}).waitFor()
  assert.deepEqual(writes,[{title:restored.title,text:'恢复后主动编辑',revision:restored.revision}])
})

test('DN-184: a deleted diary leaves unsaved fields keyboard-selectable without allowing writes', async t => {
  const diary = {id:'a',title:'原题',text:'原文',revision:'a'.repeat(64),editable:true}
  let socket, removed = false
  const page = await fixture(t, {
    onSocket: ws => { socket = ws },
    diaries:route => route.fulfill({json:{items:removed ? [] :
      [{id:'a',title:diary.title,preview:diary.text,date:'2027-01-01'}]}}),
    async handle(route, req, path) {
      if (req.method() !== 'GET' || path !== '/api/diaries/a' || removed) return false
      await route.fulfill({json:diary})
      return true
    },
  })
  await page.locator('[data-diary-id=a]').click()
  await page.locator('#editStatus').filter({hasText:'已载入'}).waitFor()
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  const title = page.locator('#editTitle'), body = page.locator('#editText')
  await title.fill('尚未提交的标题')
  await body.fill('电脑草稿\n第二行')
  removed = true
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,id:'a',kind:'deleted'}))
  await page.locator('#editStatus').filter({hasText:'已停止保存'}).waitFor()
  await page.clock.runFor(3000)
  await page.locator('[data-diary-id=a]').waitFor({state:'detached'})
  assert.ok(await page.locator('#saveEntry').isDisabled())
  await page.locator('[data-view=months]').focus()
  for (const [field,text] of [[title,'尚未提交的标题'],[body,'电脑草稿\n第二行']]) {
    await page.keyboard.press('Tab')
    assert.ok(await field.evaluate(el => document.activeElement === el))
    assert.ok(!await field.isEditable())
    await page.keyboard.press('Control+a')
    assert.equal(await field.evaluate(el => el.value.slice(el.selectionStart,el.selectionEnd)),text)
    await page.keyboard.press('Backspace')
    await page.keyboard.press('Control+s')
    assert.equal(await field.inputValue(),text)
  }
  page.once('dialog',d => d.dismiss())
  await page.locator('#newEntry').click()
  assert.equal(await body.inputValue(),'电脑草稿\n第二行')
  page.once('dialog',d => d.accept())
  await page.locator('#newEntry').click()
  assert.ok(await title.isEditable())
  assert.ok(await body.isEditable())
  assert.equal(await body.inputValue(),'')
})

for (const mode of ['updated','draft','deleted','unrelated']) {
  test('DN-186: phone change before a new diary ACK - '+mode, async t => {
    let socket, release, reads = 0
    const gate = new Promise(resolve => { release = resolve })
    const creates = []
    const page = await fixture(t, {
      onSocket: ws => { socket = ws },
      async handle(route, req, path) {
        if (req.method() === 'POST' && path === '/api/diaries') {
          const input = req.postDataJSON()
          creates.push(input)
          await gate
          await route.fulfill({json:{...input,revision:'a'.repeat(64),editable:true}})
          return true
        }
        if (req.method() !== 'GET' || !creates.length || path !== '/api/diaries/'+creates[0].id) return false
        reads++
        await route.fulfill({json:{...creates[0],text:'手机修改',revision:'b'.repeat(64),editable:true}})
        return true
      },
    })
    const body = page.locator('#editText'), status = page.locator('#editStatus')
    const save = page.locator('#saveEntry')
    await page.getByText('已连接实时同步通道',{exact:true}).waitFor()
    await page.locator('#newEntry').click()
    await body.fill('电脑初稿')
    const request = page.waitForRequest(r => r.method() === 'POST')
    await save.click()
    const {id} = (await request).postDataJSON()
    assert.ok(id)
    const editing = mode === 'draft' || mode === 'deleted'
    if (editing) await body.fill('电脑继续写')
    const refresh = page.waitForResponse('**/api/diaries')
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,
      id:mode === 'unrelated' ? 'another' : id,kind:mode === 'deleted' ? 'deleted' : 'updated'}))
    await refresh
    assert.equal(reads,0)
    const ack = page.waitForResponse(r => r.request().method() === 'POST')
    release()
    await (await ack).finished()
    await status.filter({hasText:/已保存|已载入|编辑冲突|已停止保存/}).waitFor()
    if (mode === 'updated') await page.waitForFunction(() => document.querySelector('#editText').value === '手机修改')
    if (mode === 'draft') await status.filter({hasText:'编辑冲突'}).waitFor()
    if (mode === 'deleted') {
      assert.match(await status.innerText(),/已停止保存/)
      assert.ok(await save.isDisabled())
      await page.keyboard.press('Control+s')
    }
    if (editing) assert.doesNotMatch(await status.innerText(),/已保存/)
    if (mode === 'unrelated') assert.match(await status.innerText(),/已保存至手机/)
    if (editing) await page.waitForTimeout(2200)
    assert.equal(await body.inputValue(),editing ? '电脑继续写' : mode === 'updated' ? '手机修改' : '电脑初稿')
    assert.equal(reads,mode === 'updated' || mode === 'draft' ? 1 : 0)
    assert.deepEqual(creates,[{id,title:'',text:'电脑初稿'}])
  })
}

// Exercise the shipped workbench through the LAN landing page, without a phone.
async function workbench(t, {diaries, topics = [], handle, onSocket, epoch = () => 'fixture'}) {
  const bundle = new Map([
    ['/lan-editor/',['index.html','text/html']],
    ['/lan-editor/lan.js',['lan.js','application/javascript']],
    ['/lan-editor/lan.css',['lan.css','text/css']],
  ])
  const page = await fixture(t, {
    diaries,
    onSocket: ws => {
      ws.send(JSON.stringify({type:'welcome',epoch:epoch(),sequence:0}))
      onSocket?.(ws)
    },
    async handle(route, req, path) {
      if (req.method() === 'GET' && bundle.has(path)) {
        const [file,contentType] = bundle.get(path)
        await route.fulfill({path:'mobile/assets/lan/'+file,contentType:contentType+'; charset=utf-8'})
      } else if (req.method() === 'GET' && path === '/api/v3/topics') {
        await route.fulfill({json:{schemaVersion:1,topics}})
      } else return handle(route, req, path)
      return true
    },
  })
  await page.getByRole('link',{name:'打开日记与长期记录工作台'}).click()
  await page.getByText('已连接手机',{exact:true}).waitFor()
  return page
}

test('DN-184/DN-042: Escape waits for tag submission and returns keyboard focus to the opener', async t => {
  const note = {id:'note-a',title:'观察',folderPath:'日常',revision:7}
  const posts = []
  let reads = 0, release
  const ack = new Promise(resolve => { release = resolve })
  const page = await workbench(t,{
    async handle(route,req,path) {
      if (path !== '/api/note-tags') return false
      if (req.method() === 'GET') {
        reads++
        await route.fulfill({json:[note]})
      } else if (req.method() === 'POST') {
        posts.push(req.postDataJSON())
        await ack
        note.revision++
        await route.fulfill({json:{changed:true}})
      } else return false
      return true
    },
  })
  const opener = page.getByRole('button',{name:'给笔记加标签'})
  const panel = page.getByRole('dialog',{name:'给笔记加标签'})
  const picker = panel.getByLabel('选择笔记'), tag = panel.getByLabel('新增标签')
  const status = text => panel.getByRole('status').filter({hasText:text}).waitFor()
  await opener.press('Enter')
  await status('请选择笔记')
  await picker.press('ArrowDown')
  assert.equal(await picker.inputValue(),note.id)
  await page.keyboard.press('Tab')
  await page.keyboard.insertText('复查')
  await page.keyboard.press('Control+s')
  assert.equal(posts.length,0)
  const sent = page.waitForRequest(r => r.method() === 'POST')
  try {
    await page.keyboard.press('Enter')
    await sent
    await status('正在添加')
    await page.keyboard.press('Escape')
    assert.ok(await panel.isVisible())
    assert.ok(await panel.getByRole('button',{name:'关闭'}).isDisabled())
    assert.equal(await tag.inputValue(),'复查')
    assert.deepEqual(posts,[{id:note.id,revision:7,tag:'复查'}])
  } finally { release() }
  await status('已添加，请重新读取')
  await page.keyboard.press('Escape')
  await panel.waitFor({state:'hidden'})
  assert.ok(await opener.evaluate(el => el === document.activeElement))
  await page.keyboard.press('Enter')
  await status('请选择笔记')
  assert.equal(await picker.inputValue(),'')
  assert.equal(await tag.inputValue(),'')
  assert.ok(await panel.getByRole('button',{name:'添加标签',exact:true}).isDisabled())
  assert.equal(reads,2)
  assert.equal(posts.length,1)
})

test('DN-042: correct multi-tag input and add two tags separately using fresh note revisions', async t => {
  const note = {id:'note-a',title:'项目记录',folderPath:'研究',revision:7}
  const posts = []
  let reads = 0
  const page = await workbench(t, {
    async handle(route,req,path) {
      if (path !== '/api/note-tags') return false
      if (req.method() === 'GET') {
        reads++
        await route.fulfill({json:[note]})
      } else if (req.method() === 'POST') {
        const input = req.postDataJSON()
        posts.push(input)
        if (input.id !== note.id || input.revision !== note.revision) {
          await route.fulfill({status:409,json:{error:'note_unavailable_or_changed'}})
        } else {
          note.revision++
          await route.fulfill({json:{changed:true}})
        }
      } else return false
      return true
    },
  })
  await page.getByRole('button',{name:'给笔记加标签'}).click()
  const panel = page.getByRole('dialog',{name:'给笔记加标签'})
  const picker = panel.getByLabel('选择笔记'), tag = panel.getByLabel('新增标签')
  const submit = panel.getByRole('button',{name:'添加标签',exact:true})
  const message = text => panel.getByRole('status').filter({hasText:text}).waitFor()
  const choose = () => picker.selectOption({label:'项目记录 · 研究'})
  await message('请选择笔记')
  await choose()
  for (const invalid of ['   ','研究，项目 A','研究,项目 A']) {
    await tag.fill(invalid)
    assert.ok(await submit.isDisabled())
    await tag.press('Enter')
    assert.equal(await tag.inputValue(),invalid)
    assert.equal(await picker.inputValue(),note.id)
    assert.deepEqual(posts,[])
  }
  await tag.fill(' 研究 ')
  await submit.click()
  await message('已添加，请重新读取')
  assert.equal(await tag.inputValue(),'')
  assert.equal(await picker.inputValue(),'')
  assert.ok(await submit.isDisabled())
  assert.equal(reads,1)
  const first = {id:note.id,revision:7,tag:'研究'}
  assert.deepEqual(posts,[first])
  await panel.getByRole('button',{name:'重新读取'}).click()
  await message('请选择笔记')
  await choose()
  await tag.fill(' 项目 A ')
  await submit.click()
  await message('已添加，请重新读取')
  assert.deepEqual(posts,[first,{id:note.id,revision:8,tag:'项目 A'}])
  assert.equal(reads,2)
})

test('DN-042: filter, compose and explicitly add a tag after a failed list reload', async t => {
  const target = {id:'note-a',title:'同名',folderPath:'甲 / 研究 / 项目',revision:7}
  const sibling = {id:'note-b',title:'同名',folderPath:'乙 / 研究 / 项目',revision:9}
  const moved = {...target,folderPath:'丙 / 研究 / 项目',revision:8}
  const posts = []
  let reads = 0
  const page = await workbench(t, {
    async handle(route, req, path) {
      if (req.method() === 'GET' && path === '/api/note-tags') {
        reads++
        if (reads === 2) await route.fulfill({status:503,json:{error:'unavailable'}})
        else await route.fulfill({json:reads === 1 ? [sibling,target] : [moved,sibling]})
      } else if (req.method() === 'POST' && path === '/api/note-tags') {
        posts.push(req.postDataJSON())
        // A non-boolean acknowledgement must not discard the user's input.
        await route.fulfill({json:{changed:posts.length === 1 ? 'true' : true}})
      } else return false
      return true
    },
  })
  await page.getByRole('button',{name:'给笔记加标签'}).click()
  const panel = page.getByRole('dialog',{name:'给笔记加标签'})
  const filter = panel.getByLabel('筛选笔记'), picker = panel.getByLabel('选择笔记')
  const tag = panel.getByLabel('新增标签'), submit = panel.getByRole('button',{name:'添加标签',exact:true})
  const reload = panel.getByRole('button',{name:'重新读取'})
  const message = text => panel.getByRole('status').filter({hasText:text}).waitFor()
  await message('请选择笔记')
  await filter.fill(target.folderPath)
  await filter.press('Tab')
  await page.keyboard.press('ArrowDown')
  assert.equal(await picker.inputValue(),target.id)
  await page.keyboard.press('Tab')
  assert.ok(await tag.evaluate(el => el === document.activeElement))

  // Synthetic Chromium composition, not an OS input method.
  const cdp = await page.context().newCDPSession(page)
  await cdp.send('Input.imeSetComposition',{text:'hecheng',selectionStart:7,selectionEnd:7})
  assert.equal(await tag.inputValue(),'hecheng')
  await tag.dispatchEvent('keydown',{key:'Enter',code:'Enter',isComposing:true,keyCode:229})
  await cdp.send('Input.insertText',{text:'合成标签'})
  await tag.dispatchEvent('keyup',{key:'Enter',code:'Enter'})
  await cdp.detach()
  assert.equal(await tag.inputValue(),'合成标签')
  assert.ok(await submit.isEnabled())
  await filter.press('Enter')
  assert.deepEqual(posts,[])
  assert.equal(reads,1)

  async function reselect() {
    await reload.click()
    await message('请选择笔记')
    assert.equal(await picker.inputValue(),'')
    assert.equal(await tag.inputValue(),'合成标签')
    assert.ok(await submit.isDisabled())
    await picker.selectOption({label:'同名 · '+moved.folderPath})
    assert.equal(await picker.inputValue(),target.id)
  }
  await reload.click()
  await message('读取失败')
  assert.equal(await picker.inputValue(),'')
  assert.ok(await submit.isDisabled())
  assert.equal(await tag.inputValue(),'合成标签')
  await reselect()
  assert.deepEqual(posts,[])
  const expected = {id:target.id,revision:moved.revision,tag:'合成标签'}
  await submit.click()
  await message('无法确认是否已添加')
  assert.equal(await tag.inputValue(),'合成标签')
  assert.equal(await picker.inputValue(),'')
  assert.ok(await submit.isDisabled())
  assert.deepEqual(posts,[expected])
  await reselect()
  assert.deepEqual(posts,[expected])
  await submit.press('Enter')
  await message('已添加，请重新读取')
  assert.equal(await tag.inputValue(),'')
  assert.equal(reads,4)
  assert.deepEqual(posts,[expected,expected])
})

test('DN-042: a new tag after a duplicate requires reselection when the filter hides the target', async t => {
  const target = {id:'note-a',title:'同名',folderPath:'甲 / 研究',revision:7}
  const sibling = {id:'note-b',title:'同名',folderPath:'乙 / 研究',revision:9}
  const posts = []
  let reads = 0
  const page = await workbench(t, {
    async handle(route,req,path) {
      if (path !== '/api/note-tags') return false
      if (req.method() === 'GET') {
        reads++
        await route.fulfill({json:[sibling,target]})
      } else if (req.method() === 'POST') {
        posts.push(req.postDataJSON())
        await route.fulfill({json:{changed:posts.length > 1}})
      } else return false
      return true
    },
  })
  await page.getByRole('button',{name:'给笔记加标签'}).click()
  const panel = page.getByRole('dialog',{name:'给笔记加标签'})
  const picker = panel.getByLabel('选择笔记'), filter = panel.getByLabel('筛选笔记')
  const tag = panel.getByLabel('新增标签'), submit = panel.getByRole('button',{name:'添加标签',exact:true})
  const status = panel.getByRole('status')
  await status.filter({hasText:'请选择笔记'}).waitFor()
  await picker.selectOption({label:'同名 · '+target.folderPath})
  await tag.fill('已有标签')
  await submit.click()
  await status.filter({hasText:'标签已存在'}).waitFor()
  const first = {id:target.id,revision:target.revision,tag:'已有标签'}
  assert.deepEqual(posts,[first])
  assert.equal(await picker.inputValue(),target.id)
  await tag.fill('新标签')
  await filter.fill(sibling.folderPath)
  assert.deepEqual(await picker.locator('option').evaluateAll(opts => opts.map(o => o.value)),['',sibling.id])
  assert.equal(await picker.inputValue(),'')
  assert.ok(await submit.isDisabled())
  await tag.press('Enter')
  await filter.fill('')
  assert.equal(await picker.inputValue(),'')
  assert.ok(await submit.isDisabled())
  assert.equal(await tag.inputValue(),'新标签')
  assert.deepEqual(posts,[first])
  await picker.selectOption({label:'同名 · '+target.folderPath})
  await submit.click()
  await status.filter({hasText:'已添加，请重新读取'}).waitFor()
  assert.deepEqual(posts,[first,{...first,tag:'新标签'}])
  assert.equal(reads,1)
})

test('DN-042: after an archive conflict only explicit reselection can tag the returning note at its new revision', async t => {
  const target = {id:'note-a',title:'同名',folderPath:'甲 / 项目',revision:7}
  const sibling = {id:'note-b',title:'同名',folderPath:'乙 / 项目',revision:9}
  let rows = [target,sibling], reads = 0
  const posts = []
  const page = await workbench(t, {
    async handle(route,req,path) {
      if (path !== '/api/note-tags') return false
      if (req.method() === 'GET') {
        reads++
        await route.fulfill({json:rows})
      } else if (req.method() === 'POST') {
        const input = req.postDataJSON()
        posts.push(input)
        if (rows.some(row => row.id === input.id && row.revision === input.revision)) {
          await route.fulfill({json:{changed:true}})
        } else await route.fulfill({status:409,json:{error:'note_unavailable_or_changed'}})
      } else return false
      return true
    },
  })
  await page.getByRole('button',{name:'给笔记加标签'}).click()
  const panel = page.getByRole('dialog',{name:'给笔记加标签'})
  const picker = panel.getByLabel('选择笔记'), tag = panel.getByLabel('新增标签')
  const submit = panel.getByRole('button',{name:'添加标签',exact:true})
  const message = text => panel.getByRole('status').filter({hasText:text}).waitFor()
  const choose = () => picker.selectOption({label:'同名 · '+target.folderPath})
  await message('请选择笔记')
  await choose()
  await tag.fill('项目归纳')
  rows = [sibling]
  await submit.click()
  await message('笔记已变更或不可用')
  const first = {id:target.id,revision:target.revision,tag:'项目归纳'}
  assert.equal(reads,1)
  assert.deepEqual(posts,[first])
  async function reload() {
    await panel.getByRole('button',{name:'重新读取'}).click()
    await message('请选择笔记')
    assert.deepEqual(await picker.locator('option').evaluateAll(opts => opts.map(o => o.value)),
      ['',...rows.map(row => row.id)])
    assert.equal(await picker.inputValue(),'')
    assert.equal(await tag.inputValue(),first.tag)
    assert.ok(await submit.isDisabled())
    await tag.press('Enter')
    assert.deepEqual(posts,[first])
  }
  await reload()
  // The phone makes the original note available again, now second in the list.
  const returned = {...target,revision:10}
  rows = [sibling,returned]
  await reload()
  await choose()
  await submit.click()
  await message('已添加，请重新读取')
  assert.equal(reads,3)
  assert.deepEqual(posts,[first,{...first,revision:returned.revision}])
  assert.equal(await tag.inputValue(),'')
})

test('DN-042: a delayed tag ACK cannot clear a new selection after phone invalidation', async t => {
  const a = {id:'note-a',title:'同名',folderPath:'甲',revision:7}
  const b = {id:'note-b',title:'同名',folderPath:'乙',revision:9}
  const posts = []
  let socket, release, reads = 0, rows = [a,b]
  const delayed = new Promise(resolve => { release = resolve })
  const page = await workbench(t, {
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (path !== '/api/note-tags') return false
      if (req.method() === 'GET') {
        reads++
        if (!rows) await route.fulfill({status:403,json:{error:'note_tags_disabled'}})
        else await route.fulfill({json:rows})
      } else if (req.method() === 'POST') {
        posts.push(req.postDataJSON())
        if (posts.length === 1) await delayed
        await route.fulfill({json:{changed:true}})
      } else return false
      return true
    },
  })
  await page.getByRole('button',{name:'给笔记加标签'}).click()
  const panel = page.getByRole('dialog',{name:'给笔记加标签'})
  const picker = panel.getByLabel('选择笔记'), tag = panel.getByLabel('新增标签')
  const submit = panel.getByRole('button',{name:'添加标签',exact:true})
  const status = panel.getByRole('status')
  await status.filter({hasText:'请选择笔记'}).waitFor()
  await picker.selectOption({label:'同名 · 甲'})
  await tag.fill('第一项')
  const ack = page.waitForResponse(r => r.request().method() === 'POST' && r.url().endsWith('/api/note-tags'))
  const sent = page.waitForRequest(r => r.method() === 'POST' && r.url().endsWith('/api/note-tags'))
  await submit.click()
  await sent
  assert.ok(await picker.isDisabled())
  // A was accepted before revocation. Only its response is still in flight.
  rows = null
  socket.send(JSON.stringify({type:'note-tags-invalidated'}))
  await status.filter({hasText:'如曾提交，请在手机核对'}).waitFor()
  assert.equal(await picker.inputValue(),'')
  assert.equal(await tag.inputValue(),'')
  assert.ok(await submit.isDisabled())
  assert.equal(reads,1)

  // Simulate renewed phone authorization, then explicitly fetch the current list.
  rows = [b]
  await panel.getByRole('button',{name:'重新读取'}).click()
  await status.filter({hasText:'请选择笔记'}).waitFor()
  await picker.selectOption({label:'同名 · 乙'})
  await tag.fill('第二项')
  const before = await status.innerText()
  release()
  const response = await ack
  assert.deepEqual(await response.json(),{changed:true})
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
  assert.equal(await status.innerText(),before)
  assert.equal(await picker.inputValue(),b.id)
  assert.equal(await tag.inputValue(),'第二项')
  assert.ok(await submit.isEnabled())
  const first = {id:a.id,revision:a.revision,tag:'第一项'}
  assert.deepEqual(posts,[first])
  await submit.click()
  await status.filter({hasText:'已添加，请重新读取'}).waitFor()
  assert.deepEqual(posts,[first,{id:b.id,revision:b.revision,tag:'第二项'}])
  assert.equal(reads,2)
})

test('DN-042: an interrupted tag POST is not replayed on reconnect and needs a fresh selection', async t => {
  const target = {id:'note-a',title:'同名',folderPath:'甲',revision:7}
  const sibling = {id:'note-b',title:'同名',folderPath:'乙',revision:9}
  const current = {...target,revision:8}
  const posts = []
  let socket, interrupt, reads = 0
  const pending = new Promise(resolve => { interrupt = resolve })
  const page = await workbench(t, {
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (path !== '/api/note-tags') return false
      if (req.method() === 'GET') {
        await route.fulfill({json:++reads === 1 ? [target,sibling] : [sibling,current]})
      } else if (req.method() === 'POST') {
        posts.push(req.postDataJSON())
        if (posts.length === 1) {
          await pending
          await route.abort('internetdisconnected')
        } else await route.fulfill({json:{changed:true}})
      } else return false
      return true
    },
  })
  await page.getByRole('button',{name:'给笔记加标签'}).click()
  const panel = page.getByRole('dialog',{name:'给笔记加标签'})
  const picker = panel.getByLabel('选择笔记'), tag = panel.getByLabel('新增标签')
  const submit = panel.getByRole('button',{name:'添加标签',exact:true})
  const reload = panel.getByRole('button',{name:'重新读取'})
  const message = text => panel.getByRole('status').filter({hasText:text}).waitFor()
  const choose = () => picker.selectOption({label:'同名 · 甲'})
  const first = {id:target.id,revision:target.revision,tag:'项目'}
  await message('请选择笔记')
  await choose()
  await tag.fill(first.tag)
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  const isPost = req => req.method() === 'POST' && req.url().endsWith('/api/note-tags')
  const sent = page.waitForRequest(isPost)
  const failed = page.waitForEvent('requestfailed',isPost)
  await submit.click()
  const request = await sent
  await message('正在添加')
  const previous = socket
  await previous.close({code:1000})
  await message('连接未确认')
  interrupt()
  assert.equal(await failed,request)
  assert.ok(await reload.isDisabled())
  assert.ok(await submit.isDisabled())
  await page.clock.runFor(500)
  await message('如曾提交，请在手机核对')
  assert.notEqual(socket,previous)
  await page.clock.runFor(5000)
  assert.equal(reads,1)
  assert.deepEqual(posts,[first])
  assert.ok(await picker.isDisabled())
  assert.ok(await submit.isDisabled())
  await reload.click()
  await message('请选择笔记')
  assert.equal(await picker.inputValue(),'')
  await tag.fill(first.tag)
  assert.ok(await submit.isDisabled())
  await choose()
  assert.equal(await picker.inputValue(),target.id)
  assert.deepEqual(posts,[first])
  await submit.click()
  await message('已添加，请重新读取')
  assert.deepEqual(posts,[first,{...first,revision:current.revision}])
  assert.equal(reads,2)
})

const richDocument = text => ({type:'doc',attrs:{v:2},
  content:[{type:'paragraph',content:[{type:'text',text}]}]})

async function formattingDiary(t, initial, paragraphs = ['甲重点乙']) {
  const id = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', revision = 'a'.repeat(64)
  const title = '排版练习', text = paragraphs.join(' ')
  let phone = {id,title,revision,editable:true,document:initial}
  const writes = []
  let reads = 0
  const page = await workbench(t, {
    diaries:[{id,title,date:'2027-01-01',preview:text}],
    async handle(route,req,path) {
      if (path !== '/api/rich/diaries/'+id) return false
      if (req.method() === 'GET') reads++
      else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        phone = {...phone,...writes.at(-1),revision:(writes.length === 1 ? 'b' : 'c').repeat(64)}
      } else return false
      await route.fulfill({json:phone})
      return true
    },
  })
  const card = page.locator('.note').filter({hasText:title})
  await card.click()
  const body = page.locator('.ProseMirror[contenteditable=true]')
  await body.waitFor()
  assert.deepEqual(await body.locator(':scope > p').allTextContents(),paragraphs)
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  const tool = name => page.getByRole('button',{name,exact:true}).click()
  async function selectMiddle() {
    await body.locator('p').click({position:{x:2,y:8}})
    for (const key of ['Home','ArrowRight','Shift+ArrowRight','Shift+ArrowRight']) {
      await page.keyboard.press(key)
    }
    assert.equal(await page.evaluate(() => getSelection().toString()),'重点')
  }
  return {page,body,card,tool,selectMiddle,title,text,revision,writes,readCount:() => reads}
}

test('DN-184: Shift+Enter keeps a line break inside a paragraph while Enter splits it on diary reload', async t => {
  const first = {type:'text',text:'甲',marks:[{type:'bold'}]}
  const middle = {type:'text',text:'重点'}
  const last = {type:'text',text:'乙',marks:[{type:'italic'}]}
  const initial = richDocument('甲重点乙')
  initial.content[0].content = [first,middle,last]
  const {page,body,card,tool,title,revision,writes,readCount} = await formattingDiary(t,initial)
  const paragraphs = body.locator(':scope > p')
  // Let the editor observe the browser's selectionchange before handling Enter.
  async function moveCaret(key, text, offset) {
    await page.evaluate(([text,offset]) => {
      window.caretMoved = false
      document.addEventListener('selectionchange',function check() {
        const selection = getSelection()
        if (!selection.isCollapsed || selection.anchorNode?.textContent !== text ||
            selection.anchorOffset !== offset) return
        document.removeEventListener('selectionchange',check)
        window.caretMoved = true
      })
    },[text,offset])
    await page.keyboard.press(key)
    await page.waitForFunction(() => window.caretMoved,undefined,{timeout:3000})
  }
  await page.clock.resume()
  await body.click()
  await page.keyboard.press('Home')
  await moveCaret('ArrowRight','甲',1)
  await page.keyboard.press('Shift+Enter')
  assert.equal(await paragraphs.count(),1)
  assert.equal(await paragraphs.first().innerText(),'甲\n重点乙')
  await moveCaret('Control+End','乙',1)
  await moveCaret('ArrowLeft','重点',2)
  await page.keyboard.press('Enter')
  assert.equal(await paragraphs.count(),2)
  assert.deepEqual(writes,[])
  await tool('保存到手机')
  await page.locator('.save-state').filter({hasText:'已保存到手机'}).waitFor()
  const expected = {type:'doc',attrs:{v:2},content:[
    {type:'paragraph',content:[first,{type:'hardBreak'},middle]},
    {type:'paragraph',content:[last]},
  ]}
  assert.deepEqual(writes,[{title,revision,document:expected}])
  const original = await body.elementHandle()
  await card.click()
  await original.waitForElementState('hidden')
  await paragraphs.nth(1).waitFor()
  assert.equal(readCount(),2)
  assert.deepEqual(await paragraphs.allInnerTexts(),['甲\n重点','乙'])
  assert.equal(await paragraphs.first().locator('br').count(),1)
  assert.equal(await paragraphs.first().locator('strong').innerText(),'甲')
  assert.equal(await paragraphs.last().locator('em').innerText(),'乙')
  await page.clock.runFor(5000)
  assert.equal(writes.length,1)
})

test('DN-184: change only the middle paragraph to a heading and back across diary reloads', async t => {
  const paragraphs = ['开头参考','重点摘要','结尾说明']
  const href = 'https://example.invalid/source'
  const initial = richDocument(paragraphs[0])
  initial.content.push(...richDocument(paragraphs[1]).content,...richDocument(paragraphs[2]).content)
  initial.content[0].content[0].marks = [{type:'link',attrs:{href}}]
  initial.content[1].content[0].marks = [{type:'bold'}]
  initial.content[2].content[0].marks = [{type:'italic'}]
  const heading = structuredClone(initial)
  Object.assign(heading.content[1],{type:'heading',attrs:{level:2}})
  const {page,body,card,tool,title,revision,writes,readCount} = await formattingDiary(t,initial,paragraphs)
  const expected = []
  for (const asHeading of [true,false]) {
    await body.locator('strong').click()
    await tool(asHeading ? '标题' : '正文')
    const middle = body.locator(asHeading ? 'h2 > strong' : 'p > strong')
    await middle.waitFor()
    await tool('保存到手机')
    await page.locator('.save-state').filter({hasText:'已保存到手机'}).waitFor()
    expected.push({title,revision:asHeading ? revision : 'b'.repeat(64),document:asHeading ? heading : initial})
    assert.deepEqual(writes,expected)
    const original = await body.elementHandle()
    await card.click()
    await original.waitForElementState('hidden')
    await middle.waitFor()
    assert.equal(readCount(),expected.length+1)
    const blocks = body.locator(':scope > *')
    assert.deepEqual(await blocks.allTextContents(),paragraphs)
    assert.deepEqual(await blocks.evaluateAll(nodes => nodes.map(n => n.localName)),
      ['p',asHeading ? 'h2' : 'p','p'])
    assert.equal(await blocks.first().locator('a').getAttribute('href'),href)
    assert.equal(await middle.innerText(),paragraphs[1])
    assert.equal(await blocks.last().locator('em').innerText(),paragraphs[2])
  }
  await page.clock.runFor(5000)
  assert.deepEqual(writes,expected)
})

test('DN-184: add and remove a link on bold text without changing adjacent formatting across saves', async t => {
  const initial = richDocument('甲重点乙')
  initial.content[0].content = [
    {type:'text',text:'甲',marks:[{type:'italic'}]},
    {type:'text',text:'重点',marks:[{type:'bold'}]},
    {type:'text',text:'乙'},
  ]
  const {page,body,card,tool,selectMiddle,title,text,revision,writes,readCount} = await formattingDiary(t,initial)
  const href = 'https://example.invalid/reference'
  const linked = structuredClone(initial)
  linked.content[0].content[1].marks.unshift({type:'link',attrs:{href}})
  const expected = []
  for (const adding of [true,false]) {
    await selectMiddle()
    if (adding) page.once('dialog', dialog => dialog.accept(href))
    await tool(adding ? '链接' : '取消链接')
    await tool('保存到手机')
    await page.locator('.save-state').filter({hasText:'已保存到手机'}).waitFor()
    expected.push({title,revision:adding ? revision : 'b'.repeat(64),document:adding ? linked : initial})
    assert.deepEqual(writes,expected)
    const original = await body.elementHandle()
    await card.click()
    await original.waitForElementState('hidden')
    await body.locator('strong').waitFor()
    assert.equal(readCount(),expected.length+1)
    assert.equal(await body.innerText(),text)
    assert.deepEqual(await body.locator('em').allTextContents(),['甲'])
    assert.deepEqual(await body.locator('strong').allTextContents(),['重点'])
    assert.deepEqual(await body.locator('a').allTextContents(),adding ? ['重点'] : [])
    if (adding) assert.equal(await body.locator('a').getAttribute('href'),href)
  }
  await page.clock.runFor(5000)
  assert.deepEqual(writes,expected)
})

test('DN-184: bold only the selected text, undo, redo and reopen the saved diary', async t => {
  const {page,body,card,tool,selectMiddle,title,text,revision,writes,readCount} = await formattingDiary(t,richDocument('甲重点乙'))
  await selectMiddle()
  const bold = body.locator('strong')
  await tool('粗体')
  assert.deepEqual(await bold.allTextContents(),['重点'])
  await tool('撤销')
  assert.equal(await bold.count(),0)
  assert.equal(await body.innerText(),text)
  await tool('重做')
  assert.deepEqual(await bold.allTextContents(),['重点'])
  assert.deepEqual(writes,[])
  await tool('保存到手机')
  await page.locator('.save-state').filter({hasText:'已保存到手机'}).waitFor()
  const expected = richDocument(text)
  expected.content[0].content = [
    {type:'text',text:'甲'}, {type:'text',text:'重点',marks:[{type:'bold'}]}, {type:'text',text:'乙'},
  ]
  assert.deepEqual(writes,[{title,revision,document:expected}])
  const original = await body.elementHandle()
  await card.click()
  await original.waitForElementState('hidden')
  await bold.waitFor()
  assert.equal(readCount(),2)
  assert.equal(await body.innerText(),text)
  assert.deepEqual(await bold.allTextContents(),['重点'])
  await page.clock.runFor(5000)
  assert.equal(writes.length,1)
})

async function cycleLayouts(page, workspace, check) {
  assert.equal(await workspace.getAttribute('data-layout'),'A')
  for (const name of ['B 两栏','C 专注','A 三栏']) {
    const button = page.getByRole('button',{name,exact:true})
    await button.click()
    assert.equal(await button.getAttribute('aria-pressed'),'true')
    assert.equal(await workspace.getAttribute('data-layout'),name[0])
    await check(name[0])
  }
}

for (const conflict of [false,true]) {
  test('DN-329: diary layouts preserve selection and pending save through '+(conflict?'conflict':'ACK'), async t => {
    const id = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', revision = 'a'.repeat(64)
    const diaries = ['Sibling','Target'].map((preview,i) => ({
      id:i ? id : id.slice(0,-1)+'3',title:'Same',date:'2026-01-02',preview,
    }))
    const writes = []
    let release, reads = 0
    const gate = new Promise(resolve => { release = resolve })
    const page = await workbench(t, {
      diaries,
      async handle(route,req,path) {
        if (path !== '/api/rich/diaries/'+id) return false
        if (req.method() === 'GET') {
          reads++
          await route.fulfill({json:{id,title:'Same',revision,editable:true,document:richDocument('Original')}})
        } else if (req.method() === 'PUT') {
          writes.push(req.postDataJSON())
          await gate
          await route.fulfill(conflict ? {status:409,json:{error:'stale_revision'}}
            : {json:{...writes[0],id,editable:true,revision:'b'.repeat(64)}})
        } else return false
        return true
      },
    })
    await page.locator('.note').filter({hasText:'Target'}).click()
    const title = page.getByLabel('日记标题'), body = page.locator('.ProseMirror[contenteditable=true]')
    const status = page.locator('.save-state'), original = await body.elementHandle()
    await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
    await title.fill('Edited')
    await body.click()
    await page.keyboard.press('Control+End')
    await page.keyboard.type(' Draft')
    await page.keyboard.press('Shift+Home')
    const selection = () => page.evaluate(() => window.getSelection().toString())
    assert.equal(await selection(),'Original Draft')

    async function cycle(checkFocus = false) {
      const before = await status.innerText()
      await cycleLayouts(page,page.locator('.ordinary-app'),async layout => {
        assert.equal(await page.locator('.note.selected small').textContent(),'Target')
        assert.equal(await page.locator('.record-list').isVisible(),layout !== 'C')
        assert.equal(await title.inputValue(),'Edited')
        assert.equal(await body.innerText(),'Original Draft')
        assert.ok(await body.evaluate((el,prev) => el === prev,original))
        if (checkFocus) {
          assert.ok(await body.evaluate(el => el === document.activeElement))
          assert.equal(await selection(),'Original Draft')
        }
        assert.equal(await status.innerText(),before)
      })
    }
    assert.match(await status.innerText(),/未保存/)
    await cycle(true)
    assert.deepEqual(writes,[])
    await page.getByRole('button',{name:'保存到手机',exact:true}).click()
    await page.getByRole('button',{name:'保存中…',exact:true}).waitFor()
    await cycle()
    assert.doesNotMatch(await status.innerText(),/已保存到手机/)
    release()
    await status.filter({hasText:conflict ? '放弃草稿并读取手机版本' : '已保存到手机'}).waitFor()
    await cycle()
    await page.clock.runFor(5000)
    assert.equal(reads,1)
    assert.deepEqual(writes,[{title:'Edited',document:richDocument('Original Draft'),revision}])
  })
}

test('DN-329: long record layouts keep the selected month and visible block without I/O', async t => {
  const id = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', month = '2025-09'
  const topics = [{id,title:'合成主题',months:['2025-08',month],legacyCount:0}]
  const blocks = Array.from({length:40},(_,i) => {
    const time = Date.parse(month+'-10T08:00:00Z')+i*60000
    return {topicId:id,monthKey:month,blockId:'block-actual-'+i,revisionId:'revision-actual-'+i,
      parentRevisionId:null,kind:'entry',dayKey:month+'-10',deleted:false,
      createdAtMs:time,occurredAtMs:time,editedAtMs:time,
      document:richDocument('合成记录 '+i+' '+'这是一段合成的长文本。'.repeat(23))}
  })
  const page = await workbench(t, {
    topics,
    async handle(route,req,path) {
      if (req.method() !== 'GET' || !path.startsWith('/api/v3/months/'+id+'/')) return false
      const monthKey = path.split('/').pop()
      await route.fulfill({json:{schemaVersion:1,topicId:id,monthKey,syncState:'local_only',
        blocks:monthKey === month ? blocks : []}})
      return true
    },
  })
  await page.getByRole('button',{name:'长期记录',exact:true}).click()
  await page.getByRole('button',{name:month,exact:true}).click()
  const target = page.locator('[data-block-id="block-actual-19"]')
  const original = await target.elementHandle()
  await page.getByLabel('搜索本月记录').fill('合成记录')
  await target.evaluate(el => el.scrollIntoView({block:'center'}))
  const position = () => target.evaluate(el => {
    const main = el.closest('main'), row = el.getBoundingClientRect(), view = main.getBoundingClientRect()
    return {scroll:main.scrollTop,offset:Math.round(row.top-view.top),visible:row.top < view.bottom && row.bottom > view.top}
  })
  const before = await position(), requests = []
  assert.ok(before.scroll > 0 && before.visible)
  page.on('request',req => requests.push(req.method()+' '+req.url()))
  await cycleLayouts(page,page.locator('.month-layout'),async () => {
    assert.equal(await page.getByLabel('选择月份').inputValue(),month)
    assert.equal(await page.locator('.month-history [aria-pressed=true]').textContent(),month)
    assert.equal(await page.locator('.topic-list .selected strong').textContent(),'合成主题')
    assert.equal(await page.getByLabel('搜索本月记录').inputValue(),'合成记录')
    assert.ok(await target.evaluate((el,prev) => el === prev,original))
    assert.ok((await position()).visible)
  })
  assert.deepEqual(await position(),before)
  assert.deepEqual(requests,[])
})

async function monthSearchFixture(t,onEdit) {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const first = monthKey+'-08', next = monthKey+'-09'
  const blocks = Array.from({length:52},(_,i) => {
    const dayKey = i < 51 ? first : next
    const time = Date.parse(dayKey+'T08:00:43.789Z')+i*60000
    const text = i >= 49 ? '复查 '+(i+1) : '观察 '+(i+1)
    return {topicId,monthKey,blockId:'entry-block-'+i,revisionId:'entry-revision-'+i,
      parentRevisionId:null,kind:'entry',dayKey,deleted:false,createdAtMs:time,
      occurredAtMs:time,editedAtMs:time,document:richDocument(text)}
  })
  let reads = 0, sequence = 0, socket
  const notifyUpdate = () => socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',
    sequence:++sequence,kind:'updated',id:topicId,source:'local'}))
  const page = await workbench(t,{
    onSocket: ws => { socket = ws },
    topics:[{id:topicId,title:'日常观察',months:[monthKey],legacyCount:0}],
    async handle(route,req,path) {
      const monthPath = '/api/v3/months/'+topicId+'/'+monthKey
      if (onEdit && req.method() === 'POST' && path === monthPath+'/revisions') {
        await onEdit(route,req.postDataJSON())
        return true
      }
      if (req.method() !== 'GET' || path !== monthPath) return false
      reads++
      await route.fulfill({json:{schemaVersion:1,topicId,monthKey,syncState:'local_only',
        blocks:[...blocks].reverse()}})
      return true
    },
  })
  await page.clock.setFixedTime(new Date(first+'T08:00:00Z'))
  await page.getByRole('button',{name:'长期记录',exact:true}).click()
  const more = page.getByRole('button',{name:'再显示 50 条',exact:true})
  const search = page.getByLabel('搜索本月记录')
  const timeline = page.locator('.month-timeline')
  const order = () => timeline.locator('.day-heading, [data-block-id]').evaluateAll(nodes =>
    nodes.map(node => node.dataset.blockId ?? node.textContent))
  await more.waitFor()
  return {page,search,timeline,more,order,blocks,first,next,notifyUpdate,readCount:() => reads}
}

async function appendMonthFixture(t) {
  const writes = []
  const {page,blocks,first,timeline,readCount} = await monthSearchFixture(t,async (route,payload) => {
    writes.push(payload)
    const {operationId,...revision} = payload
    const {topicId,monthKey} = blocks[0]
    const block = {...revision,topicId,monthKey,createdAtMs:payload.occurredAtMs,
      editedAtMs:payload.occurredAtMs}
    blocks.push(block)
    await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block}})
  })
  return {page,writes,first,timeline,readCount}
}

test('DN-184/DN-010: keyboard navigation stays inside append and Escape cancellation preserves the draft for Ctrl+S', async t => {
  const {page,writes,first,timeline,readCount} = await appendMonthFixture(t)
  await page.getByRole('button',{name:'＋ 追加记录'}).press('Enter')
  const dialog = page.getByRole('dialog',{name:'追加记录'})
  const body = dialog.locator('.ProseMirror')
  const focused = locator => locator.evaluate(el => el === document.activeElement)
  await dialog.waitFor()
  await page.keyboard.press('Shift+Tab')
  assert.ok(await focused(dialog.getByRole('button',{name:'保存到手机'})))
  await page.keyboard.press('Tab')
  assert.ok(await focused(dialog.getByRole('button',{name:'关闭'})))
  for (let i = 0; i < 50 && !await focused(body); i++) {
    await page.keyboard.press('Tab')
    assert.ok(await dialog.evaluate(el => el.contains(document.activeElement)))
  }
  assert.ok(await focused(body))
  await page.keyboard.insertText('键盘追加')
  const prompts = []
  page.once('dialog',prompt => {
    prompts.push(prompt.message())
    return prompt.dismiss()
  })
  await page.keyboard.press('Escape')
  assert.equal(prompts.length,1)
  assert.match(prompts[0],/放弃当前未保存的草稿/)
  assert.equal(await body.innerText(),'键盘追加')
  assert.ok(await focused(body))
  assert.equal(writes.length,0)
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('继续')
  await page.keyboard.press('Control+s')
  await dialog.waitFor({state:'detached'})
  const row = timeline.locator('.month-block').filter({hasText:'键盘追加继续'})
  await row.waitFor()
  assert.equal(readCount(),2)
  assert.equal(writes.length,1)
  assert.equal(writes[0].kind,'entry')
  assert.equal(writes[0].parentRevisionId,null)
  assert.equal(writes[0].dayKey,first)
  assert.deepEqual(writes[0].document,richDocument('键盘追加继续'))
  assert.equal(await row.getAttribute('data-block-id'),writes[0].blockId)
})

test('DN-013/DN-187: an incomplete event time keeps the append draft until midnight is explicitly entered', async t => {
  const {page,writes,first,timeline,readCount} = await appendMonthFixture(t)
  await page.getByRole('button',{name:'＋ 追加记录'}).click()
  const dialog = page.getByRole('dialog',{name:'追加记录'})
  const body = dialog.locator('.ProseMirror')
  const time = dialog.getByLabel('事件时间')
  const save = dialog.getByRole('button',{name:'保存到手机'})
  await body.click()
  await page.keyboard.insertText('午夜观察')
  await time.fill('')
  await save.click()
  await dialog.getByRole('status').filter({hasText:'请选择有效的日期和时间'}).waitFor()
  assert.equal(writes.length,0)
  assert.equal(await body.innerText(),'午夜观察')
  assert.equal(await dialog.getByLabel('事件日期').inputValue(),first)
  assert.equal(await time.inputValue(),'')

  await time.fill('00:00')
  await save.click()
  await dialog.waitFor({state:'detached'})
  await page.getByText('已保存到手机',{exact:true}).waitFor()
  const row = timeline.locator('.month-block').filter({hasText:'午夜观察'})
  await row.waitFor()
  assert.equal(readCount(),2)
  assert.equal(writes.length,1)
  const [entry] = writes
  assert.equal(entry.parentRevisionId,null)
  assert.equal(entry.kind,'entry')
  assert.equal(entry.dayKey,first)
  assert.equal(entry.occurredAtMs,await page.evaluate(day => Date.parse(day+'T00:00:00'),first))
  assert.deepEqual(entry.document,richDocument('午夜观察'))
  assert.equal(await row.getAttribute('data-block-id'),entry.blockId)
})

test('DN-011: monthly search and show more preserve one ordered day across the first 50 entries', async t => {
  const {page,search,timeline,more,order,blocks,first,next,readCount} = await monthSearchFixture(t)
  const ids = blocks.map(b => b.blockId)
  assert.deepEqual(await order(),[first,...ids.slice(0,50)])
  await search.fill('复查')
  await more.waitFor({state:'hidden'})
  assert.deepEqual(await order(),[first,ids[49],ids[50],next,ids[51]])
  assert.match(await timeline.locator('[data-block-id="entry-block-50"]').innerText(),/复查 51/)
  await search.fill('无匹配的观察')
  await page.getByText('本月没有匹配的记录。',{exact:true}).waitFor()
  assert.deepEqual(await order(),[])
  await search.fill('')
  await more.press('Enter')
  await more.waitFor({state:'hidden'})
  assert.deepEqual(await order(),[first,...ids.slice(0,51),next,ids[51]])
  assert.equal(readCount(),1)
})

test('DN-011/DN-013/DN-187: editing the 51st entry after changing search preserves its identity, day and milliseconds', async t => {
  const writes = []
  const {page,search,timeline,more,order,blocks,first,next,readCount} = await monthSearchFixture(t,async (route,payload) => {
    writes.push(payload)
    const index = blocks.findIndex(b => b.blockId === payload.blockId)
    const saved = {...blocks[index],...payload,editedAtMs:blocks[index].editedAtMs+60000}
    blocks[index] = saved
    await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block:saved}})
  })
  const original = blocks[50], ids = blocks.map(b => b.blockId)
  const row = i => timeline.locator('[data-block-id="'+ids[i]+'"]')
  await search.fill('复查 50')
  await row(49).waitFor()
  await search.fill('复查 51')
  await row(50).waitFor()
  assert.deepEqual(await order(),[first,original.blockId])
  await timeline.getByRole('button',{name:'编辑记录'}).click()
  const dialog = page.getByRole('dialog',{name:'编辑记录'})
  const editor = dialog.locator('.ProseMirror')
  // The control displays minutes, but a body-only edit must send the exact phone timestamp.
  assert.equal(original.occurredAtMs % 60000,43789)
  const clock = await page.evaluate(ms => new Date(ms).toTimeString().slice(0,5),original.occurredAtMs)
  assert.equal(await dialog.getByLabel('事件时间').inputValue(),clock)
  await editor.getByText('复查 51',{exact:true}).waitFor()
  await editor.click()
  await page.keyboard.press('Control+a')
  await page.keyboard.insertText('核实完成')
  assert.deepEqual(writes,[])
  await dialog.getByRole('button',{name:'保存到手机',exact:true}).click()
  await dialog.waitFor({state:'hidden'})
  await page.getByText('本月没有匹配的记录。',{exact:true}).waitFor()
  assert.equal(await search.inputValue(),'复查 51')
  assert.equal(readCount(),2)
  assert.equal(writes.length,1)
  const [sent] = writes
  assert.equal(sent.blockId,original.blockId)
  assert.equal(sent.parentRevisionId,original.revisionId)
  assert.equal(sent.dayKey,first)
  assert.equal(sent.occurredAtMs,original.occurredAtMs)
  assert.equal(sent.deleted,false)
  assert.deepEqual(sent.document,richDocument('核实完成'))
  await search.fill('')
  await more.click()
  await row(50).getByText('核实完成',{exact:true}).waitFor()
  assert.deepEqual(await order(),[first,...ids.slice(0,51),next,ids[51]])
  assert.equal(await row(49).locator('.rich-preview').innerText(),'复查 50')
  assert.equal(await row(51).locator('.rich-preview').innerText(),'复查 52')
  assert.equal(readCount(),2)
  assert.equal(writes.length,1)
})

async function editableMonthFixture(t) {
  const writes = []
  const fixture = await monthSearchFixture(t,async (route,payload) => {
    const {blocks} = fixture
    writes.push(payload)
    const index = blocks.findIndex(b => b.blockId === payload.blockId)
    const {operationId,...revision} = payload
    const block = {...blocks[index],...revision,editedAtMs:blocks[index].editedAtMs+60000}
    blocks[index] = block
    await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block}})
  })
  return {...fixture,writes}
}

test('DN-015/DN-011/DN-186: live edits change monthly search matches without retargeting an identical result', async t => {
  const {page,search,timeline,order,blocks,first,next,notifyUpdate,writes,readCount} = await editableMonthFixture(t)
  const ids = blocks.map(b => b.blockId)
  function phoneEdit(index,text) {
    const old = blocks[index]
    blocks[index] = {...old,parentRevisionId:old.revisionId,revisionId:'phone-revision-'+index,
      editedAtMs:old.editedAtMs+60000,document:richDocument(text)}
    notifyUpdate()
  }
  await search.fill('复查')
  assert.deepEqual(await order(),[first,ids[49],ids[50],next,ids[51]])
  phoneEdit(51,'已完成')
  await timeline.locator('[data-block-id="'+ids[51]+'"]').waitFor({state:'detached'})
  assert.deepEqual(await order(),[first,ids[49],ids[50]])
  phoneEdit(0,'复查 50')
  await timeline.locator('[data-block-id="'+ids[0]+'"]').waitFor()
  assert.equal(await search.inputValue(),'复查')
  assert.deepEqual(await order(),[first,ids[0],ids[49],ids[50]])
  const previews = timeline.locator('.rich-preview')
  assert.deepEqual(await previews.allInnerTexts(),['复查 50','复查 50','复查 51'])
  assert.equal(writes.length,0)

  await timeline.getByRole('button',{name:'编辑记录'}).first().click()
  const dialog = page.getByRole('dialog')
  const body = dialog.locator('.ProseMirror')
  assert.equal(await body.innerText(),'复查 50')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText(' 已核对')
  await dialog.getByRole('button',{name:'保存到手机'}).click()
  await timeline.getByText('复查 50 已核对',{exact:true}).waitFor()
  assert.equal(writes.length,1)
  assert.equal(writes[0].blockId,ids[0])
  assert.equal(writes[0].parentRevisionId,'phone-revision-0')
  assert.deepEqual(await order(),[first,ids[0],ids[49],ids[50]])
  assert.deepEqual(await previews.allInnerTexts(),['复查 50 已核对','复查 50','复查 51'])
  await search.fill('已完成')
  assert.deepEqual(await order(),[next,ids[51]])
  assert.equal(readCount(),4)
})

test('DN-011/DN-013: editing one of two identical timestamps preserves separate same-second entries', async t => {
  const {page,timeline,blocks,first,order,readCount,writes} = await editableMonthFixture(t)
  const base = blocks[0]
  const time = base.occurredAtMs
  // Mirror the existing month ordering: event time, creation time, then block ID.
  // The fixture returns these rows in reverse order.
  const rows = ['z','b','c','a'].map((suffix,i) => ({
    ...base,blockId:'same-second-'+suffix,revisionId:'original-'+suffix,
    occurredAtMs:time+[0,1,1,2][i],createdAtMs:time+100,editedAtMs:time+100,
    document:richDocument('同一秒观察'),
  }))
  blocks.splice(0,blocks.length,...rows)
  await page.getByRole('button',{name:'刷新主题与记录'}).click()
  const previews = timeline.locator('.rich-preview')
  await previews.filter({hasText:'同一秒观察'}).nth(3).waitFor()
  const expected = [first,...rows.map(row => row.blockId)]
  assert.deepEqual(await order(),expected)
  assert.equal(writes.length,0)

  const target = rows[2]
  await timeline.getByRole('button',{name:'编辑记录'}).nth(2).click()
  const dialog = page.getByRole('dialog',{name:'编辑记录'})
  await dialog.locator('.ProseMirror').click()
  await page.keyboard.press('Control+a')
  await page.keyboard.insertText('仅修正第三条')
  await dialog.getByRole('button',{name:'保存到手机'}).click()
  await previews.filter({hasText:'仅修正第三条'}).waitFor()
  assert.equal(readCount(),3)
  assert.equal(writes.length,1)
  assert.equal(writes[0].blockId,target.blockId)
  assert.equal(writes[0].parentRevisionId,target.revisionId)
  assert.equal(writes[0].occurredAtMs,target.occurredAtMs)
  assert.deepEqual(await order(),expected)
  assert.deepEqual(await previews.allInnerTexts(),['同一秒观察','同一秒观察','仅修正第三条','同一秒观察'])
})

test('DN-187: duplicate monthly block IDs lock editing until a valid refresh restores distinct IDs', async t => {
  const {page,timeline,blocks,readCount,writes} = await editableMonthFixture(t)
  const [a,b] = blocks
  const row = block => timeline.locator('[data-block-id="'+block.blockId+'"]')
  const refresh = page.getByRole('button',{name:'刷新主题与记录'})
  const warning = page.getByRole('alert').filter({hasText:'当前内容仅供查看'})
  blocks[0] = {...a,revisionId:'revision-new-a',parentRevisionId:a.revisionId,document:richDocument('甲更新')}
  blocks[1] = {...b,revisionId:'revision-new-b',parentRevisionId:b.revisionId,document:richDocument('乙更新'),
    blockId:a.blockId}
  await refresh.click()
  await warning.waitFor()
  assert.match(await page.locator('.month-layout .save-state').innerText(),/读取到的数据不完整/)
  assert.equal(await timeline.getByText(/甲更新|乙更新/).count(),0)
  for (const [block,text] of [[a,'观察 1'],[b,'观察 2']]) {
    assert.equal(await row(block).locator('.rich-preview').innerText(),text)
    assert.ok(await row(block).getByRole('button',{name:'编辑记录'}).isDisabled())
    assert.ok(await row(block).getByRole('button',{name:'删除记录'}).isDisabled())
  }
  assert.ok(await page.getByRole('button',{name:'＋ 追加记录'}).isDisabled())
  assert.equal(readCount(),2)
  assert.deepEqual(writes,[])

  // Change only the duplicate ID. The new documents and revisions stay identical.
  blocks[1].blockId = b.blockId
  await refresh.click()
  await row(b).getByText('乙更新',{exact:true}).waitFor()
  await warning.waitFor({state:'hidden'})
  assert.equal(await row(a).locator('.rich-preview').innerText(),'甲更新')
  assert.equal(readCount(),3)
  assert.deepEqual(writes,[])
  await row(b).getByRole('button',{name:'编辑记录'}).click()
  const dialog = page.getByRole('dialog',{name:'编辑记录'})
  await dialog.locator('.ProseMirror').click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('补充')
  await dialog.getByRole('button',{name:'保存到手机'}).click()
  await row(b).getByText('乙更新补充',{exact:true}).waitFor()
  assert.equal(await row(a).locator('.rich-preview').innerText(),'甲更新')
  assert.equal(writes.length,1)
  assert.equal(writes[0].blockId,b.blockId)
  assert.equal(writes[0].parentRevisionId,'revision-new-b')
  assert.deepEqual(writes[0].document,richDocument('乙更新补充'))
})

test('DN-187: a same-text sibling ACK cannot confirm a long record edit or retarget its retry', async t => {
  const writes = []
  const {page,search,timeline,order,blocks,first,readCount} = await monthSearchFixture(t,async (route,payload) => {
    writes.push(payload)
    if (writes.length === 1) {
      // Model one committed edit. Only the block ID in the first reply is wrong.
      const {operationId,...revision} = payload
      blocks[48] = {...original,...revision,editedAtMs:original.editedAtMs+60000}
    }
    const block = writes.length === 1 ? {...blocks[48],blockId:sibling.blockId} : blocks[48]
    await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block}})
  })
  const original = blocks[48], sibling = blocks[49]
  await search.fill('观察 49')
  const target = timeline.locator('[data-block-id="'+original.blockId+'"]')
  await target.getByRole('button',{name:'编辑记录'}).click()
  const dialog = page.getByRole('dialog',{name:'编辑记录'})
  const body = dialog.locator('.ProseMirror')
  await body.click()
  await page.keyboard.press('Control+a')
  await page.keyboard.insertText('复查 50')
  await dialog.getByRole('button',{name:'保存到手机',exact:true}).click()
  await dialog.getByRole('alert').filter({hasText:'保存结果尚未确认'}).waitFor()
  assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
  assert.equal(await body.innerText(),'复查 50')
  assert.equal(await target.locator('.rich-preview').innerText(),'观察 49')
  assert.equal(readCount(),1)
  assert.equal(writes.length,1)
  const [sent] = writes
  assert.ok(sent.operationId && sent.revisionId)
  assert.equal(sent.blockId,original.blockId)
  assert.equal(sent.parentRevisionId,original.revisionId)
  assert.deepEqual(sent.document,sibling.document)

  await dialog.getByRole('button',{name:'验证授权并重试保存'}).click()
  await page.getByText('已保存到手机',{exact:true}).waitFor()
  await page.getByText('本月没有匹配的记录。',{exact:true}).waitFor()
  await search.fill('复查 50')
  await target.waitFor()
  assert.deepEqual(await order(),[first,original.blockId,sibling.blockId])
  assert.deepEqual(await timeline.locator('.rich-preview').allInnerTexts(),['复查 50','复查 50'])
  assert.equal(readCount(),2)
  assert.deepEqual(writes,[sent,sent])
})

test('DN-015/DN-011: changing months from search hides old actions until the new entry loads', async t => {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2'
  const source = '2025-08', destination = '2025-09'
  const path = '/api/v3/months/'+topicId+'/'
  let release
  const gate = new Promise(resolve => { release = resolve })
  const reads = []
  const page = await workbench(t,{
    topics:[{id:topicId,title:'日常观察',months:[source,destination],legacyCount:0}],
    async handle(route,req,url) {
      if (req.method() !== 'GET' || ![path+source,path+destination].includes(url)) return false
      const monthKey = url.slice(path.length)
      reads.push(monthKey)
      if (monthKey === destination) await gate
      const texts = monthKey === source ? ['复查旧月','其他观察'] : ['复查新月']
      const blocks = texts.map((text,i) => {
        const dayKey = monthKey+'-08', time = Date.parse(dayKey+'T08:00:00Z')+i*60000
        return {topicId,monthKey,dayKey,blockId:'entry-'+monthKey+'-'+i,revisionId:'revision-'+monthKey+'-'+i,
          parentRevisionId:null,kind:'entry',deleted:false,createdAtMs:time,occurredAtMs:time,
          editedAtMs:time,document:richDocument(text)}
      })
      await route.fulfill({json:{schemaVersion:1,topicId,monthKey,syncState:'local_only',blocks}})
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  const rows = page.locator('.month-block')
  await page.clock.setFixedTime(new Date(source+'-12T12:00:00Z'))
  await button('长期记录').click()
  await rows.nth(1).waitFor()
  // Both months match the term regardless of whether navigation retains the filter.
  await page.getByLabel('搜索本月记录').fill('复查')
  assert.deepEqual(await rows.locator('.rich-preview').allInnerTexts(),['复查旧月'])
  try {
    await button(destination).click()
    await page.locator('.month-main [role=status]').filter({hasText:'正在读取手机记录'}).waitFor()
    assert.equal(await page.getByLabel('选择月份').inputValue(),destination)
    assert.equal(await rows.count(),0)
    assert.equal(await button('编辑记录').count(),0)
    assert.equal(await button('删除记录').count(),0)
    assert.equal(await page.locator('.month-empty').count(),0)
    assert.ok(await button('＋ 追加记录').isDisabled())
  } finally { release() }
  await rows.getByText('复查新月',{exact:true}).waitFor()
  assert.equal(await rows.getAttribute('data-block-id'),'entry-'+destination+'-0')
  await button('编辑记录').click()
  const dialog = page.getByRole('dialog')
  assert.equal(await dialog.getByLabel('事件日期').inputValue(),destination+'-08')
  assert.equal(await dialog.locator('.ProseMirror').innerText(),'复查新月')
  await dialog.getByRole('button',{name:'关闭'}).click()
  assert.deepEqual(reads,[source,destination])
})

test('DN-014/DN-015: only the latest month and topic read can supply the workbench content', {timeout:20000}, async t => {
  const august = '2025-08', september = '2025-09'
  const topics = ['甲','乙'].map((title,i) => ({
    title,id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e'+i,months:[august,september],legacyCount:0,
  }))
  let pending
  const page = await workbench(t, {
    topics,
    async handle(route,req,path) {
      if (!pending || req.method() !== 'GET' || !path.startsWith('/api/v3/months/')) return false
      pending(route)
      pending = null
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  const empty = page.locator('.month-empty')
  const failure = page.locator('.month-main [role=status]').filter({hasText:'未完成操作'})
  async function open(control,topic,month) {
    const requested = new Promise(resolve => { pending = resolve })
    await control.click()
    const route = await requested
    const req = route.request()
    const [topicId,monthKey] = new URL(req.url()).pathname.split('/').slice(-2)
    assert.equal(topicId,topic.id)
    if (month) assert.equal(monthKey,month)
    return async ({text,failed} = {}) => {
      const dayKey = monthKey+'-08', time = Date.parse(dayKey+'T08:00:00Z')
      const blocks = text ? [{topicId,monthKey,blockId:'block-actual-01',revisionId:'revision-actual-01',
        parentRevisionId:null,kind:'entry',dayKey,deleted:false,createdAtMs:time,occurredAtMs:time,
        editedAtMs:time,document:richDocument(text)}] : []
      const finished = page.waitForEvent('requestfinished',r => r === req)
      await route.fulfill(failed ? {status:503,json:{error:'read_failed'}}
        : {json:{schemaVersion:1,topicId,monthKey,syncState:'local_only',blocks}})
      await finished
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
    }
  }
  async function verify(topic,month,text) {
    assert.equal(await page.getByLabel('选择月份').inputValue(),month)
    assert.equal(await page.locator('.month-heading h1').innerText(),topic.title)
    assert.equal(await page.locator('.month-heading .eyebrow').innerText(),'长期记录 · '+month)
    assert.deepEqual(await page.locator('.month-block .rich-preview').allInnerTexts(),text ? [text] : [])
    assert.equal(await empty.count(),0)
  }

  const [first,second] = topics
  const initial = await open(button('长期记录'),first)
  await initial()
  await empty.waitFor()
  // A -> B -> A yields two distinct requests for the same topic and month.
  const oldA = await open(button(august),first,august)
  const oldB = await open(button(september),first,september)
  const latestA = await open(button(august),first,august)
  await latestA({text:'甲八月新'})
  await verify(first,august,'甲八月新')
  await oldA({text:'甲八月旧'})
  await verify(first,august,'甲八月新')
  await oldB({text:'甲九月旧'})
  await verify(first,august,'甲八月新')

  const previousTopic = await open(button(september),first,september)
  const currentTopic = await open(page.locator('.topic-list button').filter({hasText:second.title}),second,september)
  await currentTopic({text:'乙九月'})
  await previousTopic({text:'甲九月'})
  await verify(second,september,'乙九月')

  const stale = await open(button(august),second,august)
  const latest = await open(button(september),second,september)
  await latest({failed:true})
  await failure.waitFor()
  await stale({text:'乙八月旧'})
  await verify(second,september,'乙九月')
  assert.ok(await failure.isVisible())
  assert.ok(await button('＋ 追加记录').isDisabled())

  const uncached = await open(button(august),second,august)
  await uncached({failed:true})
  await verify(second,august,null)
  assert.ok(await failure.isVisible())
  const retry = await open(button('刷新主题与记录'),second,august)
  await retry()
  await empty.filter({hasText:'本月还没有记录'}).waitFor()
  assert.equal(await failure.count(),0)
})

test('DN-011/DN-187: two confirmed same-day appends keep separate identities and event times',
  t => checkSameDayAppends(t,false))

test('DN-011/DN-187: a rejected second append keeps only its draft until manual retry',
  t => checkSameDayAppends(t,true))

async function checkSameDayAppends(t,rejectSecond) {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const path = '/api/v3/months/'+topicId+'/'+monthKey, dayKey = monthKey+'-08'
  const clocks = ['08:00','09:15','11:30'], texts = ['原记录','第一次追加','第二次追加']
  const writes = [], blocks = []
  let gate, reads = 0
  const page = await workbench(t,{
    topics:[{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}],
    async handle(route,req,url) {
      if (req.method() === 'GET' && url === path) {
        reads++
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey,syncState:'local_only',
          blocks:[...blocks].reverse()}})
      } else if (req.method() === 'POST' && url === path+'/revisions') {
        const payload = req.postDataJSON()
        writes.push(payload)
        if (rejectSecond && writes.length === 2) {
          await route.fulfill({status:422,json:{error:'invalid_month_revision'}})
          return true
        }
        await gate
        const {operationId,...revision} = payload
        const block = {...revision,topicId,monthKey,createdAtMs:payload.occurredAtMs,
          editedAtMs:payload.occurredAtMs}
        blocks.push(block)
        await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block}})
      } else return false
      return true
    },
  })
  const times = await page.evaluate(([day,values]) =>
    values.map(clock => Date.parse(day+'T'+clock+':00')),[dayKey,clocks])
  blocks.push({topicId,monthKey,dayKey,kind:'entry',deleted:false,blockId:'original-block',
    revisionId:'original-revision',parentRevisionId:null,createdAtMs:times[0],
    occurredAtMs:times[0],editedAtMs:times[0],document:richDocument(texts[0])})
  const button = name => page.getByRole('button',{name,exact:true})
  const timeline = page.locator('.month-timeline'), rows = timeline.locator('.month-block')
  await page.clock.setFixedTime(new Date(times[0]))
  await button('长期记录').click()
  await rows.waitFor()
  for (let i = 1; i <= 2; i++) {
    await page.clock.setFixedTime(new Date(times[i]))
    await button('＋ 追加记录').click()
    const dialog = page.getByRole('dialog',{name:'追加记录'})
    const body = dialog.locator('.ProseMirror')
    await body.click()
    await page.keyboard.insertText(texts[i])
    if (rejectSecond && i === 2) {
      await button('保存到手机').click()
      await dialog.getByRole('status').filter({hasText:'未完成操作'}).waitFor()
      assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
      assert.equal(await dialog.getByRole('alert').count(),0)
      assert.equal(await body.innerText(),texts[2])
      assert.ok(await body.isEditable())
      assert.deepEqual(await rows.locator('.rich-preview').allInnerTexts(),texts.slice(0,2))
      assert.equal(await rows.nth(1).getAttribute('data-block-id'),writes[0].blockId)
      const rejected = writes[1]
      assert.deepEqual(rejected.document,richDocument(texts[2]))
      assert.equal(rejected.parentRevisionId,null)
      assert.notEqual(rejected.blockId,writes[0].blockId)
      assert.notEqual(rejected.operationId,writes[0].operationId)
      await body.click()
      await page.keyboard.press('Control+End')
      await page.keyboard.insertText('补充')
      texts[2] += '补充'
      await dialog.getByRole('status').filter({hasText:'未保存的编辑'}).waitFor()
      assert.equal(writes.length,2)
    }
    let release
    gate = new Promise(resolve => {release = resolve})
    const before = reads
    const post = page.waitForRequest(req => req.method() === 'POST')
    await button('保存到手机').click()
    await post
    try {
      assert.equal(await body.innerText(),texts[i])
      assert.equal(await rows.count(),i)
      assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
    } finally { release() }
    await dialog.waitFor({state:'detached'})
    await rows.nth(i).waitFor()
    assert.ok(reads > before)
    await page.getByText('已保存到手机',{exact:true}).waitFor()
    assert.equal(writes.length,rejectSecond && i === 2 ? 3 : i)
    const saved = writes.at(-1)
    assert.ok(saved.operationId && saved.blockId && saved.revisionId)
    assert.equal(saved.parentRevisionId,null)
    assert.equal(saved.kind,'entry')
    assert.equal(saved.deleted,false)
    assert.equal(saved.dayKey,dayKey)
    assert.equal(saved.occurredAtMs,times[i])
    assert.deepEqual(saved.document,richDocument(texts[i]))
    assert.deepEqual(await timeline.locator('.day-heading').allInnerTexts(),[dayKey])
    assert.deepEqual(await rows.evaluateAll(nodes => nodes.map(node => node.dataset.blockId)),
      blocks.map(block => block.blockId))
    assert.deepEqual(await rows.locator('time').allInnerTexts(),clocks.slice(0,i+1))
    assert.deepEqual(await rows.locator('.rich-preview').allInnerTexts(),texts.slice(0,i+1))
  }
  assert.equal(new Set(writes.map(w => w.operationId)).size,writes.length)
  for (const key of ['blockId','revisionId']) assert.equal(new Set(blocks.map(b => b[key])).size,3)
}

test('DN-187: a missing long record topic keeps the draft and never selects its namesake on refresh', async t => {
  const monthKey = '2025-09', dayKey = monthKey+'-12'
  const topics = ['2','3'].map(end => ({id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e'+end,
    title:'同名主题',months:[monthKey],legacyCount:0}))
  const [sibling,target] = topics
  const path = id => '/api/v3/months/'+id+'/'+monthKey
  const writes = [], reads = []
  const page = await workbench(t,{
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && [path(sibling.id),path(target.id)].includes(url)) {
        reads.push(url)
        const topic = topics.find(item => path(item.id) === url)
        if (topic) {
          await route.fulfill({json:{schemaVersion:1,topicId:topic.id,monthKey,syncState:'local_only',blocks:[]}})
          return true
        }
      } else if (req.method() === 'POST' && url === path(target.id)+'/revisions') {
        writes.push(req.postDataJSON())
      } else return false
      await route.fulfill({status:404,json:{error:'topic_not_found'}})
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  const choices = page.locator('.topic-list .note')
  await page.clock.install({time:new Date(dayKey+'T12:00:00Z')})
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  const selected = page.waitForResponse(r => new URL(r.url()).pathname === path(target.id))
  await choices.nth(1).click()
  await selected
  await button('＋ 追加记录').click()
  const dialog = page.getByRole('dialog',{name:'追加记录'})
  const body = dialog.locator('.ProseMirror')
  await body.click()
  await page.keyboard.insertText('仅属于第二个主题')
  // The month API reports an unavailable topic, not a specific archive state.
  topics.pop()
  await button('保存到手机').click()
  await dialog.getByRole('status').filter({hasText:'不可访问'}).waitFor()
  page.once('dialog',prompt => prompt.dismiss())
  await dialog.getByRole('button',{name:'关闭'}).click()
  await page.clock.fastForward(5000)
  assert.equal(await body.innerText(),'仅属于第二个主题')
  assert.equal(await dialog.getByLabel('事件日期').inputValue(),dayKey)
  assert.ok(await choices.first().isDisabled())
  assert.ok(await choices.nth(1).evaluate(el => el.classList.contains('selected')))
  assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
  assert.equal(writes.length,1)
  assert.deepEqual(writes[0].document,richDocument('仅属于第二个主题'))

  page.once('dialog',prompt => prompt.accept())
  await dialog.getByRole('button',{name:'关闭'}).click()
  await button('刷新主题与记录').click()
  await choices.nth(1).waitFor({state:'detached'})
  await page.locator('.month-main .save-state').filter({hasText:'不可访问'}).waitFor()
  assert.equal(await choices.count(),1)
  assert.equal(await page.locator('.topic-list .selected').count(),0)
  assert.ok(await button('＋ 追加记录').isDisabled())
  assert.deepEqual(reads,[path(sibling.id),path(target.id),path(target.id)])
  assert.equal(writes.length,1)
})

test('DN-187: cancelling browser reload keeps a long record append on its selected topic and date', async t => {
  const monthKey = '2025-09', dayKey = monthKey+'-12'
  const topics = ['2','3'].map(end => ({id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e'+end,
    title:'同名主题',months:[monthKey],legacyCount:0}))
  const topicId = topics[1].id, path = '/api/v3/months/'+topicId+'/'+monthKey
  const prompts = [], writes = [], blocks = []
  const page = await workbench(t,{
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith('/api/v3/months/')) {
        const [id,month] = url.split('/').slice(-2)
        await route.fulfill({json:{schemaVersion:1,topicId:id,monthKey:month,
          syncState:'local_only',blocks:url === path ? blocks : []}})
      } else if (req.method() === 'POST' && url === path+'/revisions') {
        const payload = req.postDataJSON()
        writes.push(payload)
        const {operationId,...revision} = payload
        const block = {...revision,topicId,monthKey,createdAtMs:payload.occurredAtMs,
          editedAtMs:payload.occurredAtMs}
        blocks.push(block)
        await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block}})
      } else return false
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  await page.clock.setFixedTime(new Date(monthKey+'-20T12:00:00Z'))
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  const target = page.locator('.topic-list .note').nth(1)
  const selected = page.waitForResponse(r => new URL(r.url()).pathname === path)
  await target.click()
  await selected
  await button('＋ 追加记录').click()
  const dialog = page.getByRole('dialog',{name:'追加记录'})
  const body = dialog.locator('.ProseMirror')
  await dialog.getByLabel('事件日期').fill(dayKey)
  await dialog.getByLabel('事件时间').fill('09:35')
  await body.click()
  await page.keyboard.insertText('刷新前')
  // A cancelled reload has no new load event. Wait for the browser dialog instead.
  const prompt = page.waitForEvent('dialog')
  const refresh = page.evaluate(() => window.location.reload())
  const confirmation = await prompt
  prompts.push(confirmation.type())
  await confirmation.dismiss()
  await refresh
  assert.deepEqual(prompts,['beforeunload'])
  assert.equal(await body.innerText(),'刷新前')
  assert.equal(await dialog.getByLabel('事件日期').inputValue(),dayKey)
  assert.equal(await dialog.getByLabel('事件时间').inputValue(),'09:35')
  assert.ok(await target.evaluate(el => el.classList.contains('selected')))
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('继续编辑')
  assert.deepEqual(writes,[])
  await dialog.getByRole('button',{name:'保存到手机'}).click()
  await dialog.waitFor({state:'detached'})
  await page.getByText('已保存到手机',{exact:true}).waitFor()
  const row = page.locator('.month-block')
  await row.waitFor()
  assert.equal(writes.length,1)
  const [saved] = writes
  assert.equal(saved.kind,'entry')
  assert.equal(saved.parentRevisionId,null)
  assert.equal(saved.deleted,false)
  assert.equal(saved.dayKey,dayKey)
  assert.equal(saved.occurredAtMs,await page.evaluate(day => Date.parse(day+'T09:35:00'),dayKey))
  assert.deepEqual(saved.document,richDocument('刷新前继续编辑'))
  assert.equal(await row.getAttribute('data-block-id'),saved.blockId)
  assert.equal(await row.locator('.rich-preview').innerText(),'刷新前继续编辑')
  page.once('dialog',async prompt => {
    prompts.push(prompt.type())
    await prompt.accept()
  })
  await page.reload()
  assert.deepEqual(prompts,['beforeunload'])
  assert.equal(writes.length,1)
})

for (const uncertain of [false,true]) {
  test('DN-187: delayed long record append double-click with '+(uncertain?'missing ACK and explicit retry':'phone ACK'), async t => {
    const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
    const topics = [{id:topicId,title:'合成主题',months:['2025-08',monthKey],legacyCount:0}]
    const path = '/api/v3/months/'+topicId+'/'+monthKey
    const writes = [], blocks = []
    let release
    const gate = new Promise(resolve => { release = resolve })
    const page = await workbench(t, {
      topics,
      async handle(route,req,url) {
        if (req.method() === 'GET' && url.startsWith('/api/v3/months/'+topicId+'/')) {
          await route.fulfill({json:{schemaVersion:1,topicId,monthKey:url.split('/').pop(),
            syncState:'local_only',blocks:url === path ? blocks : []}})
        } else if (req.method() === 'POST' && url === path+'/revisions') {
          const payload = req.postDataJSON()
          writes.push(payload)
          if (writes.length === 1) {
            await gate
            if (uncertain) {
              await route.fulfill({status:500,json:{error:'month_request_failed_no_ack'}})
              return true
            }
          }
          const {operationId,...revision} = payload
          const block = {...revision,topicId,monthKey,createdAtMs:payload.occurredAtMs,editedAtMs:payload.occurredAtMs}
          blocks.push(block)
          await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block}})
        } else return false
        return true
      },
    })
    const button = name => page.getByRole('button',{name,exact:true})
    await button('长期记录').click()
    await page.locator('.month-empty').waitFor()
    await button(monthKey).click()
    await button('＋ 追加记录').click()
    const dialog = page.getByRole('dialog',{name:'追加记录'})
    const body = dialog.locator('.ProseMirror'), text = '合成九月追加'
    await dialog.getByLabel('事件日期').fill(monthKey+'-12')
    await body.click()
    await page.keyboard.insertText(text)
    const post = page.waitForRequest(req => req.method() === 'POST')
    await button('保存到手机').dblclick()
    await post
    assert.ok(await button('保存中…').isDisabled())
    assert.ok(await dialog.getByRole('button',{name:'关闭'}).isDisabled())
    assert.ok(await page.getByLabel('选择月份').isDisabled())
    assert.equal(await body.innerText(),text)
    assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
    assert.equal(writes.length,1)
    const [first] = writes
    assert.ok(first.operationId && first.blockId && first.revisionId)
    assert.equal(first.dayKey,monthKey+'-12')
    assert.equal(first.kind,'entry')
    assert.equal(first.parentRevisionId,null)
    assert.equal(first.deleted,false)
    assert.deepEqual(first.document,richDocument(text))
    release()
    if (uncertain) {
      await dialog.getByRole('alert').filter({hasText:'保存结果尚未确认'}).waitFor()
      assert.equal(await body.innerText(),text)
      assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
      assert.equal(writes.length,1)
      await button('验证授权并重试保存').click()
    }
    await dialog.waitFor({state:'detached'})
    await page.getByText('已保存到手机',{exact:true}).waitFor()
    assert.equal(await page.getByLabel('选择月份').inputValue(),monthKey)
    assert.equal(await page.locator('.month-block').getAttribute('data-block-id'),first.blockId)
    assert.deepEqual(await page.locator('.month-block .rich-preview').allInnerTexts(),[text])
    assert.deepEqual(writes,uncertain ? [first,first] : [first])
  })
}

test('DN-187: a long record conflict keeps the draft until confirmed phone reload',
  t => checkMonthConcurrentEdit(t, 'entry'))

test('DN-186: live monthly summary update preserves the draft and stops writes on revision conflict',
  t => checkMonthConcurrentEdit(t, 'summary'))

test('DN-011/DN-187: edits to different blocks in one month retain both phone and PC revisions',
  t => checkMonthConcurrentEdit(t, 'entry', 'editSibling'))

test('DN-187: phone deletion during a long record edit keeps the draft until discard and requires verified readback',
  t => checkMonthConcurrentEdit(t, 'entry', 'deleteTarget'))

async function checkMonthConcurrentEdit(t, kind, change = 'editTarget') {
  const editSibling = change === 'editSibling', deleted = change === 'deleteTarget'
  const summary = kind === 'summary'
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const path = '/api/v3/months/'+topicId+'/'+monthKey
  const topics = [{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}]
  const dayKey = monthKey+'-12', time = Date.parse(dayKey+'T08:00:00Z')
  const original = {topicId,monthKey,dayKey:summary ? null : dayKey,kind,deleted:false,blockId:'block-original',
    revisionId:'revision-original',parentRevisionId:null,createdAtMs:time,occurredAtMs:time,
    editedAtMs:time,document:richDocument('相同原文')}
  const sibling = {...original,kind:'entry',dayKey,blockId:'block-sibling',revisionId:'revision-sibling'}
  const phoneTarget = editSibling ? sibling : original
  const live = summary || editSibling || deleted
  const phone = {...phoneTarget,deleted,revisionId:'revision-phone',parentRevisionId:phoneTarget.revisionId,
    editedAtMs:time+60000,document:deleted ? original.document : richDocument('手机新版本')}
  const writes = []
  const current = new Map([[sibling.blockId,sibling],[original.blockId,original]])
  let reads = 0, socket
  const page = await workbench(t, {
    topics, onSocket: ws => { socket = ws },
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith('/api/v3/months/'+topicId+'/')) {
        if (url === path) reads++
        if (deleted && url === path && reads === 2) {
          await route.fulfill({status:503,json:{error:'temporarily_unavailable'}})
          return true
        }
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey:url.split('/').pop(),
          syncState:'local_only',blocks:url === path ? [...current.values()] : []}})
      } else if (req.method() === 'POST' && url === path+'/revisions') {
        const payload = req.postDataJSON()
        writes.push(payload)
        if (!live) current.set(phone.blockId,phone)
        const previous = current.get(payload.blockId)
        if (!previous || previous.revisionId !== payload.parentRevisionId) {
          await route.fulfill({status:409,json:{error:'stale_revision'}})
        } else {
          const {operationId,...revision} = payload
          const block = {...previous,...revision,editedAtMs:time+120000}
          current.set(block.blockId,block)
          await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block}})
        }
      } else return false
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  await button(monthKey).click()
  const row = block => page.locator('[data-block-id="'+block.blockId+'"]')
  const target = summary ? page.locator('.month-summary') : row(original)
  if (summary) await target.locator('summary').click()
  await target.getByRole('button',{name:summary ? '编辑总结' : '编辑记录'}).click()
  const dialog = page.getByRole('dialog',{name:summary ? '编辑本月总结' : '编辑记录'})
  const body = dialog.locator('.ProseMirror')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('电脑草稿')
  if (live) {
    await page.clock.install()
    current.set(phone.blockId,phone)
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,
      kind:'updated',id:topicId,source:'local'}))
    await dialog.getByText('手机记录有更新，当前编辑内容已保留。',{exact:true}).waitFor()
    await page.clock.fastForward(5000)
    assert.equal(await body.innerText(),'相同原文电脑草稿')
    assert.equal(reads,1)
    assert.deepEqual(writes,[])
  }
  await button('保存到手机').click()
  if (editSibling) {
    await dialog.waitFor({state:'detached'})
    await page.getByText('已保存到手机',{exact:true}).waitFor()
    await row(sibling).getByText('手机新版本',{exact:true}).waitFor()
    assert.equal(await target.locator('.rich-preview').innerText(),'相同原文电脑草稿')
    assert.equal(await page.locator('.month-block').count(),2)
    assert.deepEqual(await page.locator('.month-timeline .day-heading').allInnerTexts(),[dayKey])
    assert.equal(reads,2)
  } else {
    await dialog.getByRole('alert').filter({hasText:'版本冲突'}).waitFor()
  }
  if (live) await page.clock.fastForward(5000)
  assert.equal(writes.length,1)
  assert.equal(writes[0].kind,kind)
  assert.equal(writes[0].dayKey,original.dayKey)
  assert.equal(writes[0].blockId,original.blockId)
  assert.equal(writes[0].parentRevisionId,original.revisionId)
  assert.deepEqual(writes[0].document,richDocument('相同原文电脑草稿'))
  if (editSibling) {
    assert.equal(writes[0].deleted,false)
    assert.equal(writes[0].occurredAtMs,time)
    const prior = [original.revisionId,sibling.revisionId,phone.revisionId]
    assert.ok(writes[0].revisionId && !prior.includes(writes[0].revisionId))
    return
  }
  assert.equal(writes[0].deleted,false)
  assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
  const reload = button('重新读取手机版本')
  for (const confirm of [false,true]) {
    assert.equal(await body.innerText(),'相同原文电脑草稿')
    assert.equal(await button('保存到手机').count(),0)
    assert.equal(reads,1)
    assert.equal(writes.length,1)
    page.once('dialog',prompt => confirm ? prompt.accept() : prompt.dismiss())
    await reload.click()
  }
  await dialog.waitFor({state:'detached'})
  if (deleted) {
    const trash = page.locator('.month-trash')
    await page.getByRole('alert').filter({hasText:'当前内容仅供查看'}).waitFor()
    assert.equal(reads,2)
    assert.match(await page.locator(".month-layout .save-state").innerText(),/未完成操作/)
    assert.equal(await trash.count(),0)
    assert.equal(await target.locator('.rich-preview').innerText(),'相同原文')
    assert.ok(await target.getByRole('button',{name:'编辑记录'}).isDisabled())
    await button('刷新主题与记录').click()
    await trash.locator('summary').click()
    assert.equal(await trash.locator('article').count(),1)
    assert.equal(await trash.locator('article p').innerText(),dayKey+' · 相同原文')
    assert.equal(await target.count(),0)
    assert.equal(await page.locator('.month-block').count(),1)
    await page.clock.fastForward(5000)
    assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
  } else {
    await target.getByText('手机新版本',{exact:true}).waitFor()
  }
  assert.equal(await row(sibling).locator('.rich-preview').innerText(),'相同原文')
  assert.equal(await page.getByLabel('选择月份').inputValue(),monthKey)
  assert.equal(reads,deleted ? 3 : 2)
  assert.equal(writes.length,1)
}

test('DN-011/DN-187: cross-month append appears only in the chosen topic and event month', async t => {
  const source = '2024-12', destination = '2025-01', day = destination+'-02'
  const topics = ['2','3'].map(end => ({id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e'+end,
    title:'同名主题',months:[source],legacyCount:0}))
  const topicId = topics[1].id, path = '/api/v3/months/'+topicId+'/'
  const time = Date.parse(source+'-12T12:00:00Z')
  const original = {topicId,monthKey:source,dayKey:source+'-12',kind:'entry',deleted:false,
    blockId:'block-original',revisionId:'revision-original',parentRevisionId:null,
    createdAtMs:time,occurredAtMs:time,editedAtMs:time,document:richDocument('原月记录')}
  const records = [original], writes = [], reads = []
  let release
  const ack = new Promise(resolve => { release = resolve })
  const page = await workbench(t,{
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith('/api/v3/months/')) {
        reads.push(url)
        const [id,monthKey] = url.split('/').slice(-2)
        const blocks = records.filter(b => b.topicId === id && b.monthKey === monthKey)
        await route.fulfill({json:{schemaVersion:1,topicId:id,monthKey,syncState:'local_only',blocks}})
      } else if (req.method() === 'POST' && url === path+destination+'/revisions') {
        const payload = req.postDataJSON()
        writes.push(payload)
        await ack
        const {operationId,...revision} = payload
        const block = {...revision,topicId,monthKey:destination,createdAtMs:time,editedAtMs:time}
        records.push(block)
        topics[1].months.push(destination)
        await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block}})
      } else return false
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  const topic = page.locator('.topic-list .note').nth(1)
  const rows = page.locator('.month-block')
  async function verify(month,record,text) {
    await rows.filter({hasText:text}).waitFor()
    assert.equal(reads.at(-1),path+month)
    assert.ok(await topic.evaluate(el => el.classList.contains('selected')))
    assert.equal(await page.getByLabel('选择月份').inputValue(),month)
    assert.deepEqual(await page.locator('.day-heading').allInnerTexts(),[record.dayKey])
    assert.deepEqual(await rows.evaluateAll(nodes => nodes.map(n => n.dataset.blockId)),[record.blockId])
    assert.deepEqual(await rows.locator('.rich-preview').allInnerTexts(),[text])
  }
  await page.clock.setFixedTime(new Date(time))
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  await topic.click()
  await verify(source,original,'原月记录')
  await button('＋ 追加记录').click()
  await page.getByLabel('事件日期').fill(day)
  await page.getByLabel('事件时间').fill('09:25')
  await page.getByRole('dialog',{name:'追加记录'}).locator('.ProseMirror').click()
  await page.keyboard.insertText('跨年追加')
  const sent = page.waitForRequest(req => req.method() === 'POST')
  await button('保存到手机').click()
  const request = await sent
  const entry = request.postDataJSON()
  try {
    assert.equal(new URL(request.url()).pathname,path+destination+'/revisions')
    assert.equal(entry.kind,'entry')
    assert.equal(entry.deleted,false)
    assert.equal(entry.parentRevisionId,null)
    assert.ok(entry.blockId && entry.blockId !== original.blockId)
    assert.ok(entry.revisionId && entry.revisionId !== original.revisionId)
    assert.equal(entry.dayKey,day)
    assert.equal(entry.occurredAtMs,await page.evaluate(d => Date.parse(d+'T09:25:00'),day))
    assert.deepEqual(entry.document,richDocument('跨年追加'))
    assert.equal(await button(destination).count(),0)
    assert.equal(await page.getByText(/已保存到手机/).count(),0)
  } finally { release() }
  await page.getByText('已保存到手机的 '+destination+'，当前仍停留在 '+source,{exact:true}).waitFor()
  await verify(source,original,'原月记录')
  await button(destination).click()
  await verify(destination,entry,'跨年追加')
  await button(source).click()
  await verify(source,original,'原月记录')
  assert.deepEqual(writes,[entry])
})

test('DN-187: cross-month edit waits for phone ACK and reopens the same block in its destination', async t => {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2'
  const sourceMonth = '2024-12', destination = '2025-01', newDay = destination+'-02'
  const topics = [{id:topicId,title:'合成主题',months:[sourceMonth,destination],legacyCount:0}]
  const path = '/api/v3/months/'+topicId+'/'
  const time = Date.parse('2024-12-12T08:00:00Z')
  const original = {topicId,monthKey:sourceMonth,dayKey:sourceMonth+'-12',kind:'entry',deleted:false,
    blockId:'block-original',revisionId:'revision-original',parentRevisionId:null,
    createdAtMs:time,occurredAtMs:time,editedAtMs:time,document:richDocument('原始内容')}
  const writes = [], reads = []
  let release, moved
  const gate = new Promise(resolve => { release = resolve })
  const page = await workbench(t, {
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith(path)) {
        const monthKey = url.slice(path.length)
        reads.push(monthKey)
        const blocks = [moved ?? original].filter(block => block.monthKey === monthKey)
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey,syncState:'local_only',blocks}})
      } else if (req.method() === 'POST' && url === path+destination+'/revisions') {
        const payload = req.postDataJSON()
        writes.push(payload)
        await gate
        moved = {...original,monthKey:destination,dayKey:newDay,parentRevisionId:original.revisionId,
          revisionId:payload.revisionId,occurredAtMs:payload.occurredAtMs,editedAtMs:payload.occurredAtMs}
        await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block:moved}})
      } else return false
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  const month = page.getByLabel('选择月份')
  const row = page.locator('[data-block-id="'+original.blockId+'"]')
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  await button(sourceMonth).click()
  await row.getByRole('button',{name:'编辑记录'}).click()
  const date = page.getByLabel('事件日期')
  assert.equal(await date.inputValue(),original.dayKey)
  await date.fill(newDay)
  const sent = page.waitForRequest(req => req.method() === 'POST')
  await button('保存到手机').click()
  const request = await sent
  assert.equal(new URL(request.url()).pathname,path+destination+'/revisions')
  const revision = request.postDataJSON()
  assert.equal(revision.blockId,original.blockId)
  assert.equal(revision.parentRevisionId,original.revisionId)
  assert.ok(revision.revisionId && revision.revisionId !== original.revisionId)
  assert.equal(revision.dayKey,newDay)
  assert.deepEqual(revision.document,original.document)
  assert.equal(await date.inputValue(),newDay)
  assert.equal(await month.inputValue(),sourceMonth)
  assert.ok(await row.isVisible())
  assert.equal(await page.getByText(/已保存到手机/).count(),0)

  release()
  await page.getByText('已保存到手机的 '+destination+'，当前仍停留在 '+sourceMonth,{exact:true}).waitFor()
  assert.equal(await month.inputValue(),sourceMonth)
  assert.equal(await row.count(),0)
  assert.equal(reads.at(-1),sourceMonth)
  await button(destination).click()
  await row.waitFor()
  assert.equal(reads.at(-1),destination)
  assert.equal(await month.inputValue(),destination)
  assert.equal(await page.locator('.day-heading').innerText(),newDay)
  assert.equal(await row.locator('.rich-preview').innerText(),'原始内容')
  await row.getByRole('button',{name:'编辑记录'}).click()
  assert.equal(await date.inputValue(),newDay)
  assert.deepEqual(writes,[revision])
})

async function openMonthDeletion(t, kind, {deleted = false, deletedSibling = false} = {}) {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const topics = [{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}]
  const path = '/api/v3/months/'+topicId+'/'+monthKey
  const dayKey = monthKey+'-12', time = Date.parse(dayKey+'T08:00:00Z')
  const original = {topicId,monthKey,dayKey:kind === 'summary' ? null : dayKey,kind,deleted:false,blockId:'block-original',
    revisionId:'revision-original',parentRevisionId:null,createdAtMs:time,occurredAtMs:time,
    editedAtMs:time,document:richDocument('相同正文')}
  const sibling = {...original,kind:'entry',dayKey,blockId:'block-sibling',revisionId:'revision-sibling',occurredAtMs:time+60000}
  if (deletedSibling) {
    const nextDay = monthKey+'-13', nextTime = Date.parse(nextDay+'T08:00:00Z')
    Object.assign(sibling,{dayKey:nextDay,occurredAtMs:nextTime,createdAtMs:nextTime,
      editedAtMs:nextTime+60000,deleted:true,parentRevisionId:sibling.revisionId,revisionId:'deleted-sibling'})
  }
  const writes = []
  let current = deleted ? {...original,deleted:true,revisionId:'revision-deletion',
    parentRevisionId:original.revisionId,editedAtMs:time+60000} : original
  let gate, reads = 0
  const page = await workbench(t, {
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith('/api/v3/months/'+topicId+'/')) {
        if (url === path) reads++
        const includeDeleted = new URL(req.url()).searchParams.get('includeDeleted') === 'true'
        const blocks = url === path ? [current,sibling].filter(b => !b.deleted || includeDeleted) : []
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey:url.split('/').pop(),syncState:'local_only',blocks}})
      } else if (req.method() === 'POST' && url === path+'/revisions') {
        const {operationId,...revision} = req.postDataJSON()
        writes.push(revision)
        if (revision.parentRevisionId !== current.revisionId) {
          await route.fulfill({status:409,json:{error:'stale_revision'}})
        } else if (!gate) {
          await route.fulfill({status:422,json:{error:'invalid_month_revision'}})
        } else {
          await gate
          current = {...current,...revision,editedAtMs:time+writes.length*60000}
          await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block:current}})
        }
      } else return false
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  const rows = page.locator('.month-block'), trash = page.locator('.month-trash')
  const dialog = page.getByRole('dialog')
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  await button(monthKey).click()
  return {page,button,rows,trash,dialog,original,sibling,writes,dayKey,time,
    restoreOnPhone(document) {
      current = {...current,deleted:false,parentRevisionId:current.revisionId,
        revisionId:'revision-phone',editedAtMs:time+120000,document}
    },
    get reads() { return reads },
    get current() { return current }, set gate(value) { gate = value }}
}

test('DN-026/DN-011: restoring one matching entry returns it between its neighbours without restoring its next-day match', async t => {
  const {page,timeline,blocks,first,next,order,writes,readCount} = await editableMonthFixture(t)
  const [before,target,after,other] = [blocks[0],blocks[1],blocks[2],blocks[51]]
  const deleted = row => ({...row,deleted:true,parentRevisionId:row.revisionId,
    revisionId:'deleted-'+row.blockId,editedAtMs:row.createdAtMs+60000,document:richDocument('相同正文')})
  const removed = deleted(target), untouched = deleted(other)
  const adjacent = {...other,blockId:'adjacent-entry',revisionId:'adjacent-revision',
    occurredAtMs:other.occurredAtMs+1000,document:richDocument('次日原文')}
  blocks.splice(0,blocks.length,before,removed,{...after,document:richDocument('相同正文')},untouched,adjacent)
  await page.getByRole('button',{name:'刷新主题与记录'}).click()
  const trash = page.locator('.month-trash')
  await trash.locator('summary').click()
  const items = trash.locator('article')
  assert.equal(await items.count(),2)
  assert.deepEqual(await order(),[first,before.blockId,after.blockId,next,adjacent.blockId])
  await items.filter({hasText:first}).getByRole('button',{name:'恢复记录'}).click()
  const dialog = page.getByRole('dialog')
  assert.equal(await dialog.getByLabel('事件日期').inputValue(),first)
  assert.equal(writes.length,0)
  await dialog.getByRole('button',{name:'恢复到手机'}).click()
  await timeline.locator('[data-block-id="'+target.blockId+'"]').waitFor()
  assert.equal(readCount(),3)
  assert.equal(writes.length,1)
  const [sent] = writes
  assert.equal(sent.blockId,target.blockId)
  assert.equal(sent.parentRevisionId,removed.revisionId)
  assert.equal(sent.deleted,false)
  assert.equal(sent.dayKey,first)
  assert.equal(sent.occurredAtMs,target.occurredAtMs)
  assert.deepEqual(sent.document,removed.document)
  assert.deepEqual(await order(),[first,before.blockId,target.blockId,after.blockId,next,adjacent.blockId])
  assert.deepEqual(await timeline.locator('.rich-preview').allInnerTexts(),['观察 1','相同正文','相同正文','次日原文'])
  assert.deepEqual(await items.locator('p').allTextContents(),[next+' · 相同正文'])
})

test('DN-026/DN-011: a stale trash row cannot restore a phone-restored entry or its same-text sibling', async t => {
  const fixture = await openMonthDeletion(t,'entry',{deleted:true,deletedSibling:true})
  const {page,trash,dialog,button,rows,writes,current:deleted,sibling} = fixture
  await trash.locator('summary').click()
  const items = trash.locator('article')
  assert.equal(await items.count(),2)
  fixture.restoreOnPhone(richDocument('手机已恢复原条目'))
  const phone = fixture.current
  await items.filter({hasText:deleted.dayKey}).getByRole('button',{name:'恢复记录'}).click()
  assert.equal(await dialog.getByLabel('事件日期').inputValue(),deleted.dayKey)
  assert.equal(writes.length,0)
  await page.clock.install()
  await button('恢复到手机').click()
  await dialog.getByRole('alert').filter({hasText:'版本冲突'}).waitFor()
  await page.clock.fastForward(5000)
  assert.equal(writes.length,1)
  assert.equal(writes[0].blockId,deleted.blockId)
  assert.equal(writes[0].parentRevisionId,deleted.revisionId)
  assert.equal(writes[0].deleted,false)
  assert.equal(await button('恢复到手机').count(),0)
  assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
  assert.equal(fixture.reads,1)

  page.once('dialog',prompt => prompt.accept())
  await button('重新读取手机版本').click()
  await rows.getByText('手机已恢复原条目',{exact:true}).waitFor()
  assert.equal(await rows.getAttribute('data-block-id'),deleted.blockId)
  assert.deepEqual(await page.locator('.day-heading').allInnerTexts(),[deleted.dayKey])
  assert.deepEqual(await items.locator('p').allTextContents(),[sibling.dayKey+' · 相同正文'])
  assert.equal(fixture.current,phone)
  assert.equal(fixture.reads,2)
  assert.equal(writes.length,1)
})

test('DN-026/DN-187: only acknowledged deletion and restoration move the original month entry', async t => {
  const fixture = await openMonthDeletion(t,'entry')
  const {page,button,rows,trash,dialog,original,sibling,writes,dayKey,time} = fixture
  const target = page.locator('[data-block-id="'+original.blockId+'"]')
  await target.waitFor()
  const ids = () => rows.evaluateAll(items => items.map(el => el.dataset.blockId))
  const both = [original.blockId,sibling.blockId]
  assert.deepEqual(await ids(),both)
  const originalClock = await target.locator('time').innerText()

  for (const deleting of [true,false]) {
    const before = writes.length, parent = fixture.current.revisionId
    const success = page.getByText(deleting ? '已移入回收站，可在本月恢复' : '已保存到手机',{exact:true})
    const visible = deleting ? both : [sibling.blockId]
    if (!deleting) await trash.locator('summary').click()
    const open = (deleting ? target : trash).getByRole('button',{name:deleting ? '删除记录' : '恢复记录'})
    const confirm = button(deleting ? '确认删除' : '恢复到手机')
    await open.click()
    await dialog.getByRole('button',{name:'关闭'}).click()
    await open.click()
    assert.equal(writes.length,before)
    await confirm.click()
    await dialog.getByRole('status').filter({hasText:'未完成操作'}).waitFor()
    assert.equal(writes.length,before+1)
    assert.equal(await success.count(),0)
    assert.deepEqual(await ids(),visible)
    assert.equal(await trash.count(),deleting ? 0 : 1)

    let release
    fixture.gate = new Promise(resolve => { release = resolve })
    const sent = page.waitForRequest(r => r.method() === 'POST')
    await confirm.click()
    await sent
    assert.ok(await button('保存中…').isDisabled())
    assert.equal(await success.count(),0)
    assert.deepEqual(await ids(),visible)
    assert.equal(await trash.count(),deleting ? 0 : 1)
    release()
    await dialog.waitFor({state:'detached'})
    await success.waitFor()
    fixture.gate = null
    assert.equal(writes.length,before+2)
    for (const revision of writes.slice(before)) {
      assert.equal(revision.blockId,original.blockId)
      assert.equal(revision.parentRevisionId,parent)
      assert.equal(revision.deleted,deleting)
      assert.equal(revision.dayKey,dayKey)
      assert.equal(revision.occurredAtMs,time)
      assert.deepEqual(revision.document,original.document)
    }
    assert.notEqual(fixture.current.revisionId,parent)
    assert.deepEqual(await ids(),deleting ? [sibling.blockId] : both)
    assert.equal(await trash.count(),deleting ? 1 : 0)
  }
  assert.equal(await target.locator('time').innerText(),originalClock)
  assert.deepEqual(await rows.locator('.rich-preview').allInnerTexts(),['相同正文','相同正文'])
})

test('DN-187: monthly summary deletion requires confirmation and explicit retry after rejection', async t => {
  const fixture = await openMonthDeletion(t,'summary')
  const {page,button,rows,trash,dialog,original,sibling,writes} = fixture
  const summary = page.locator('.month-summary')
  const preview = summary.locator('.rich-preview')
  const success = page.getByText('已移入回收站，可在本月恢复',{exact:true})
  await summary.locator('summary').click()
  await button('删除总结').click()
  await dialog.getByRole('button',{name:'关闭'}).click()
  await dialog.waitFor({state:'detached'})
  assert.deepEqual(writes,[])
  assert.equal(await preview.innerText(),'相同正文')

  await button('删除总结').click()
  await page.clock.install()
  await button('确认删除').click()
  await dialog.getByRole('status').filter({hasText:'未完成操作'}).waitFor()
  await page.clock.fastForward(5000)
  assert.equal(writes.length,1)
  assert.equal(await dialog.locator('.rich-preview').innerText(),'相同正文')
  assert.equal(await preview.innerText(),'相同正文')
  assert.equal(await success.count(),0)
  assert.equal(await trash.count(),0)

  let release
  fixture.gate = new Promise(resolve => { release = resolve })
  const retry = page.waitForRequest(req => req.method() === 'POST')
  await button('确认删除').click()
  await retry
  assert.equal(await preview.innerText(),'相同正文')
  assert.equal(await success.count(),0)
  assert.equal(await trash.count(),0)
  release()
  await success.waitFor()
  await button('恢复并编辑本月总结').waitFor()
  assert.equal(writes.length,2)
  for (const revision of writes) {
    assert.equal(revision.kind,'summary')
    assert.equal(revision.dayKey,null)
    assert.equal(revision.blockId,original.blockId)
    assert.equal(revision.parentRevisionId,original.revisionId)
    assert.equal(revision.occurredAtMs,original.occurredAtMs)
    assert.deepEqual(revision.document,original.document)
    assert.equal(revision.deleted,true)
  }
  assert.equal(await rows.getAttribute('data-block-id'),sibling.blockId)
  assert.equal(await rows.locator('.rich-preview').innerText(),'相同正文')
  await trash.locator('summary').click()
  assert.deepEqual(await trash.locator('article p').allInnerTexts(),['本月总结 · 相同正文'])
})

test('DN-187: rejected monthly summary restore keeps edits and retries the deleted block only', async t => {
  const fixture = await openMonthDeletion(t,'summary',{deleted:true})
  const {page,button,rows,trash,dialog,sibling,writes,current:deleted} = fixture
  const restore = button('恢复到手机')
  const success = page.getByText('已保存到手机',{exact:true})
  const body = dialog.locator('.ProseMirror')
  await button('恢复并编辑本月总结').click()
  assert.equal(await body.innerText(),'相同正文')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('补充')
  await page.clock.install()
  assert.deepEqual(writes,[])
  await restore.click()
  await dialog.getByRole('status').filter({hasText:'未完成操作'}).waitFor()
  await page.clock.fastForward(5000)
  assert.equal(writes.length,1)
  assert.equal(await body.innerText(),'相同正文补充')
  assert.ok(await restore.isEnabled())
  assert.equal(await success.count(),0)
  assert.equal(await trash.locator('article p').textContent(),'本月总结 · 相同正文')

  let release
  fixture.gate = new Promise(resolve => { release = resolve })
  const sent = page.waitForRequest(req => req.method() === 'POST')
  await restore.click()
  await sent
  assert.ok(await button('保存中…').isDisabled())
  assert.equal(await success.count(),0)
  assert.equal(await trash.locator('article').count(),1)
  release()
  await success.waitFor()
  await page.locator('.month-summary summary').click()
  assert.deepEqual(await page.locator('.month-summary .rich-preview').allInnerTexts(),['相同正文补充'])
  assert.equal(await trash.count(),0)
  assert.equal(await button('添加本月总结').count(),0)
  assert.equal(await page.getByLabel('选择月份').inputValue(),deleted.monthKey)
  assert.equal(await rows.getAttribute('data-block-id'),sibling.blockId)
  assert.equal(await rows.locator('.rich-preview').innerText(),'相同正文')
  await button('编辑总结').click()
  assert.equal(await body.innerText(),'相同正文补充')
  assert.equal(writes.length,2)
  for (const revision of writes) {
    assert.equal(revision.kind,'summary')
    assert.equal(revision.blockId,deleted.blockId)
    assert.equal(revision.parentRevisionId,deleted.revisionId)
    assert.equal(revision.deleted,false)
    assert.equal(revision.dayKey,null)
    assert.equal(revision.occurredAtMs,deleted.occurredAtMs)
    assert.deepEqual(revision.document,richDocument('相同正文补充'))
  }
})

test('DN-187: concurrent monthly summary restore keeps the draft until confirmed reload', async t => {
  const fixture = await openMonthDeletion(t,'summary',{deleted:true})
  const {page,button,rows,trash,dialog,sibling,writes,current:deleted} = fixture
  await button('恢复并编辑本月总结').click()
  const body = dialog.locator('.ProseMirror')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('电脑草稿')
  await page.clock.install()
  fixture.restoreOnPhone(richDocument('手机先恢复的总结'))
  await button('恢复到手机').click()
  await dialog.getByRole('alert').filter({hasText:'版本冲突'}).waitFor()
  await page.clock.fastForward(5000)
  assert.equal(writes.length,1)
  assert.equal(writes[0].blockId,deleted.blockId)
  assert.equal(writes[0].parentRevisionId,deleted.revisionId)
  assert.equal(writes[0].kind,'summary')
  assert.equal(writes[0].deleted,false)
  assert.deepEqual(writes[0].document,richDocument('相同正文电脑草稿'))
  for (const confirm of [false,true]) {
    assert.equal(await body.innerText(),'相同正文电脑草稿')
    assert.equal(await button('恢复到手机').count(),0)
    assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
    assert.equal(fixture.reads,1)
    assert.equal(writes.length,1)
    page.once('dialog',prompt => confirm ? prompt.accept() : prompt.dismiss())
    await button('重新读取手机版本').click()
  }
  await dialog.waitFor({state:'detached'})
  await page.locator('.month-summary summary').click()
  assert.deepEqual(await page.locator('.month-summary .rich-preview').allInnerTexts(),['手机先恢复的总结'])
  assert.equal(await trash.count(),0)
  assert.equal(await rows.getAttribute('data-block-id'),sibling.blockId)
  assert.equal(await page.getByLabel('选择月份').inputValue(),deleted.monthKey)
  await button('编辑总结').click()
  assert.equal(await body.innerText(),'手机先恢复的总结')
  assert.equal(fixture.reads,2)
  assert.equal(writes.length,1)
})

test('DN-011/DN-187: a concurrent phone append and the active PC draft both survive one save', async t => {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const path = '/api/v3/months/'+topicId+'/'+monthKey, dayKey = monthKey+'-12'
  const blocks = [], writes = []
  let socket, release, reads = 0
  const gate = new Promise(resolve => { release = resolve })
  const page = await workbench(t,{
    topics:[{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}],
    onSocket: ws => { socket = ws },
    async handle(route,req,url) {
      if (req.method() === 'GET' && url === path) {
        reads++
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey,syncState:'local_only',blocks}})
      } else if (req.method() === 'POST' && url === path+'/revisions') {
        const payload = req.postDataJSON()
        writes.push(payload)
        await gate
        const {operationId,...revision} = payload
        const block = {...revision,topicId,monthKey,createdAtMs:payload.occurredAtMs,
          editedAtMs:payload.occurredAtMs}
        blocks.unshift(block)
        await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block}})
      } else return false
      return true
    },
  })
  const time = await page.evaluate(day => Date.parse(day+'T10:00:00'),dayKey)
  await page.clock.setFixedTime(new Date(time))
  await page.getByRole('button',{name:'长期记录',exact:true}).click()
  await page.locator('.month-empty').waitFor()
  const before = reads
  await page.getByRole('button',{name:'＋ 追加记录'}).click()
  const dialog = page.getByRole('dialog',{name:'追加记录'})
  const body = dialog.locator('.ProseMirror')
  await body.click()
  await page.keyboard.insertText('电脑草稿')

  const phone = {topicId,monthKey,dayKey,kind:'entry',deleted:false,blockId:'phone-block',
    revisionId:'phone-revision',parentRevisionId:null,createdAtMs:time,editedAtMs:time,
    occurredAtMs:time-3600000,document:richDocument('手机追加')}
  blocks.push(phone)
  socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,
    kind:'updated',id:topicId,source:'local'}))
  await dialog.getByText('手机记录有更新，当前编辑内容已保留。',{exact:true}).waitFor()
  assert.equal(await body.innerText(),'电脑草稿')
  assert.equal(await dialog.getByLabel('事件日期').inputValue(),dayKey)
  assert.equal(await dialog.getByLabel('事件时间').inputValue(),'10:00')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('补充')
  assert.equal(writes.length,0)
  assert.equal(reads,before)
  const sent = page.waitForRequest(req => req.method() === 'POST')
  await dialog.getByRole('button',{name:'保存到手机'}).click()
  const pc = (await sent).postDataJSON()
  try {
    assert.equal(await body.innerText(),'电脑草稿补充')
    assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
    assert.ok(pc.operationId && pc.blockId && pc.revisionId)
    assert.notEqual(pc.blockId,phone.blockId)
    assert.notEqual(pc.revisionId,phone.revisionId)
    assert.equal(pc.parentRevisionId,null)
    assert.equal(pc.kind,'entry')
    assert.equal(pc.deleted,false)
    assert.equal(pc.dayKey,dayKey)
    assert.equal(pc.occurredAtMs,time)
    assert.deepEqual(pc.document,richDocument('电脑草稿补充'))
  } finally { release() }
  await dialog.waitFor({state:'detached'})
  await page.getByText('已保存到手机',{exact:true}).waitFor()
  const timeline = page.locator('.month-timeline'), rows = timeline.locator('.month-block')
  await rows.nth(1).waitFor()
  assert.ok(reads > before)
  assert.deepEqual(writes,[pc])
  assert.deepEqual(await timeline.locator('.day-heading').allInnerTexts(),[dayKey])
  assert.deepEqual(await rows.evaluateAll(nodes => nodes.map(node => node.dataset.blockId)),
    [phone.blockId,pc.blockId])
  assert.deepEqual(await rows.locator('.rich-preview').allInnerTexts(),['手机追加','电脑草稿补充'])
})

test('DN-186: phone updates refresh a long record but wait for explicit draft discard while typing', async t => {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const topics = [{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}]
  const path = '/api/v3/months/'+topicId+'/'+monthKey
  const dayKey = monthKey+'-12', time = Date.parse(dayKey+'T08:00:00Z')
  let socket, reads = 0, version = 0
  const page = await workbench(t, {
    topics,
    onSocket: ws => { socket = ws },
    async handle(route,req,url) {
      if (req.method() !== 'GET' || !url.startsWith('/api/v3/months/'+topicId+'/')) return false
      if (url === path) reads++
      const block = {topicId,monthKey,dayKey,kind:'entry',deleted:false,blockId:'block-original',
        revisionId:'revision-phone-'+version,parentRevisionId:version ? 'revision-phone-'+(version-1) : null,
        createdAtMs:time,occurredAtMs:time,editedAtMs:time+version*60000,document:richDocument('手机版本'+version)}
      await route.fulfill({json:{schemaVersion:1,topicId,monthKey:url.split('/').pop(),
        syncState:'local_only',blocks:url === path ? [block] : []}})
      return true
    },
  })
  function phoneUpdate() {
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:++version,
      kind:'updated',id:topicId,source:'local'}))
  }
  const row = page.locator('[data-block-id="block-original"] .rich-preview')
  await page.getByRole('button',{name:'长期记录',exact:true}).click()
  await page.locator('.month-empty').waitFor()
  await page.getByRole('button',{name:monthKey,exact:true}).click()
  await row.filter({hasText:'手机版本0'}).waitFor()
  phoneUpdate()
  await row.filter({hasText:'手机版本1'}).waitFor()
  const before = reads
  await page.getByRole('button',{name:'＋ 追加记录'}).click()
  const dialog = page.getByRole('dialog',{name:'追加记录'})
  const body = dialog.locator('.ProseMirror')
  await body.click()
  await page.keyboard.insertText('未提交的合成追加')
  const day = await dialog.getByLabel('事件日期').inputValue()
  phoneUpdate()
  await dialog.getByText('手机记录有更新，当前编辑内容已保留。',{exact:true}).waitFor()
  for (const discard of [false,true]) {
    assert.equal(await body.innerText(),'未提交的合成追加')
    assert.equal(await dialog.getByLabel('事件日期').inputValue(),day)
    assert.equal(await row.innerText(),'手机版本1')
    assert.equal(reads,before)
    page.once('dialog',prompt => discard ? prompt.accept() : prompt.dismiss())
    await dialog.getByRole('button',{name:'关闭'}).click()
  }
  await dialog.waitFor({state:'detached'})
  await row.filter({hasText:'手机版本2'}).waitFor()
  assert.equal(await page.getByLabel('选择月份').inputValue(),monthKey)
  assert.equal(reads,before+1)
})

// Browser draft only. This does not exercise the phone's encrypted emergency archive.
test('DN-187: explicit long record draft export preserves rich edits without saving or retrying',
  t => checkLongRecordExport(t,false))

test('DN-187: conflict export keeps the unsaved rich draft and original block revision without resubmission',
  t => checkLongRecordExport(t,true))

async function checkLongRecordExport(t,conflict) {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const topics = [{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}]
  const path = '/api/v3/months/'+topicId+'/'+monthKey
  const dayKey = monthKey+'-12', time = Date.parse(dayKey+'T08:00:00Z')
  const document = richDocument('合成标题')
  document.content[0].content[0].marks = [{type:'bold'}]
  document.content.push(...richDocument('第二段').content)
  const original = {topicId,monthKey,dayKey,kind:'entry',deleted:false,blockId:'block-original',
    revisionId:'revision-original',parentRevisionId:null,createdAtMs:time,occurredAtMs:time,
    editedAtMs:time,document}
  const writes = [], downloads = []
  const page = await workbench(t, {
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith('/api/v3/months/'+topicId+'/')) {
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey:url.split('/').pop(),
          syncState:'local_only',blocks:url === path ? [original] : []}})
      } else if (req.method() === 'POST' && url === path+'/revisions') {
        writes.push(req.postDataJSON())
        if (conflict) await route.fulfill({status:409,json:{error:'stale_revision'}})
        else await route.abort('connectionreset')
      } else return false
      return true
    },
  })
  page.on('download',file => downloads.push(file))
  if (conflict) {
    await page.evaluate(() => {
      window.shareCalls = 0
      navigator.share = async () => { window.shareCalls++ }
    })
  }
  const button = name => page.getByRole('button',{name,exact:true})
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  await button(monthKey).click()
  await button('编辑记录').click()
  const dialog = page.getByRole('dialog',{name:'编辑记录'})
  const body = dialog.locator('.ProseMirror')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('未保存🌱')
  const expected = structuredClone(document)
  expected.content[1].content[0].text += '未保存🌱'
  const status = dialog.getByRole('status')
  await status.filter({hasText:'未保存的编辑'}).waitFor()

  async function exportCurrent() {
    const before = await status.innerText()
    const pending = page.waitForEvent('download')
    await button('导出当前草稿').click()
    const file = await pending
    try {
      const data = JSON.parse(fs.readFileSync(await file.path(),'utf8'))
      assert.equal(data.topicId,topicId)
      assert.equal(data.monthKey,monthKey)
      assert.equal(await status.innerText(),before)
      assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
      assert.match(await body.innerText(),/第二段未保存🌱/)
      return data
    } finally {
      await file.delete()
    }
  }

  const warning = dialog.getByRole('alert').filter({hasText:'版本冲突'})
  if (conflict) {
    await page.clock.install()
    await button('保存到手机').click()
    await warning.waitFor()
    assert.equal(writes.length,1)
    assert.equal(writes[0].blockId,original.blockId)
    assert.equal(writes[0].parentRevisionId,original.revisionId)
    assert.deepEqual(writes[0].document,expected)
  }
  assert.equal(downloads.length,0)
  const {draft} = await exportCurrent()
  assert.equal(draft.dirty,true)
  assert.equal(draft.previous.blockId,original.blockId)
  assert.equal(draft.previous.revisionId,original.revisionId)
  assert.deepEqual(draft.document,expected)
  if (conflict) {
    await page.clock.fastForward(5000)
    assert.ok(await warning.isVisible())
    assert.equal(await button('保存到手机').count(),0)
    assert.equal(await page.evaluate(() => window.shareCalls),0)
    assert.equal(downloads.length,1)
    assert.equal(writes.length,1)
    return
  }

  assert.equal(writes.length,0)

  await button('保存到手机').click()
  const uncertain = dialog.getByRole('alert').filter({hasText:'保存结果尚未确认'})
  await uncertain.waitFor()
  assert.equal(downloads.length,1)
  assert.equal(writes.length,1)
  const {request} = await exportCurrent()
  assert.deepEqual(request,writes[0])
  assert.equal(request.blockId,original.blockId)
  assert.equal(request.parentRevisionId,original.revisionId)
  assert.deepEqual(request.document,expected)
  assert.ok(await uncertain.isVisible())
  assert.equal(downloads.length,2)
  assert.equal(writes.length,1)
}

test('DN-187: after an explicit rejection a long record edit submits only the revised draft on demand',
  t => checkLongRecordReadback(t, false))

test('DN-187: incomplete month readback after ACK locks the old preview until manual refresh',
  t => checkLongRecordReadback(t, true))

async function checkLongRecordReadback(t, incompleteReadback) {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const topics = [{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}]
  const path = '/api/v3/months/'+topicId+'/'+monthKey
  const dayKey = monthKey+'-12', time = Date.parse(dayKey+'T08:00:00Z')
  const original = {topicId,monthKey,dayKey,kind:'entry',deleted:false,blockId:'block-original',
    revisionId:'revision-original',parentRevisionId:null,createdAtMs:time,occurredAtMs:time,
    editedAtMs:time,document:richDocument('原文')}
  const writes = []
  let saved, release, readbacks = 0
  const gate = new Promise(resolve => { release = resolve })
  const page = await workbench(t, {
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith('/api/v3/months/'+topicId+'/')) {
        if (saved && url === path && ++readbacks === 1 && incompleteReadback) {
          // An omitted blocks array is not an authoritative empty month.
          await route.fulfill({json:{schemaVersion:1,topicId,monthKey,syncState:'local_only'}})
          return true
        }
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey:url.split('/').pop(),
          syncState:'local_only',blocks:url === path ? [saved ?? original] : []}})
      } else if (req.method() === 'POST' && url === path+'/revisions') {
        const payload = req.postDataJSON()
        writes.push(payload)
        if (writes.length === 1) {
          await route.fulfill({status:422,json:{error:'invalid_month_revision'}})
        } else {
          await gate
          saved = {...original,revisionId:payload.revisionId,parentRevisionId:original.revisionId,
            editedAtMs:time+60000,document:payload.document}
          await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block:saved}})
        }
      } else return false
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  await button(monthKey).click()
  const row = page.locator('[data-block-id="'+original.blockId+'"]')
  await row.getByRole('button',{name:'编辑记录'}).click()
  const dialog = page.getByRole('dialog',{name:'编辑记录'})
  const body = dialog.locator('.ProseMirror'), save = button('保存到手机')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('初稿')
  await save.click()
  await dialog.getByRole('status').filter({hasText:'未完成操作'}).waitFor()
  assert.equal(await body.innerText(),'原文初稿')
  assert.equal(await dialog.getByRole('alert').count(),0)
  assert.ok(await body.isEditable())
  assert.ok(await save.isEnabled())
  assert.equal(writes.length,1)
  assert.deepEqual(writes[0].document,richDocument('原文初稿'))

  await body.click()
  await page.clock.install()
  await page.keyboard.press('Control+a')
  await page.keyboard.insertText('修改后的定稿')
  await dialog.getByRole('status').filter({hasText:'未保存的编辑'}).waitFor()
  await page.clock.fastForward(5000)
  assert.equal(writes.length,1)
  const sent = page.waitForRequest(r => r.method() === 'POST')
  await save.click()
  const second = (await sent).postDataJSON()
  assert.deepEqual(second.document,richDocument('修改后的定稿'))
  for (const request of [writes[0],second]) {
    assert.equal(request.blockId,original.blockId)
    assert.equal(request.parentRevisionId,original.revisionId)
    assert.equal(request.occurredAtMs,time)
    assert.equal(request.deleted,false)
  }
  assert.notEqual(second.operationId,writes[0].operationId)
  assert.notEqual(second.revisionId,writes[0].revisionId)
  assert.equal(await row.locator('.rich-preview').innerText(),'原文')
  assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
  // Hold the post-ACK topic refresh before the month can be read back.
  let releaseTopics
  const topicsGate = new Promise(resolve => { releaseTopics = resolve })
  await page.route('**/api/v3/topics',async route => {
    await topicsGate
    await route.fallback()
  },{times:1})
  const refreshing = page.waitForRequest(r => new URL(r.url()).pathname === '/api/v3/topics')
  release()
  await refreshing
  await page.getByText('已保存到手机',{exact:true}).waitFor()
  assert.ok(await row.getByRole('button',{name:'编辑记录'}).isDisabled())
  releaseTopics()
  if (incompleteReadback) {
    const warning = page.getByRole('alert').filter({hasText:'当前内容仅供查看'})
    await warning.waitFor()
    assert.equal(await row.locator('.rich-preview').innerText(),'原文')
    assert.equal(await button(monthKey).getAttribute('aria-pressed'),'true')
    assert.ok(await row.getByRole('button',{name:'编辑记录'}).isDisabled())
    assert.ok(await row.getByRole('button',{name:'删除记录'}).isDisabled())
    assert.ok(await button('＋ 追加记录').isDisabled())
    assert.equal(readbacks,1)
    assert.equal(writes.length,2)
    const message = await page.locator('.month-layout .save-state').innerText()
    assert.match(message,/读取到的数据不完整/)
    assert.doesNotMatch(message,/尚未确认保存|重试同一次保存/)
    await button('刷新主题与记录').click()
    await warning.waitFor({state:'hidden'})
    await row.locator('.rich-preview').filter({hasText:'修改后的定稿'}).waitFor()
    assert.equal(readbacks,2)
    assert.equal(await button(monthKey).getAttribute('aria-pressed'),'true')
    assert.equal(writes.length,2)
  }
  await row.locator('.rich-preview').filter({hasText:'修改后的定稿'}).waitFor()
  assert.equal(await row.locator('.rich-preview').innerText(),'修改后的定稿')
  await row.getByRole('button',{name:'编辑记录'}).click()
  assert.equal(await body.innerText(),'修改后的定稿')
  assert.equal(writes.length,2)
}

async function diarySectionFixture(t) {
  const id = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', revision = 'a'.repeat(64)
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e3', monthKey = '2025-09'
  const dayKey = monthKey+'-08', time = Date.parse(dayKey+'T08:00:00Z')
  const block = {topicId,monthKey,blockId:'block-actual-01',revisionId:'revision-actual-01',
    parentRevisionId:null,kind:'entry',dayKey,deleted:false,createdAtMs:time,
    occurredAtMs:time,editedAtMs:time,document:richDocument('长期记录原文')}
  const row = {id,title:'日记原题',date:dayKey,preview:'原文'}
  let phone = {id,title:row.title,revision,editable:true,document:richDocument(row.preview)}
  const reads = [], writes = []
  let socket
  const page = await workbench(t,{
    onSocket:ws => { socket = ws },
    diaries:[row],topics:[{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}],
    async handle(route,req,path) {
      if (path === '/api/v3/months/'+topicId+'/'+monthKey && req.method() === 'GET') {
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey,syncState:'local_only',blocks:[block]}})
        return true
      }
      if (path !== '/api/rich/diaries/'+id) return false
      if (req.method() === 'GET') reads.push(phone.revision)
      else if (req.method() === 'PUT') {
        const payload = req.postDataJSON()
        writes.push(payload)
        phone = {...phone,...payload,revision:phone.revision === revision ? 'b'.repeat(64) : 'd'.repeat(64)}
        row.title = payload.title
      } else return false
      await route.fulfill({json:phone})
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  const body = page.locator('.ProseMirror[contenteditable=true]')
  const heading = page.getByLabel('日记标题')
  function updatePhone(title,text,nextRevision) {
    Object.assign(row,{title,preview:text})
    phone = {...phone,title,document:richDocument(text),revision:nextRevision}
  }
  return {id,revision,page,button,body,heading,reads,writes,updatePhone,
    notify:() => socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,
      kind:'updated',id,source:'local'}))}
}

test('DN-187: a clean diary receives phone edits during long record browsing and rereads on reopen', async t => {
  const {id,revision,page,button,body,heading,reads,writes,updatePhone,notify} = await diarySectionFixture(t)
  const card = page.locator('.note')
  const selected = page.locator('.note.selected strong')
  const block = page.locator('[data-block-id="block-actual-01"]').filter({hasText:'长期记录原文'})
  await card.click()
  await body.getByText('原文',{exact:true}).waitFor()
  await page.clock.setFixedTime(new Date('2025-09-08T08:00:00Z'))
  await button('长期记录').click()
  await block.waitFor()

  const background = 'b'.repeat(64), latest = 'c'.repeat(64)
  const detail = page.waitForResponse(r => new URL(r.url()).pathname === '/api/rich/diaries/'+id)
  updatePhone('手机改题','后台更新正文',background)
  notify()
  assert.equal((await detail).status(),200)
  await block.waitFor()
  assert.equal(await button('长期记录').getAttribute('aria-pressed'),'true')
  await button('普通日记').click()
  await body.getByText('后台更新正文',{exact:true}).waitFor()
  assert.equal(await selected.innerText(),'手机改题')
  assert.equal(await heading.inputValue(),'手机改题')
  assert.deepEqual(reads,[revision,background])

  // A newer phone commit precedes its notification. Reopening must fetch it.
  updatePhone('最新标题','重开时正文',latest)
  await card.click()
  await body.getByText('重开时正文',{exact:true}).waitFor()
  assert.equal(await heading.inputValue(),'最新标题')
  assert.deepEqual(reads,[revision,background,latest])
  assert.deepEqual(writes,[])
  await heading.fill('电脑续写')
  await button('保存到手机').click()
  await page.locator('.save-state').filter({hasText:'已保存到手机'}).waitFor()
  assert.deepEqual(writes,[{title:'电脑续写',revision:latest,document:richDocument('重开时正文')}])
})

test('DN-187: switching to long records keeps a cancelled diary draft and drops only confirmed edits', async t => {
  const {revision,page,button,body,heading,reads,writes} = await diarySectionFixture(t)
  const prompts = []
  async function switchToRecords(discard) {
    page.once('dialog',dialog => {
      prompts.push(dialog.message())
      return discard ? dialog.accept() : dialog.dismiss()
    })
    await button('长期记录').click()
    assert.match(prompts.at(-1),/放弃本地草稿/)
  }
  await page.locator('.note').click()
  await body.getByText('原文',{exact:true}).waitFor()
  await page.clock.install({time:new Date('2025-09-08T08:00:00Z')})
  await page.clock.pauseAt(new Date('2025-09-08T08:00:01Z'))
  await heading.fill('保留的标题')
  await body.click()
  await page.keyboard.press('End')
  await page.keyboard.insertText('保留')
  await switchToRecords(false)
  assert.equal(await button('普通日记').getAttribute('aria-pressed'),'true')
  assert.equal(await heading.inputValue(),'保留的标题')
  assert.equal(await body.innerText(),'原文保留')
  assert.deepEqual(writes,[])
  await button('保存到手机').click()
  await page.locator('.save-state').filter({hasText:'已保存到手机'}).waitFor()
  const expected = [{title:'保留的标题',revision,document:richDocument('原文保留')}]
  assert.deepEqual(writes,expected)

  await heading.fill('放弃的标题')
  await body.click()
  await page.keyboard.press('End')
  await page.keyboard.insertText('不要保存')
  assert.equal(await body.innerText(),'原文保留不要保存')
  await switchToRecords(true)
  assert.equal(prompts.length,2)
  await page.locator('[data-block-id="block-actual-01"]').filter({hasText:'长期记录原文'}).waitFor()
  await page.clock.runFor(5000)
  await button('普通日记').click()
  assert.equal(await body.count(),0)
  assert.equal(await page.locator('.note.selected').count(),0)
  await page.locator('.note').click()
  await body.getByText('原文保留',{exact:true}).waitFor()
  assert.equal(await heading.inputValue(),'保留的标题')
  assert.deepEqual(reads,[revision,'b'.repeat(64)])
  await page.clock.runFor(5000)
  assert.deepEqual(writes,expected)
})

test('DN-187: cancelling a rich diary switch keeps the selection and saves only the original ID',
  t => checkCancelledDiarySwitch(t,false))

test('DN-187: cancelling a switch from a new rich diary keeps its selection and creates a distinct record',
  t => checkCancelledDiarySwitch(t,true))

async function checkCancelledDiarySwitch(t, creating) {
  const id = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', revision = 'a'.repeat(64)
  const diaries = ['甲','乙'].map((preview,i) => ({
    id:i ? id.slice(0,-1)+'3' : id,title:'同名',date:'2026-01-02',preview,
  }))
  const writes = [], reads = []
  const page = await workbench(t, {
    diaries,
    async handle(route,req,path) {
      if (creating) {
        if (path !== '/api/rich/diaries' || req.method() !== 'POST') return false
        const payload = req.postDataJSON()
        writes.push(payload)
        await route.fulfill({json:{...payload,editable:true,revision}})
        return true
      }
      if (path !== '/api/rich/diaries/'+id) return false
      if (req.method() === 'GET') {
        reads.push(path)
        await route.fulfill({json:{id,title:'同名',revision,editable:true,document:richDocument('原文')}})
      } else if (req.method() === 'PUT') {
        writes.push(req.postDataJSON())
        await route.fulfill({json:{...writes[0],id,editable:true,revision:'b'.repeat(64)}})
      } else return false
      return true
    },
  })
  const card = preview => page.locator('.note').filter({hasText:preview})
  if (creating) await page.getByRole('button',{name:'新建富文本日记'}).click()
  else await card('甲').click()
  const body = page.locator('.ProseMirror[contenteditable=true]')
  const original = await body.elementHandle()
  await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
  if (creating) await page.getByLabel('日记标题').fill('同名')
  const text = creating ? '新建草稿' : '原文草稿'
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText(creating ? text : '草稿')
  await page.keyboard.press('Shift+ArrowLeft')
  await page.keyboard.press('Shift+ArrowLeft')
  const selection = () => page.evaluate(() => window.getSelection().toString())
  assert.equal(await selection(),'草稿')
  let prompt
  page.once('dialog',async dialog => {
    prompt = dialog.message()
    await dialog.dismiss()
  })
  await card('乙').click()
  assert.match(prompt,/放弃本地草稿/)
  assert.equal(await page.getByLabel('日记标题').inputValue(),'同名')
  if (creating) assert.equal(await page.locator('.note.selected').count(),0)
  else assert.equal(await page.locator('.note.selected small').innerText(),'甲')
  assert.ok(await body.evaluate((el,previous) => el === previous,original))
  assert.equal(await body.innerText(),text)
  assert.equal(await selection(),'草稿')
  assert.match(await page.locator('.save-state').innerText(),/未保存/)
  assert.deepEqual(writes,[])
  await page.getByRole('button',{name:'保存到手机',exact:true}).click()
  await page.locator('.save-state').filter({hasText:'已保存到手机'}).waitFor()
  if (creating) {
    assert.equal(writes.length,1)
    const created = writes[0].id
    assert.match(created,/^[0-9a-f-]{36}$/)
    assert.ok(diaries.every(item => item.id !== created))
    assert.deepEqual(writes,[{id:created,title:'同名',document:richDocument(text)}])
    return
  }
  assert.deepEqual(writes,[{title:'同名',document:richDocument(text),revision}])
  assert.deepEqual(reads,['/api/rich/diaries/'+id])
}

async function startRichDiarySave(t, {conflict = false, holdReload} = {}) {
  const id = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2'
  const diaries = ['甲','乙'].map((preview,i) => ({
    id:i ? id.slice(0,-1)+'3' : id,title:'同名',date:'2026-01-02',preview,
  }))
  const revision = 'a'.repeat(64), next = 'b'.repeat(64)
  const writes = []
  let release, reads = 0
  const firstResponse = new Promise(resolve => { release = resolve })
  const page = await workbench(t, {
    diaries,
    async handle(route,req,path) {
      if (path !== '/api/rich/diaries/'+id) return false
      if (req.method() === 'GET') {
        reads++
        const phone = conflict && reads > 1
        if (phone && reads === 2 && holdReload) await holdReload
        await route.fulfill({json:{id,title:phone ? '手机标题' : '同名',revision:phone ? next : revision,
          editable:true,document:richDocument(phone ? '手机新版本' : '原文')}})
      } else if (req.method() === 'PUT') {
        const payload = req.postDataJSON()
        writes.push(payload)
        const first = writes.length === 1
        if (first) await firstResponse
        if (conflict) {
          await route.fulfill({status:409,json:{error:'stale_revision'}})
          return true
        }
        await route.fulfill({json:{...payload,id,editable:true,revision:first ? next : 'c'.repeat(64)}})
      } else return false
      return true
    },
  })
  await page.locator('.note').filter({hasText:'甲'}).click()
  const title = page.getByLabel('日记标题'), body = page.locator('.ProseMirror[contenteditable=true]')
  const status = page.locator('.save-state'), save = page.getByRole('button',{name:'保存到手机',exact:true})
  const original = await body.elementHandle()
  await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('初稿')
  const sent = page.waitForRequest(req => req.method() === 'PUT')
  await save.click()
  await sent
  const first = {title:'同名',document:richDocument('原文初稿'),revision}
  return {page,title,body,status,save,original,writes,first,next,readCount:() => reads,release}
}

async function editRichDiaryDuringSave(t, options) {
  const pending = await startRichDiarySave(t,options)
  const {page,title,body,writes,first,release} = pending
  await title.fill('新标题')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('补充')
  await page.clock.runFor(2500)
  assert.deepEqual(writes,[first])
  release()
  return pending
}

test('DN-187: pending rich diary save guards browser navigation until the phone ACK', async t => {
  const {page,title,body,status,save,writes,first,release} = await startRichDiarySave(t)
  const url = page.url(), prompts = []
  page.on('dialog',async dialog => {
    prompts.push(dialog.type())
    if (prompts.length === 1) await dialog.dismiss()
    else await dialog.accept()
  })
  try {
    await assert.rejects(page.goto('about:blank'),/net::ERR_ABORTED/)
    assert.deepEqual(prompts,['beforeunload'])
    assert.equal(page.url(),url)
    await page.clock.runFor(5000)
    assert.equal(await page.locator('.note.selected small').innerText(),'甲')
    assert.equal(await title.inputValue(),first.title)
    assert.equal(await body.innerText(),'原文初稿')
    assert.ok(await page.getByRole('button',{name:'保存中…',exact:true}).isDisabled())
    assert.doesNotMatch(await status.innerText(),/已保存到手机/)
    assert.deepEqual(writes,[first])
  } finally {
    release()
  }
  await status.filter({hasText:'已保存到手机'}).waitFor()
  await page.clock.runFor(5000)
  assert.ok(await save.isDisabled())
  assert.equal(await body.innerText(),'原文初稿')
  await page.goto('about:blank')
  assert.equal(page.url(),'about:blank')
  assert.deepEqual(prompts,['beforeunload'])
  assert.deepEqual(writes,[first])
})

test('DN-187: a late rich diary ACK preserves newer edits and advances only the original revision', async t => {
  const {page,title,body,status,save,original,writes,first,next} = await editRichDiaryDuringSave(t)
  await status.filter({hasText:'期间的新输入尚待保存'}).waitFor()
  assert.equal(await title.inputValue(),'新标题')
  assert.ok(await body.evaluate((el,prev) => el === prev,original))
  assert.equal(await body.innerText(),'原文初稿补充')
  assert.ok(await save.isEnabled())
  assert.deepEqual(writes,[first])

  await page.clock.runFor(2500)
  await status.filter({hasText:'已保存到手机'}).waitFor()
  await page.clock.runFor(5000)
  assert.deepEqual(writes,[first,{title:'新标题',document:richDocument('原文初稿补充'),revision:next}])
  assert.equal(await page.locator('.note.selected small').innerText(),'甲')
  assert.equal(await body.innerText(),'原文初稿补充')
  assert.ok(await save.isDisabled())
})

test('DN-187: a late rich diary conflict keeps newer input until confirmed phone reload', async t => {
  const {page,title,body,status,save,original,writes,first,readCount} =
    await editRichDiaryDuringSave(t,{conflict:true})
  await status.filter({hasText:'已暂停覆盖保存'}).waitFor()
  const reload = page.getByRole('button',{name:'放弃草稿并读取手机版本'})
  for (const discard of [false,true]) {
    await page.clock.runFor(5000)
    assert.equal(await title.inputValue(),'新标题')
    assert.ok(await body.evaluate((el,prev) => el === prev,original))
    assert.equal(await body.innerText(),'原文初稿补充')
    assert.ok(await save.isDisabled())
    assert.equal(readCount(),1)
    assert.deepEqual(writes,[first])
    let message
    page.once('dialog',async dialog => {
      message = dialog.message()
      if (discard) await dialog.accept()
      else await dialog.dismiss()
    })
    await reload.click()
    assert.match(message,/放弃当前未保存草稿/)
  }
  await status.filter({hasText:'可以编辑'}).waitFor()
  await page.clock.runFor(5000)
  assert.equal(readCount(),2)
  assert.equal(await title.inputValue(),'手机标题')
  assert.equal(await body.innerText(),'手机新版本')
  assert.equal(await page.locator('.note.selected small').innerText(),'甲')
  assert.equal(await reload.count(),0)
  assert.ok(await save.isDisabled())
  assert.deepEqual(writes,[first])
})

test('DN-187: typing during a confirmed rich diary reload protects the newer draft', async t => {
  let release
  const holdReload = new Promise(resolve => { release = resolve })
  const {page,title,body,status,save,original,writes,first,readCount} =
    await editRichDiaryDuringSave(t,{conflict:true,holdReload})
  await status.filter({hasText:'已暂停覆盖保存'}).waitFor()
  const reload = page.getByRole('button',{name:'放弃草稿并读取手机版本'})
  const reading = page.waitForRequest(req => req.method() === 'GET' && req.url().includes('/api/rich/diaries/'))
  page.once('dialog',dialog => dialog.accept())
  await reload.click()
  await reading
  await title.fill('重读期间标题')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('再写')
  release()
  await status.filter({hasText:'已保留本地草稿并忽略过期响应'}).waitFor()
  await page.clock.runFor(5000)
  assert.equal(await title.inputValue(),'重读期间标题')
  assert.ok(await body.evaluate((el,prev) => el === prev,original))
  assert.equal(await body.innerText(),'原文初稿补充再写')
  assert.equal(await page.locator('.note.selected small').innerText(),'甲')
  assert.ok(await save.isDisabled())
  assert.equal(readCount(),2)
  assert.deepEqual(writes,[first])

  page.once('dialog',dialog => dialog.accept())
  await reload.click()
  await status.filter({hasText:'可以编辑'}).waitFor()
  await page.clock.runFor(5000)
  assert.equal(readCount(),3)
  assert.equal(await title.inputValue(),'手机标题')
  assert.equal(await body.innerText(),'手机新版本')
  assert.equal(await page.locator('.note.selected small').innerText(),'甲')
  assert.equal(await reload.count(),0)
  assert.deepEqual(writes,[first])
})

test('DN-187: phone deletion during rich diary editing keeps the draft without updating or recreating it',
  t => checkRichDiaryDeletion(t,false))

test('DN-187: reconnect after a missed phone deletion checks the original rich diary and protects the draft',
  t => checkRichDiaryDeletion(t,true))

async function checkRichDiaryDeletion(t, reconnect) {
  const id = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2'
  const target = {id,title:'同名',date:'2026-01-02',preview:'原记录'}
  const diaries = [target,{...target,id:id.slice(0,-1)+'3',preview:'另一篇'}]
  const writes = []
  let socket
  const page = await workbench(t, {
    diaries,
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (req.method() !== 'GET' || path !== '/api/rich/diaries/'+id) return false
      if (diaries.includes(target)) {
        await route.fulfill({json:{id,title:target.title,revision:'a'.repeat(64),
          editable:true,text:'原文',document:richDocument('原文')}})
      } else {
        await route.fulfill({status:404,json:{error:'diary_not_found'}})
      }
      return true
    },
  })
  page.on('request',req => {
    if (req.method() !== 'GET') writes.push([req.method(),new URL(req.url()).pathname])
  })
  await page.locator('.note').filter({hasText:target.preview}).click()
  const body = page.locator('.ProseMirror[contenteditable=true]')
  const title = page.getByLabel('日记标题')
  const save = page.getByRole('button',{name:'保存到手机',exact:true})
  const status = page.locator('.save-state')
  await body.filter({hasText:'原文'}).waitFor()
  await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
  await title.fill('本地标题')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('草稿')
  assert.ok(await save.isEnabled())

  const previous = socket
  if (reconnect) {
    await previous.close({code:1000})
    await page.getByText('正在连接手机',{exact:true}).waitFor()
  }
  diaries.shift()
  const missing = page.waitForResponse(response =>
    new URL(response.url()).pathname === '/api/rich/diaries/'+id && response.request().method() === 'GET')
  if (reconnect) {
    // No deletion event is replayed. The new socket only requests a snapshot refresh.
    await page.clock.runFor(500)
    await page.getByText('已连接手机',{exact:true}).waitFor()
    assert.notEqual(socket,previous)
    socket.send(JSON.stringify({type:'reset',epoch:'fixture',sequence:1,reason:'new_or_unknown_cursor'}))
  } else {
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,kind:'deleted',id,source:'local'}))
  }
  const response = await missing
  assert.equal(response.status(),404)
  assert.deepEqual(await response.json(),{error:'diary_not_found'})
  await status.filter({hasText:'本地草稿已保留，需先处理版本冲突'}).waitFor()
  await page.clock.runFor(5000)
  assert.deepEqual(await page.locator('.note small').allTextContents(),['另一篇'])
  assert.equal(await page.locator('.note.selected').count(),0)
  assert.equal(await body.innerText(),'原文草稿')
  assert.ok(await save.isDisabled())
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('补充')
  await page.keyboard.press('Control+s')
  await page.clock.runFor(5000)
  assert.equal(await title.inputValue(),'本地标题')
  assert.equal(await body.innerText(),'原文草稿补充')
  assert.ok(await save.isDisabled())
  assert.doesNotMatch(await status.innerText(),/已保存到手机/)
  assert.deepEqual(writes,[])
}

test('DN-186: rich diary live updates refresh clean text but protect a newer local draft',
  t => checkRichDiaryRefresh(t))

test('DN-187: cancelling browser navigation protects a conflicted rich diary until explicit reload',
  t => checkRichDiaryRefresh(t, {checkLeave:true}))

test('DN-186: rich diary reconnect reset checks the phone revision before saving an offline draft',
  t => checkRichDiaryRefresh(t, {reconnect:true}))

test('DN-187: live read-only phone revision preserves the rich draft until confirmed reload',
  t => checkRichDiaryRefresh(t, {readOnly:true}))

test('DN-187: rich diary reconnect with unchanged revision autosaves the offline draft once',
  t => checkRichDiaryRefresh(t, {reconnect:true, unchanged:true}))

test('DN-187: temporary rich diary read failure on reconnect protects the draft without claiming a phone change',
  t => checkRichDiaryRefresh(t, {reconnect:true, temporaryFailure:true}))

async function checkRichDiaryRefresh(t, {
  reconnect = false, readOnly = false, unchanged = false, checkLeave = false, temporaryFailure = false,
} = {}) {
  const id = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2'
  const diaries = [{id,title:'同名',date:'2026-01-02',preview:'甲'}]
  let socket, version = 0, epoch = 'fixture'
  const reads = [], writes = []
  const page = await workbench(t, {
    diaries,
    epoch: () => epoch,
    onSocket: ws => { socket = ws },
    async handle(route,req,path) {
      if (path !== '/api/rich/diaries/'+id) return false
      if (req.method() === 'GET') {
        if (temporaryFailure && reads.length === 2) {
          reads.push(503)
          await route.fulfill({status:503,json:{error:'unavailable'}})
          return true
        }
        reads.push(version)
        const editable = !(readOnly && version === 2)
        const text = editable ? '手机版本'+version : '手机媒体预览'
        await route.fulfill({json:{id,title:'手机标题'+version,revision:'abc'[version].repeat(64),
          text,editable,document:editable ? richDocument(text) : null}})
      } else {
        writes.push({method:req.method(),payload:req.postDataJSON()})
        await route.fulfill({json:{id,revision:'d'.repeat(64)}})
      }
      return true
    },
  })
  function phoneUpdate() {
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:++version,
      kind:'updated',id,source:'local'}))
  }
  await page.locator('.note').filter({hasText:'甲'}).click()
  const body = page.locator('.ProseMirror[contenteditable=true]')
  const title = page.getByLabel('日记标题')
  await body.filter({hasText:'手机版本0'}).waitFor()
  phoneUpdate()
  await body.filter({hasText:'手机版本1'}).waitFor()
  assert.equal(await title.inputValue(),'手机标题1')

  await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
  const previous = socket
  if (reconnect) {
    await previous.close({code:1000})
    await page.getByText('正在连接手机',{exact:true}).waitFor()
  }
  await title.fill('本地标题')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('草稿')
  if (reconnect) {
    // A new event epoch does not imply a new document revision.
    epoch = 'new-phone-epoch'
    if (!unchanged && !temporaryFailure) version++
    assert.deepEqual(reads,[0,1])
    await page.clock.runFor(500)
    await page.getByText('已连接手机',{exact:true}).waitFor()
    assert.notEqual(socket,previous)
    const cursor = new URL(socket.url()).searchParams
    assert.equal(cursor.get('epoch'),'fixture')
    assert.equal(cursor.get('since'),'1')
    const recheck = page.waitForResponse(response =>
      new URL(response.url()).pathname === '/api/rich/diaries/'+id && response.request().method() === 'GET')
    socket.send(JSON.stringify({type:'reset',epoch,sequence:0,reason:'new_or_unknown_cursor'}))
    const response = await recheck
    if (temporaryFailure) {
      assert.equal(response.status(),503)
      const status = page.locator('.save-state')
      const reload = page.getByRole('button',{name:'放弃草稿并读取手机版本'})
      const save = page.getByRole('button',{name:'保存到手机',exact:true})
      await reload.waitFor()
      const message = await status.innerText()
      for (const confirm of [false,true]) {
        await page.clock.runFor(5000)
        assert.equal(await title.inputValue(),'本地标题')
        assert.equal(await body.innerText(),'手机版本1草稿')
        assert.ok(await save.isDisabled())
        assert.deepEqual(reads,[0,1,503])
        assert.deepEqual(writes,[])
        page.once('dialog',dialog => confirm ? dialog.accept() : dialog.dismiss())
        await reload.click()
      }
      await status.filter({hasText:'可以编辑'}).waitFor()
      assert.equal(await title.inputValue(),'手机标题1')
      assert.equal(await body.innerText(),'手机版本1')
      assert.deepEqual(reads,[0,1,503,1])
      assert.deepEqual(writes,[])
      await title.fill('重读后编辑')
      await save.click()
      await status.filter({hasText:'已保存到手机'}).waitFor()
      await page.clock.runFor(5000)
      assert.deepEqual(writes,[{method:'PUT',payload:{
        title:'重读后编辑',document:richDocument('手机版本1'),revision:'b'.repeat(64),
      }}])
      assert.doesNotMatch(message,/已有新版本|已删除|不存在|已保存到手机/)
      return
    }
    const phone = await response.json()
    if (unchanged) {
      const revision = 'b'.repeat(64)
      assert.equal(phone.id,id)
      assert.equal(phone.revision,revision)
      assert.deepEqual(reads,[0,1,1])
      assert.deepEqual(writes,[])
      assert.equal(await title.inputValue(),'本地标题')
      assert.equal(await body.innerText(),'手机版本1草稿')
      const status = page.locator('.save-state')
      assert.doesNotMatch(await status.innerText(),/版本冲突|已保存到手机/)
      await page.clock.runFor(2500)
      await status.filter({hasText:'已保存到手机'}).waitFor()
      await page.clock.runFor(5000)
      assert.deepEqual(writes,[{method:'PUT',payload:{
        title:'本地标题',document:richDocument('手机版本1草稿'),revision,
      }}])
      assert.equal(await body.innerText(),'手机版本1草稿')
      assert.equal(await page.getByRole('button',{name:'放弃草稿并读取手机版本'}).count(),0)
      return
    }
  } else {
    phoneUpdate()
  }
  await page.locator('.save-state').filter({hasText:'本地草稿已保留，需先处理版本冲突'}).waitFor()
  await page.clock.runFor(5000)
  assert.equal(await title.inputValue(),'本地标题')
  assert.equal(await body.innerText(),'手机版本1草稿')
  assert.ok(await page.getByRole('button',{name:'保存到手机',exact:true}).isDisabled())
  assert.deepEqual(reads,[0,1,2])
  assert.deepEqual(writes,[])

  const prompts = []
  if (checkLeave) {
    const url = page.url()
    page.once('dialog',async dialog => {
      prompts.push(dialog.type())
      await dialog.dismiss()
    })
    await assert.rejects(page.goto('about:blank'),/net::ERR_ABORTED/)
    assert.deepEqual(prompts,['beforeunload'])
    assert.equal(page.url(),url)
    await page.clock.runFor(5000)
    assert.equal(await title.inputValue(),'本地标题')
    assert.equal(await body.innerText(),'手机版本1草稿')
    assert.match(await page.locator('.save-state').innerText(),/版本冲突/)
    assert.ok(await page.getByRole('button',{name:'保存到手机',exact:true}).isDisabled())
    assert.deepEqual(reads,[0,1,2])
    assert.deepEqual(writes,[])
  }
  if (reconnect || readOnly) {
    page.once('dialog',dialog => dialog.dismiss())
    await page.getByRole('button',{name:'放弃草稿并读取手机版本'}).click()
    await page.clock.runFor(5000)
    assert.equal(await body.innerText(),'手机版本1草稿')
    assert.equal(await title.inputValue(),'本地标题')
    assert.deepEqual(reads,[0,1,2])
    assert.deepEqual(writes,[])
  }
  page.once('dialog',dialog => dialog.accept())
  await page.getByRole('button',{name:'放弃草稿并读取手机版本'}).click()
  if (readOnly) {
    await page.getByRole('heading',{name:'只读保护'}).waitFor()
    assert.equal(await body.count(),0)
    assert.equal(await title.isEditable(),false)
    assert.equal(await page.locator('.readonly pre').textContent(),'手机媒体预览')
    assert.ok(await page.getByRole('button',{name:'保存到手机',exact:true}).isDisabled())
    assert.equal(await page.getByRole('button',{name:'放弃草稿并读取手机版本'}).count(),0)
    await page.keyboard.press('Control+s')
    await page.clock.runFor(5000)
    assert.match(await page.locator('.save-state').innerText(),/保持只读/)
  } else {
    await body.filter({hasText:'手机版本2'}).waitFor()
    assert.equal(await body.innerText(),'手机版本2')
  }
  assert.equal(await title.inputValue(),'手机标题2')
  assert.deepEqual(reads,[0,1,2,2])
  assert.deepEqual(writes,[])

  if (checkLeave) {
    page.once('dialog',async dialog => {
      prompts.push(dialog.type())
      await dialog.accept()
    })
    await page.goto('about:blank')
    assert.equal(page.url(),'about:blank')
    assert.deepEqual(prompts,['beforeunload'])
    assert.deepEqual(writes,[])
  }

  if (reconnect) {
    await title.fill('重读后编辑')
    await page.getByRole('button',{name:'保存到手机',exact:true}).click()
    await page.locator('.save-state').filter({hasText:'已保存到手机'}).waitFor()
    assert.deepEqual(writes,[{method:'PUT',payload:{
      title:'重读后编辑',document:richDocument('手机版本2'),revision:'c'.repeat(64),
    }}])
  }
}

test('DN-187: second rich diary save updates the created ID with the first phone revision', async t => {
  const path = '/api/rich/diaries', title = '合成日记'
  const revision = '7b'.repeat(32), writes = []
  let acknowledge
  const firstAck = new Promise(resolve => { acknowledge = resolve })
  const page = await workbench(t, {
    async handle(route,req,url) {
      const method = req.method()
      if (!(method === 'POST' && url === path) &&
          !(method === 'PUT' && url.startsWith(path+'/'))) return false
      const payload = req.postDataJSON()
      writes.push({method,url,payload})
      if (method === 'POST') {
        await firstAck
        await route.fulfill({json:{...payload,editable:true,revision}})
      } else {
        await route.fulfill({json:{...payload,id:url.split('/').pop(),editable:true,revision:'c'.repeat(64)}})
      }
      return true
    },
  })
  await page.getByRole('button',{name:'新建富文本日记'}).click()
  const body = page.locator('.ProseMirror[contenteditable=true]')
  const save = page.getByRole('button',{name:'保存到手机',exact:true})
  const saved = page.locator('.save-state').filter({hasText:'已保存到手机'})
  await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
  await page.getByLabel('日记标题').fill(title)
  await body.click()
  await page.keyboard.insertText('初稿')
  const sent = page.waitForRequest(req => req.method() === 'POST')
  await save.click()
  const {id} = (await sent).postDataJSON()
  assert.match(id,/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)
  assert.equal(await saved.count(),0)
  acknowledge()
  await saved.waitFor()
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('补充')
  assert.equal(await saved.count(),0)
  await save.click()
  await saved.waitFor()
  await page.clock.runFor(5000)
  assert.deepEqual(writes,[
    {method:'POST',url:path,payload:{id,title,document:richDocument('初稿')}},
    {method:'PUT',url:path+'/'+id,payload:{title,document:richDocument('初稿补充'),revision}},
  ])
  assert.equal(await body.innerText(),'初稿补充')
  assert.ok(await save.isDisabled())
})

test('DN-187: reversed same-title diary reads preserve the second draft and its save target', async t => {
  const title = '周报', date = '2027-01-01'
  const first = {id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e2',title,date,preview:'甲组'}
  const second = {...first,id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e3',preview:'乙组'}
  const path = row => '/api/rich/diaries/'+row.id
  const reads = [], writes = [], revision = 'b'.repeat(64)
  let release
  const pending = new Promise(resolve => { release = resolve })
  const page = await workbench(t,{
    diaries:[first,second],
    async handle(route,req,url) {
      const row = [first,second].find(item => path(item) === url)
      if (!row) return false
      if (req.method() === 'GET') {
        reads.push(url)
        if (row === first) await pending
        await route.fulfill({json:{id:row.id,title,editable:true,
          revision:row === first ? 'a'.repeat(64) : revision,
          document:richDocument(row.preview+'完整正文')}})
      } else if (req.method() === 'PUT') {
        writes.push({url,payload:req.postDataJSON()})
        await route.fulfill({json:{id:row.id,revision:'c'.repeat(64)}})
      } else return false
      return true
    },
  })
  await page.getByLabel('搜索当前日记列表').fill(title)
  const card = row => page.locator('.note').filter({hasText:row.preview})
  const body = page.locator('.ProseMirror[contenteditable=true]')
  const heading = page.getByLabel('日记标题')
  const status = page.locator('.save-state')
  const started = page.waitForRequest(req => new URL(req.url()).pathname === path(first))
  try {
    await card(first).click()
    await started
    await card(second).click()
    await body.getByText('乙组完整正文',{exact:true}).waitFor()
    await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
    await heading.fill('乙组周报草稿')
    await body.click()
    await page.keyboard.press('End')
    await page.keyboard.insertText('新增')
  } finally {
    release()
  }
  await status.filter({hasText:'已保留本地草稿并忽略过期响应'}).waitFor()
  assert.deepEqual(reads,[path(first),path(second)])
  assert.deepEqual(writes,[])
  assert.equal(await page.locator('.note.selected small').innerText(),'乙组')
  assert.equal(await heading.inputValue(),'乙组周报草稿')
  assert.equal(await body.innerText(),'乙组完整正文新增')
  await page.getByRole('button',{name:'保存到手机',exact:true}).click()
  await status.filter({hasText:'已保存到手机'}).waitFor()
  await page.clock.runFor(5000)
  assert.deepEqual(writes,[{url:path(second),payload:{
    title:'乙组周报草稿',revision,document:richDocument('乙组完整正文新增'),
  }}])
})

test('DN-187: a pending rich diary read follows the chosen ID through a live search reorder', async t => {
  const title = '周报', date = '2027-01-01'
  const target = {id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e2',title,date,preview:'项目乙'}
  const sibling = {...target,id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e3',preview:'项目甲'}
  const other = {...target,id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e4',preview:'其他'}
  const rows = [other,target,sibling]
  const path = '/api/rich/diaries/'+target.id, revision = 'a'.repeat(64)
  const reads = [], writes = []
  let socket, release
  const pending = new Promise(resolve => { release = resolve })
  const page = await workbench(t,{
    diaries:rows,
    onSocket:ws => { socket = ws },
    async handle(route,req,url) {
      if (url !== path) return false
      if (req.method() === 'GET') {
        reads.push(url)
        await pending
        await route.fulfill({json:{id:target.id,title,revision,editable:true,
          document:richDocument('项目乙完整正文')}})
      } else if (req.method() === 'PUT') {
        writes.push({url,payload:req.postDataJSON()})
        await route.fulfill({json:{id:target.id,revision:'b'.repeat(64)}})
      } else return false
      return true
    },
  })
  const search = page.getByLabel('搜索当前日记列表')
  const previews = page.locator('.note small')
  await previews.filter({hasText:'其他'}).waitFor()
  await search.fill('项目')
  await page.getByText('其他',{exact:true}).waitFor({state:'hidden'})
  assert.deepEqual(await previews.allTextContents(),['项目乙','项目甲'])
  const started = page.waitForRequest(req => new URL(req.url()).pathname === path)
  await page.locator('.note').first().click()
  await started
  const body = page.locator('.ProseMirror[contenteditable=true]')
  try {
    rows.splice(0,rows.length,{...sibling,preview:'项目甲更新'},other,target)
    socket.send(JSON.stringify({type:'invalidate',epoch:'fixture',sequence:1,
      kind:'updated',id:sibling.id,source:'local'}))
    await page.getByText('项目甲更新',{exact:true}).waitFor()
    assert.deepEqual(await previews.allTextContents(),['项目甲更新','项目乙'])
    assert.equal(await body.count(),0)
    assert.deepEqual(writes,[])
  } finally {
    release()
  }
  await body.getByText('项目乙完整正文',{exact:true}).waitFor()
  assert.equal(await search.inputValue(),'项目')
  assert.equal(await page.locator('.note.selected small').innerText(),'项目乙')
  await page.getByLabel('日记标题').fill('乙周报')
  await page.getByRole('button',{name:'保存到手机',exact:true}).click()
  await page.locator('.save-state').filter({hasText:'已保存到手机'}).waitFor()
  assert.deepEqual(reads,[path])
  assert.deepEqual(writes,[{url:path,payload:{title:'乙周报',revision,
    document:richDocument('项目乙完整正文')}}])
})

test('DN-187: saving a diary that leaves search results never retargets its same-title sibling', async t => {
  const title = '周报', date = '2027-01-01'
  const target = {id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e2',title,date,preview:'待核对乙'}
  const sibling = {...target,id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e3',preview:'待核对甲'}
  const path = '/api/rich/diaries/'+target.id
  const reads = [], writes = []
  const revisions = ['a','b','c'].map(c => c.repeat(64))
  const page = await workbench(t,{
    diaries:[sibling,target],
    async handle(route,req,url) {
      // Any request for the sibling or a new record is unexpected.
      if (url !== path) return false
      if (req.method() === 'GET') reads.push(url)
      else if (req.method() === 'PUT') {
        const payload = req.postDataJSON()
        writes.push({url,payload})
        target.preview = payload.document.content[0].content[0].text
      } else return false
      await route.fulfill({json:{id:target.id,title,editable:true,
        revision:revisions[writes.length],document:richDocument(target.preview)}})
      return true
    },
  })
  const search = page.getByLabel('搜索当前日记列表')
  const cards = page.locator('.note')
  const selected = page.locator('.note.selected small')
  const body = page.locator('.ProseMirror[contenteditable=true]')
  await search.fill('待核对')
  await cards.filter({hasText:'待核对乙'}).press('Enter')
  await body.getByText('待核对乙',{exact:true}).waitFor()
  assert.equal(await selected.innerText(),'待核对乙')
  await page.clock.install({time:new Date('2027-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2027-01-01T00:00:01Z'))
  const save = page.getByRole('button',{name:'保存到手机',exact:true})
  const saved = page.locator('.save-state').filter({hasText:'已保存到手机'})
  await body.click()
  await page.keyboard.press('Control+a')
  await page.keyboard.insertText('已核对乙')
  await save.click()
  await saved.waitFor()
  await cards.filter({hasText:'待核对乙'}).waitFor({state:'detached'})
  assert.equal(await search.inputValue(),'待核对')
  assert.deepEqual(await cards.locator('small').allTextContents(),['待核对甲'])
  assert.equal(await selected.count(),0)
  assert.equal(await body.innerText(),'已核对乙')

  await body.click()
  await page.keyboard.press('End')
  await page.keyboard.insertText('完成')
  await save.click()
  await saved.waitFor()
  await search.fill('')
  await selected.filter({hasText:'已核对乙完成'}).waitFor()
  assert.equal(await selected.innerText(),'已核对乙完成')
  await page.clock.runFor(5000)
  assert.deepEqual(reads,[path])
  assert.deepEqual(writes,['已核对乙','已核对乙完成'].map((text,i) => ({
    url:path,payload:{title,revision:revisions[i],document:richDocument(text)},
  })))
})

test('DN-187: reopening a newly created rich diary reads its latest phone document and revision by ID', async t => {
  const path = '/api/rich/diaries', title = '同名', date = '2026-01-02'
  const sibling = {id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e2',title,date,preview:'另一篇'}
  const items = [sibling], reads = [], writes = []
  let phone
  const page = await workbench(t, {
    diaries:items,
    async handle(route,req,url) {
      const method = req.method()
      if (method === 'POST' && url === path) {
        const payload = req.postDataJSON()
        writes.push({method,url,payload})
        phone = {...payload,editable:true,revision:'a'.repeat(64)}
        items.unshift({id:phone.id,title,date,preview:'首次正文'})
        await route.fulfill({json:phone})
      } else if (method === 'GET' && url === path+'/'+sibling.id) {
        reads.push(url)
        await route.fulfill({json:{id:sibling.id,title,editable:true,revision:'b'.repeat(64),
          document:richDocument('另一篇正文')}})
      } else if (phone && url === path+'/'+phone.id && method === 'GET') {
        reads.push(url)
        await route.fulfill({json:phone})
      } else if (phone && url === path+'/'+phone.id && method === 'PUT') {
        const payload = req.postDataJSON()
        writes.push({method,url,payload})
        await route.fulfill({json:{...phone,...payload,revision:'d'.repeat(64)}})
      } else return false
      return true
    },
  })
  await page.getByRole('button',{name:'新建富文本日记'}).click()
  const body = page.locator('.ProseMirror[contenteditable=true]')
  const heading = page.getByLabel('日记标题')
  const save = page.getByRole('button',{name:'保存到手机',exact:true})
  const saved = page.locator('.save-state').filter({hasText:'已保存到手机'})
  await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
  await heading.fill(title)
  await body.click()
  await page.keyboard.insertText('首次正文')
  await save.click()
  await saved.waitFor()
  const {id} = phone
  assert.notEqual(id,sibling.id)
  const card = preview => page.locator('.note').filter({hasText:preview})
  await card('首次正文').waitFor()
  await card('另一篇').click()
  await body.getByText('另一篇正文',{exact:true}).waitFor()
  assert.deepEqual(reads,[path+'/'+sibling.id])

  // Only the phone detail response has this second paragraph and newer revision.
  const document = richDocument('首次正文')
  document.content.push(...richDocument('手机新增段落').content)
  document.content[1].content[0].marks = [{type:'bold'}]
  const revision = 'c'.repeat(64)
  phone = {...phone,document,revision}
  await card('首次正文').click()
  await body.getByText('手机新增段落',{exact:true}).waitFor()
  assert.deepEqual(await body.locator('p').allTextContents(),['首次正文','手机新增段落'])
  assert.deepEqual(reads,[path+'/'+sibling.id,path+'/'+id])
  assert.deepEqual(writes,[{method:'POST',url:path,payload:{id,title,document:richDocument('首次正文')}}])

  await heading.fill('读回后改题')
  await save.click()
  await saved.waitFor()
  assert.equal(writes.length,2)
  assert.deepEqual(writes[1],{method:'PUT',url:path+'/'+id,payload:{title:'读回后改题',document,revision}})
})

for (const scenario of ['before phone insert','after phone insert','after phone insert with subsequent edits']) {
  test('DN-187: first rich diary save loses connection '+scenario, async t => {
    const committed = scenario !== 'before phone insert'
    const rows = new Map(), requests = []
    const revision = 'a'.repeat(64)
    const page = await workbench(t, {
      diaries: [],
      async handle(route,req,path) {
        if (path !== '/api/rich/diaries' || req.method() !== 'POST') return false
        const payload = req.postDataJSON()
        requests.push(payload)
        // ModLanRichWriter.create reuses an identical record with the same ID.
        if (requests.length === 1 && !committed) {
          await route.abort('connectionreset')
          return true
        }
        const previous = rows.get(payload.id)
        if (previous && (previous.title !== payload.title ||
            JSON.stringify(previous.document) !== JSON.stringify(payload.document))) {
          await route.fulfill({status:409,json:{error:'id_collision'}})
          return true
        }
        if (!previous) rows.set(payload.id,{...payload,editable:true,revision})
        if (requests.length === 1) await route.abort('connectionreset')
        else await route.fulfill({json:rows.get(payload.id)})
        return true
      },
    })
    await page.getByRole('button',{name:'新建富文本日记'}).click()
    const title = page.getByLabel('日记标题')
    const body = page.locator('.ProseMirror[contenteditable=true]')
    const status = page.locator('.save-state')
    const save = page.getByRole('button',{name:'保存到手机',exact:true})
    await page.clock.install({time:new Date('2026-01-01T00:00:00Z')})
    await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'))
    await title.fill('首次保存')
    await body.click()
    await page.keyboard.insertText('本地草稿')
    await save.click()
    await status.filter({hasText:'尚未确认保存'}).waitFor()
    assert.doesNotMatch(await status.innerText(),/已保存到手机/)
    assert.equal(await title.inputValue(),'首次保存')
    assert.equal(await body.innerText(),'本地草稿')
    assert.equal(rows.size,committed ? 1 : 0)
    assert.equal(requests.length,1)
    const {id} = requests[0]
    assert.match(id,/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)
    assert.deepEqual(requests[0],{id,title:'首次保存',document:richDocument('本地草稿')})

    if (scenario === 'after phone insert with subsequent edits') {
      const append = async text => {
        await body.click()
        await page.keyboard.press('Control+End')
        await page.keyboard.insertText(text)
      }
      await append('补充')
      await save.click()
      const reload = page.getByRole('button',{name:'放弃草稿并读取手机版本'})
      await reload.waitFor()
      assert.doesNotMatch(await status.innerText(),/已保存到手机/)
      assert.equal(await body.innerText(),'本地草稿补充')
      assert.ok(await save.isDisabled())
      page.once('dialog',dialog => dialog.dismiss())
      await reload.click()
      await append('继续写')
      await page.clock.runFor(5000)
      assert.equal(await body.innerText(),'本地草稿补充继续写')
      assert.equal(await title.inputValue(),'首次保存')
      assert.ok(await save.isDisabled())
      assert.ok(await reload.isVisible())
      assert.doesNotMatch(await status.innerText(),/已保存到手机/)
      assert.deepEqual(requests,[requests[0],{id,title:'首次保存',document:richDocument('本地草稿补充')}])
      assert.deepEqual([...rows.values()],[{...requests[0],editable:true,revision}])
      return
    }

    if (committed) await save.click()
    else await page.clock.runFor(2500)
    await status.filter({hasText:'已保存到手机'}).waitFor()
    await page.clock.runFor(5000)
    assert.deepEqual(requests,[requests[0],requests[0]])
    assert.deepEqual([...rows.keys()],[id])
    assert.equal(await body.innerText(),'本地草稿')
    assert.ok(await save.isDisabled())
  })
}

test('DN-183: unsupported rich diary stays read-only without writing its text preview back',
  t => checkReadOnlyDiary(t,false))

test('DN-187: reopening the same rich diary after phone media changes blocks stale edits',
  t => checkReadOnlyDiary(t,true))

async function checkReadOnlyDiary(t, reopen) {
  const diaries = ['普通段落','含媒体'].map((preview,i) => ({
    id:'aac26e25-4a1d-4b4c-b256-9b0c347d36e'+i,title:'同名',date:'2026-01-02',preview,
  }))
  const text = '手机提供的文字\n第二行 <原始标记> & 📷'
  const reads = [], writes = []
  let mediaAdded = !reopen
  const page = await workbench(t, {
    diaries,
    async handle(route,req,path) {
      const diary = diaries.find(item => path === '/api/rich/diaries/'+item.id)
      if (!diary || req.method() !== 'GET') return false
      reads.push(diary.id)
      const target = diary.id === diaries[1].id
      const editable = !target || !mediaAdded
      const plain = target ? '添加媒体前的正文' : '普通正文'
      await route.fulfill({json:{id:diary.id,title:diary.title,editable,
        revision:(editable ? (target ? 'c' : 'a') : 'b').repeat(64),
        lastModified:editable ? '2026-01-02T12:00:00Z' : '2026-01-02T12:01:00Z',
        text:editable ? plain : text,document:editable ? richDocument(plain) : null}})
      return true
    },
  })
  page.on('request',req => {
    if (req.method() !== 'GET') writes.push([req.method(),new URL(req.url()).pathname])
  })
  const open = item => page.locator('.note').filter({hasText:item.preview}).click()
  const editor = page.locator('.ProseMirror[contenteditable=true]')
  const title = page.getByLabel('日记标题')
  const save = page.getByRole('button',{name:'保存到手机',exact:true})
  await page.clock.install({time:new Date('2026-01-02T12:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-02T12:00:01Z'))
  if (reopen) {
    await open(diaries[1])
    await editor.filter({hasText:'添加媒体前的正文'}).waitFor()
    await editor.click()
    await page.keyboard.press('Control+End')
    await page.keyboard.insertText('未提交')
    assert.ok(await save.isEnabled())
    page.once('dialog',prompt => prompt.accept())
  }
  await open(diaries[0])
  await editor.filter({hasText:'普通正文'}).waitFor()
  mediaAdded = true
  await open(diaries[1])
  await page.getByRole('heading',{name:'只读保护'}).waitFor()
  const preview = page.locator('.readonly pre')
  assert.equal(await preview.textContent(),text)
  assert.equal(await editor.count(),0)
  assert.equal(await title.isEditable(),false)
  assert.equal(await preview.evaluate(el => el.isContentEditable),false)
  assert.ok(await save.isDisabled())

  await title.click()
  await page.keyboard.type('test')
  await preview.click()
  await page.keyboard.type('test')
  await page.keyboard.press('Control+s')
  await page.clock.runFor(5000)
  assert.equal(await title.inputValue(),'同名')
  assert.equal(await preview.textContent(),text)
  assert.match(await page.locator('.save-state').innerText(),/保持只读/)
  assert.ok(await save.isDisabled())

  await open(diaries[0])
  await editor.filter({hasText:'普通正文'}).waitFor()
  assert.equal(await preview.count(),0)
  assert.ok(await title.isEditable())
  const expected = [diaries[0].id,diaries[1].id,diaries[0].id]
  if (reopen) expected.unshift(diaries[1].id)
  assert.deepEqual(reads,expected)
  assert.deepEqual(writes,[])
}

test('DN-187: cancelling long record discard keeps the original revision and locks navigation', async t => {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', other = topicId.slice(0,-1)+'3'
  const monthKey = '2025-09', next = '2025-10', dayKey = monthKey+'-12'
  const topics = [topicId,other].map(id => ({id,title:'同名主题',months:[monthKey,next],legacyCount:0}))
  const time = Date.parse(dayKey+'T08:00:00Z')
  const original = {topicId,monthKey,dayKey,kind:'entry',deleted:false,blockId:'block-original',
    revisionId:'revision-original',parentRevisionId:null,createdAtMs:time,occurredAtMs:time,
    editedAtMs:time,document:richDocument('原文')}
  const base = '/api/v3/months/', path = base+topicId+'/'+monthKey
  const reads = [], writes = []
  let current = original
  const page = await workbench(t, {
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith(base)) {
        reads.push(url)
        const [id,month] = url.slice(base.length).split('/')
        await route.fulfill({json:{schemaVersion:1,topicId:id,monthKey:month,
          syncState:'local_only',blocks:url === path ? [current] : []}})
      } else if (req.method() === 'POST' && url === path+'/revisions') {
        const payload = req.postDataJSON()
        writes.push(payload)
        current = {...original,...payload,editedAtMs:time+60000}
        await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block:current}})
      } else return false
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  const month = page.getByLabel('选择月份'), sibling = page.locator('.topic-list button').nth(1)
  const row = page.locator('[data-block-id="block-original"]')
  const edit = row.getByRole('button',{name:'编辑记录'})
  const dialog = page.getByRole('dialog',{name:'编辑记录'})
  const body = dialog.locator('.ProseMirror'), date = dialog.getByLabel('事件日期')
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  await button(monthKey).click()
  await edit.click()
  const before = reads.slice()
  await date.fill(monthKey+'-13')
  await body.click()
  await page.keyboard.press('Control+End')
  await page.keyboard.insertText('补充')
  async function closeDraft(discard) {
    let message
    page.once('dialog',prompt => {
      message = prompt.message()
      return discard ? prompt.accept() : prompt.dismiss()
    })
    await dialog.getByRole('button',{name:'关闭'}).click()
    assert.match(message,/放弃当前未保存的草稿/)
  }
  await closeDraft(false)
  assert.ok(await sibling.isDisabled())
  assert.ok(await month.isDisabled())
  assert.ok(await button(next).isDisabled())
  assert.equal(await month.inputValue(),monthKey)
  assert.equal(await date.inputValue(),monthKey+'-13')
  assert.equal(await body.innerText(),'原文补充')
  assert.deepEqual(reads,before)
  assert.deepEqual(writes,[])

  await button('保存到手机').click()
  await row.locator('.rich-preview').filter({hasText:'原文补充'}).waitFor()
  assert.equal(writes.length,1)
  assert.equal(writes[0].blockId,original.blockId)
  assert.equal(writes[0].parentRevisionId,original.revisionId)
  assert.equal(writes[0].dayKey,monthKey+'-13')
  assert.deepEqual(writes[0].document,richDocument('原文补充'))

  await edit.click()
  await date.fill(monthKey+'-14')
  await closeDraft(true)
  await dialog.waitFor({state:'detached'})
  await button(next).click()
  await page.locator('.month-empty').waitFor()
  await sibling.click()
  assert.ok(await sibling.evaluate(el => el.classList.contains('selected')))
  await page.locator('.month-empty').waitFor()
  assert.deepEqual(reads.slice(-2),[base+topicId+'/'+next,base+other+'/'+next])
  assert.equal(writes.length,1)
})

test('DN-187: concurrent first monthly summary keeps the draft until the user reloads the phone summary', async t => {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const path = '/api/v3/months/'+topicId+'/'+monthKey
  const topics = [{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}]
  const time = Date.parse('2025-09-12T08:00:00Z')
  const phone = {topicId,monthKey,kind:'summary',dayKey:null,deleted:false,
    blockId:'phone-summary',revisionId:'phone-revision',parentRevisionId:null,
    createdAtMs:time,occurredAtMs:time,editedAtMs:time,document:richDocument('手机先写的总结')}
  const entry = {...phone,kind:'entry',dayKey:monthKey+'-12',blockId:'entry-original',
    revisionId:'entry-revision',document:richDocument('当月记录')}
  const blocks = [entry], writes = []
  let reads = 0
  const page = await workbench(t, {
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith('/api/v3/months/'+topicId+'/')) {
        if (url === path) reads++
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey:url.split('/').pop(),
          syncState:'local_only',blocks:url === path ? blocks : []}})
      } else if (req.method() === 'POST' && url === path+'/revisions' && blocks.includes(phone)) {
        writes.push(req.postDataJSON())
        await route.fulfill({status:409,json:{error:'summary_already_exists'}})
      } else return false
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  await button(monthKey).click()
  await page.getByText('当月记录',{exact:true}).waitFor()
  await button('添加本月总结').click()
  const dialog = page.getByRole('dialog',{name:'编辑本月总结'})
  const body = dialog.locator('.ProseMirror')
  await body.click()
  await page.keyboard.insertText('电脑总结草稿')
  blocks.push(phone)
  await page.clock.install()
  await button('保存到手机').click()
  await dialog.getByRole('status').filter({hasText:'本月已有总结'}).waitFor()
  await page.clock.fastForward(5000)
  assert.equal(writes.length,1)
  assert.equal(writes[0].kind,'summary')
  assert.equal(writes[0].dayKey,null)
  assert.equal(writes[0].parentRevisionId,null)
  assert.notEqual(writes[0].blockId,phone.blockId)
  assert.deepEqual(writes[0].document,richDocument('电脑总结草稿'))
  for (const discard of [false,true]) {
    assert.equal(await body.innerText(),'电脑总结草稿')
    assert.equal(await button('保存到手机').count(),0)
    assert.equal(reads,1)
    assert.equal(writes.length,1)
    page.once('dialog',prompt => discard ? prompt.accept() : prompt.dismiss())
    await button('重新读取手机版本').click()
  }
  await dialog.waitFor({state:'detached'})
  await page.locator('.month-summary summary').click()
  assert.equal(await page.locator('.month-summary .rich-preview').innerText(),'手机先写的总结')
  assert.equal(await button('添加本月总结').count(),0)
  assert.equal(await page.getByLabel('选择月份').inputValue(),monthKey)
  await button('编辑总结').click()
  assert.equal(await body.innerText(),'手机先写的总结')
  assert.equal(reads,2)
  assert.equal(writes.length,1)
})

test('DN-187: retrying a committed monthly summary after a lost ACK reuses the original operation', async t => {
  const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2', monthKey = '2025-09'
  const topics = [{id:topicId,title:'合成主题',months:[monthKey],legacyCount:0}]
  const path = '/api/v3/months/'+topicId+'/'+monthKey
  const writes = [], operations = new Map()
  let release
  const retryAck = new Promise(resolve => { release = resolve })
  const page = await workbench(t, {
    topics,
    async handle(route,req,url) {
      if (req.method() === 'GET' && url.startsWith('/api/v3/months/'+topicId+'/')) {
        await route.fulfill({json:{schemaVersion:1,topicId,monthKey:url.split('/').pop(),
          syncState:'local_only',blocks:url === path ? [...operations.values()] : []}})
      } else if (req.method() === 'POST' && url === path+'/revisions') {
        const payload = req.postDataJSON()
        writes.push(payload)
        const {operationId,...revision} = payload
        if (!operations.size) {
          // Commit before losing the response. Only the identical operation can replay it.
          operations.set(operationId,{...revision,topicId,monthKey,
            createdAtMs:payload.occurredAtMs,editedAtMs:payload.occurredAtMs})
          await route.abort('connectionreset')
        } else if (operations.has(operationId) && !require('node:util').isDeepStrictEqual(payload,writes[0])) {
          await route.fulfill({status:409,json:{error:'operation_id_collision'}})
        } else if (!operations.has(operationId)) {
          await route.fulfill({status:409,json:{error:'summary_already_exists'}})
        } else {
          await retryAck
          await route.fulfill({json:{state:'saved_on_phone',syncState:'local_only',block:operations.get(operationId)}})
        }
      } else return false
      return true
    },
  })
  const button = name => page.getByRole('button',{name,exact:true})
  await button('长期记录').click()
  await page.locator('.month-empty').waitFor()
  await button(monthKey).click()
  await button('添加本月总结').click()
  const dialog = page.getByRole('dialog',{name:'编辑本月总结'})
  const body = dialog.locator('.ProseMirror'), text = '合成九月总结'
  await body.click()
  await page.keyboard.insertText(text)
  await page.clock.install()
  await button('保存到手机').click()
  await dialog.getByRole('alert').filter({hasText:'保存结果尚未确认'}).waitFor()
  await page.clock.fastForward(5000)
  assert.equal(writes.length,1)
  const [first] = writes
  assert.ok(first.operationId && first.blockId && first.revisionId)
  assert.equal(first.kind,'summary')
  assert.equal(first.dayKey,null)
  assert.equal(first.parentRevisionId,null)
  assert.equal(first.deleted,false)
  assert.deepEqual(first.document,richDocument(text))
  assert.equal(await body.innerText(),text)
  assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)

  const retry = page.waitForRequest(req => req.method() === 'POST')
  await button('验证授权并重试保存').click()
  assert.deepEqual((await retry).postDataJSON(),first)
  assert.equal(await page.getByText('已保存到手机',{exact:true}).count(),0)
  release()
  await dialog.waitFor({state:'detached'})
  await page.locator('.month-summary summary').click()
  await page.getByText('已保存到手机',{exact:true}).waitFor()
  assert.deepEqual(await page.locator('.month-summary .rich-preview').allInnerTexts(),[text])
  assert.equal(await page.getByLabel('选择月份').inputValue(),monthKey)
  await button('编辑总结').click()
  assert.equal(await body.innerText(),text)
  assert.deepEqual(writes,[first,first])
  assert.equal(operations.size,1)
})

// Проверяет только общедоступное демо. Учетные данные совпадают с README.
const { chromium, request } = require('playwright-core')
const assert = require('node:assert/strict')
const origin = new URL(process.argv[2] || 'https://potok.46-17-250-57.sslip.io').origin
assert(origin.startsWith('https://'))
const httpCredentials = { username: 'demo', password: 'potok-demo', origin }
const cleanPath = u => new URL(u).pathname.replace(/[a-f0-9]{32}/gi, '[share]')

async function test() {
  const anon = await request.newContext()
  for (const url of ['/', '/monitoring', '/api/board']) {
    assert.equal((await anon.get(origin + url, { maxRedirects: 0 })).status(), 401, url)
  }
  await anon.dispose()
  const browser = await chromium.launch({executablePath: process.env.CHROME_PATH, args: ["--no-proxy-server"]})
  try {
    const page = await browser.newPage({httpCredentials, viewport: {width: 1490, height: 1100}, locale: 'ru-RU'})
    page.on('requestfailed',r=>console.log('Request failed:',cleanPath(r.url()),r.failure()?.errorText))
    const api = page.request
    const response = await api.get(origin + '/api/board')
    assert(response.ok())
    const board = await response.json()
    assert(board.demo && board.tasks.length === 12)
    if (process.env.EXPECT_VERSION) assert.equal(board.version, process.env.EXPECT_VERSION)
    console.log('HTTPS, Basic Auth, demo:', board.version)
    for (const route of ['/api/tasks','/admin','/metrics','/login','/api/ds/query','/api/health','/api/dashboards/uid/potok']) {
      assert.equal((await api.get(origin + route)).status(), 404, route)
    }
    assert.equal((await api.post(origin + '/api/tasks', { data: {} })).status(), 404)
    assert.equal((await api.patch(origin + '/api/board', { data: {} })).status(), 404)
    const panels = new Set()
    const errors = []
    page.on('response', r => {
      const match = new URL(r.url()).pathname.match(/\/panels\/(\d+)\/query/)
      if (match && r.ok()) panels.add(match[1])
      if (r.status() >= 400 && r.status() !== 401) errors.push([cleanPath(r.url()),r.status()])
    })
    await page.goto(origin + '/', { waitUntil: 'domcontentloaded', timeout: 35000 })
    await page.locator('#demo').waitFor({timeout:12000})
    assert.equal(await page.locator('.card').count(),12)
    await page.getByRole('button',{name:'Новая задача',exact:true}).click()
    await page.fill('input[name=title]','Проверка деморежима')
    await page.locator('dialog [type=submit]').click()
    await page.locator('dialog').waitFor({state:'hidden'})
    assert.equal(await page.locator('.card').count(),13)
    await page.reload({waitUntil:"domcontentloaded"})
    await page.getByText('Проверка деморежима',{exact:true}).waitFor()
    assert.equal((await (await api.get(origin+'/api/board')).json()).tasks.length,12)
    console.log('Public demo isolated, mutation API and admin routes blocked')
    const graf = await browser.newPage({httpCredentials, viewport:{width:1600,height:1130},locale:'ru-RU'})
    graf.on('response',r=>{
      const match = new URL(r.url()).pathname.match(/\/panels\/(\d+)\/query/)
      if(match && r.ok()) panels.add(match[1])
      if(r.status()>=400 && r.status()!==401) errors.push([cleanPath(r.url()),r.status()])
    })
    try {
      await graf.goto(origin+'/monitoring',{waitUntil:'domcontentloaded',timeout:45000})
      await graf.getByText('Готовые узлы',{exact:true}).first().waitFor({timeout:35000})
      await graf.getByText('potok-worker',{exact:true}).first().waitFor({timeout:20000})
      await graf.waitForFunction(()=>document.body.innerText.includes('potok-control'),null,{timeout:15000})
      for(let i=0; i<20 && panels.size<10; i++) await graf.waitForTimeout(500)
      console.log('Grafana, panels with successful queries:',panels.size)
      assert.equal(panels.size,10)
      if(process.env.POTOK_SCREENSHOTS==='1') {
        await graf.waitForTimeout(2000)
        await graf.screenshot({path:'docs/screenshots/cloud-grafana.png'})
      }
    } finally {
      console.log('Guest view:', (await graf.locator('body').innerText()).slice(0,350))
      console.log('HTTP errors:',errors.slice(0,15))
    }
  } finally {await browser.close()}
}
test().catch(error=>{console.error(error.message.replace(/[a-f0-9]{32}/gi,'[share]').slice(0,650));process.exitCode=1})

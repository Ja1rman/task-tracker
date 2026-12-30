// Изолированный тест. Собственный процесс, временный файл данных, только loopback.
const {chromium} = require('playwright-core')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const net = require('node:net')
const {spawn} = require('node:child_process')
const {once} = require('node:events')
const {setTimeout: delay} = require('node:timers/promises')

const root = path.resolve(__dirname, '..')
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'potok-ui-'))
const errors = []

async function test(browser, url) {
  const page = await browser.newPage({viewport: {width: 1440, height: 1150}, locale: 'ru-RU'})
  page.setDefaultTimeout(4000)
  page.on('pageerror', error => errors.push(error.message))
  await page.route('**/*', route => {
    if (new URL(route.request().url()).origin === url) return route.continue()
    errors.push(route.request().url())
    return route.abort()
  })
  const screen = async name => {
    if (process.env.POTOK_SCREENSHOTS !== '1') return
    await page.evaluate(() => document.fonts.ready)
    await page.screenshot({path: path.join(root, 'docs/screenshots/', name + '.png'), animations: 'disabled'})
  }
  const task = name => page.getByRole('button', {name, exact: true})
  const submit = async () => {
    await page.locator('dialog [type=submit]').click()
    await page.locator('dialog').waitFor({state: 'hidden'})
  }
  await page.goto(url)
  await page.locator('.card').first().waitFor()
  assert.equal(await page.locator('.card').count(), 12)
  await screen('board')
  for (const width of [320, 390, 600, 768, 970, 1280]) {
    await page.setViewportSize({width, height: 844})
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'overflow ' + width)
    if (width === 390) await screen('mobile')
  }
  await page.setViewportSize({width: 1360, height: 900})
  await task('Новая задача').click()
  const title = 'Проверить страницу маршрута'
  await page.fill('input[name=title]', title)
  await page.fill('textarea', 'Проверить фильтры, фотографии и форму бронирования на телефоне.')
  await page.selectOption('select[name=assignee]', 'anna')
  await page.selectOption('select[name=status]', 'doing')
  await page.fill('[name=due]', '2026-12-19')
  await page.locator('#modal-heading').click()
  await screen('editor')
  await submit()
  await page.reload()
  await task(title).waitFor()
  assert.equal(await page.locator('.doing .card').count(), 4)
  await page.locator('.doing .card').first().dragTo(page.locator('.column.review .column-header'))
  await page.locator('.review .card').first().getByText(title).waitFor()
  await task('Действия с задачей ' + title).click()
  await page.locator('#menu [data-status=done]').click()
  await page.locator('.done .card').first().getByText(title).waitFor()
  await task(title).click()
  const changed = 'Согласовать макет страницы маршрута'
  await page.fill('input[name=title]', changed)
  await submit()
  await task(changed).waitFor()
  await page.keyboard.press('/')
  await page.keyboard.type('zzz')
  await page.getByText('Задач не найдено').waitFor()
  await page.keyboard.press('Escape')
  await page.fill('#query', 'согласовать макет')
  assert.equal(await page.locator('.card').count(), 1)
  await page.fill('#query', '')
  await task('Фильтры').click()
  await page.selectOption('select[name=assignee]', 'anna')
  await submit()
  await page.getByRole('link', {name: 'Список'}).click()
  await page.locator('.row').first().waitFor()
  assert.equal(await page.locator('.row').count(), 4)
  await page.locator('#toast').waitFor({state: 'hidden'})
  await screen('list')
  await task(changed).click()
  await task('Удалить задачу').click()
  await submit()
  await page.getByRole('link', {name: 'Команда', exact: true}).click()
  await page.locator('[data-person="max"]').click()
  await page.locator('.chip').getByText('Максим Волков').waitFor()
  assert.equal(await page.locator('.card').count(), 3)
  await page.locator('.chip').click()
  await task('Переименовать проект').click()
  await page.fill('[name=title]', 'Проект <тест>')
  await submit()
  await page.reload()
  await page.getByRole('heading', {name:'Проект <тест>'}).waitFor()
  assert.equal(await page.locator('.card').count(), 12)
  await task('Переименовать проект').click()
  await page.fill('[name=title]', 'Запуск сайта')
  await submit()
  await page.getByRole('link', {name: 'Статистика', exact: true}).click()
  await page.locator('.stats').waitFor()
  assert.equal(await page.locator('meter').count(), 12)
  await page.setViewportSize({width: 1360, height: 1080})
  const anna = page.locator('.workload [data-person="anna"]')
  assert.equal(await anna.locator('.load-count').textContent(), 'Открыто 2 из 3')
  await page.locator('#toast').waitFor({state: 'hidden'})
  await screen('stats')
  await page.setViewportSize({width: 390, height: 844})
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  await anna.click()
  await page.locator('.chip').getByText('Анна Орлова').waitFor()
  assert.equal(await page.locator('.card').count(), 3)
  await page.locator('.chip').click()
  await page.locator('.more').first().click()
  await page.locator('#menu [data-action=copy]').click()
  await submit()
  assert.equal(await page.locator('.card').count(), 13)
  assert.deepEqual(errors, [])
  console.log('UI OK · 6 ширин экрана, CRUD, копия, перенос, поиск, фильтры, список, команда, статистика, сохранение')
}

async function main() {
  const probe = net.createServer()
  probe.listen(0, '127.0.0.1')
  await once(probe, 'listening')
  const port = String(probe.address().port)
  await new Promise(resolve => probe.close(resolve))
  const url = 'http://127.0.0.1:' + port
  const server = spawn(path.join(root, '.local/potok-ui'), {
    cwd: path.join(root, 'backend'),
    env: {HOST: '127.0.0.1', PORT: port, APP_VERSION: fs.readFileSync(path.join(root, 'VERSION'), 'utf8').trim(), DATA_FILE: path.join(temp, 'board.json')},
    stdio: 'inherit',
  })
  const exit = once(server, 'exit')
  let browser
  try {
    browser = await chromium.launch({executablePath: process.env.CHROME_PATH})
    for (let attempt = 0; attempt < 30; attempt++) {
      if (server.exitCode !== null) throw new Error('Ошибка запуска API')
      if (await fetch(url + '/readyz').then(r => r.ok, () => false)) break
      await delay(100)
    }
    await test(browser, url)
  } finally {
    server.kill()
    await browser?.close()
    await exit
  }
}

main().catch(error => {
  console.error(error)
  process.exitCode = 1
}).finally(() => fs.rmSync(temp, {recursive: true, force: true}))

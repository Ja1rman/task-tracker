import { icon } from './icons.js'

const $ = selector => document.querySelector(selector)
const $$ = selector => document.querySelectorAll(selector)
const statuses = { todo: 'К выполнению', doing: 'В работе', review: 'На проверке', done: 'Готово' }
const priorities = { high: 'Высокий', medium: 'Средний', low: 'Низкий' }
const labels = { 'Дизайн': 'design', 'Разработка': 'dev', 'Контент': 'text', 'Маркетинг': 'market', 'Аналитика': 'data' }
const people = { anna: 'Анна Орлова', max: 'Максим Волков', lena: 'Елена Ким', artem: 'Артём Соколов', sofia: 'София Миронова' }
const assignees = { ...people, '': 'Без исполнителя' }
const filters = { assignee: '*', label: '*', priority: '*' }
const filterNames = { assignee: assignees, label: Object.fromEntries(Object.keys(labels).map(key => [key, key])), priority: priorities }
const query = $('#query')
const modal = $('#modal')
const menu = $('#menu')
const view = $('#view')
const escape = text => String(text).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;')
let board, dragging, timer
const route = () => ['#list', '#team', '#stats'].includes(location.hash) ? location.hash.slice(1) : 'board'
const activeFilters = () => Object.keys(filters).filter(key => filters[key] !== '*')
const progress = tasks => {
  const count = tasks.filter(task => task.status === 'done').length
  return { count, percent: tasks.length ? Math.round(count / tasks.length * 100) : 0 }
}

async function request(path, method = 'GET', body) {
  if (board?.demo === true && method !== 'GET') return demoRequest(path, method, body)
  return httpRequest(path, method, body)
}

async function httpRequest(path, method, body) {
  const response = await fetch('/api/' + path, {
    method, cache: 'no-store', signal: AbortSignal.timeout(10000),
    headers: body && { 'Content-Type': 'application/json' },
    body: body && JSON.stringify(body),
  })
  if (response.status === 204) return
  const result = await response.json().catch(() => null)
  if (!response.ok || !result) throw new Error(result?.error || 'Не удалось получить ответ от приложения')
  if (path === 'board' && method === 'GET' && (result.demo === true || response.headers.get('X-Potok-Demo') === '1')) {
    return openDemo(result)
  }
  return result
}

// Режим и версия приходят с сервера. В браузере хранится только содержимое копии.
const demoKey = 'potok.demo.v1'
let demoSeed, demoStorage, demoSaved

function demoTitle(value, limit) {
  const text = typeof value === 'string' ? value.trim() : ''
  if (!text || [...text].length > limit || /[\r\n\0]/.test(text)) {
    throw new Error('Введите название от 1 до ' + limit + ' символов в одну строку')
  }
  return text
}

function demoTask({ id, title, description, status, label, priority, assignee, due }) {
  const allowed = (options, value) => typeof value === 'string' && Object.hasOwn(options, value)
  if (!Number.isSafeInteger(id) || id < 1 || !allowed(statuses, status) || !allowed(labels, label) ||
      !allowed(priorities, priority) || !allowed(assignees, assignee)) {
    throw new Error('Проверьте поля задачи')
  }
  if (typeof description !== 'string' || description.includes('\0') || [...description].length > 4000) {
    throw new Error('Описание задачи должно содержать до 4000 символов')
  }
  if (due !== '' && (typeof due !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(due) || due.startsWith('0000') ||
      !Number.isFinite(Date.parse(due)) || new Date(due).toISOString().slice(0, 10) !== due)) {
    throw new Error('Укажите корректную дату')
  }
  return { id, title: demoTitle(title, 160), description: description.trim(), status, label, priority, assignee, due }
}

function demoSnapshot(data) {
  if (!Array.isArray(data?.tasks)) throw new Error('Неверный формат доски')
  const tasks = data.tasks.map(demoTask)
  const ids = new Set(tasks.map(task => task.id))
  const firstFree = tasks.reduce((next, task) => Math.max(next, task.id + 1), 1)
  const nextId = data.nextId ?? firstFree
  if (ids.size !== tasks.length || !Number.isSafeInteger(nextId) || nextId < firstFree) {
    throw new Error('Некорректная нумерация задач')
  }
  return { title: demoTitle(data.title, 80), tasks, nextId }
}

function openDemo(remote) {
  demoSeed = { ...demoSnapshot(remote), demo: true, version: remote.version }
  try {
    demoStorage = window.localStorage
    demoSaved = demoStorage.getItem(demoKey)
  } catch {
    demoStorage = null
    notify('Хранилище браузера недоступно. Изменения сохранятся только до перезагрузки')
  }
  if (demoStorage && demoSaved !== null) {
    try {
      return { ...demoSeed, ...demoSnapshot(JSON.parse(demoSaved)) }
    } catch {
      notify('Не удалось прочитать локальную копию. Открыта исходная доска')
    }
  }
  return structuredClone(demoSeed)
}

function saveDemo(snapshot) {
  if (!demoStorage) return
  const saved = snapshot ? JSON.stringify(snapshot) : null
  const write = () => {
    // Устаревшая вкладка не должна затирать более свежие изменения или повторно выдавать ID.
    if (demoStorage.getItem(demoKey) !== demoSaved) {
      throw new Error('Копия изменилась в другой вкладке. Обновите страницу')
    }
    try {
      if (saved === null) demoStorage.removeItem(demoKey)
      else demoStorage.setItem(demoKey, saved)
    } catch {
      throw new Error('Браузер не смог сохранить копию. Проверьте доступное место')
    }
    demoSaved = saved
  }
  return navigator.locks ? navigator.locks.request(demoKey, write) : write()
}

async function demoRequest(path, method, body) {
  const next = { title: board.title, tasks: [...board.tasks], nextId: board.nextId }
  let result
  if (path === 'board' && method === 'PATCH') {
    next.title = demoTitle(body.title, 80)
    result = { title: next.title }
  } else if (path === 'tasks' && method === 'POST') {
    if (!Number.isSafeInteger(next.nextId + 1)) throw new Error('Не удалось присвоить номер задачи')
    result = demoTask({ ...body, id: next.nextId++ })
    next.tasks.unshift(result)
  } else {
    const index = next.tasks.findIndex(task => 'tasks/' + task.id === path)
    if (index < 0) throw new Error('Задача не найдена')
    if (method === 'PUT') {
      result = demoTask({ ...body, id: next.tasks[index].id })
      next.tasks[index] = result
    } else if (method === 'DELETE') {
      next.tasks.splice(index, 1)
    } else {
      throw new Error('Действие недоступно в деморежиме')
    }
  }
  await saveDemo(next)
  board.nextId = next.nextId
  return result
}

function notify(message) {
  clearTimeout(timer)
  $('#toast').textContent = message
  $('#toast').hidden = false
  timer = setTimeout(() => { $('#toast').hidden = true }, 3000)
}

function explain(error) {
  if (error.name === 'TimeoutError') return 'Время ожидания истекло. Обновите страницу.'
  return error instanceof TypeError ? 'Нет связи с приложением. Проверьте подключение.' : error.message
}

function avatar(id) {
  const name = assignees[id]
  return id ? `<img class="avatar" width="30" height="30" src="/assets/${id}.svg" alt="${name}" title="${name}">`
    : `<span class="avatar empty" title="${name}">${icon('person', 16)}</span>`
}

function dueDate(task) {
  if (!task.due) return ''
  const date = new Date(task.due + 'T00:00:00')
  const expired = task.status !== 'done' && date < new Date().setHours(0, 0, 0, 0)
  const text = date.toLocaleDateString('ru-RU', { day: 'numeric', month: 'short' }).replace('.', '')
  return `<time datetime="${task.due}" class="${expired ? 'expired' : ''}" title="${expired ? 'Просрочено · ' : ''}${date.toLocaleDateString('ru-RU')}">${icon('calendar', 15)}${text}</time>`
}

function card(task, list = false) {
  const { id, title, label, priority, assignee, status } = task
  return `<article class="${list ? 'row' : 'card'}" draggable="${!list}" data-id="${id}">
    <span class="tag ${labels[label]}">${label}</span>
    <button class="more icon-btn" aria-label="Действия с задачей ${escape(title)}" aria-haspopup="menu" data-action="menu">${icon('more')}</button>
    <button class="task-title" data-action="edit">${escape(title)}</button>
    ${list ? `<button class="state ${status}" data-action="menu">${icon(status)} ${statuses[status]}</button>` : ''}
    <div class="meta">
      <span class="priority ${priority}" title="Приоритет · ${priorities[priority]}" aria-label="Приоритет · ${priorities[priority]}">${icon('priority', 16)}</span>
      ${dueDate(task)}${avatar(assignee)}
    </div>
  </article>`
}

function column(status, tasks) {
  const name = statuses[status]
  const items = tasks.filter(task => task.status === status)
  return `<section class="column ${status}" data-column="${status}">
    <div class="column-header">
      <h2>${icon(status, 19)}${name}</h2><span class="count">${items.length}</span>
      <button class="icon-btn" data-action="new" title="Добавить в «${name}»" aria-label="Добавить в «${name}»">${icon('plus', 20)}</button>
    </div>
    ${items.map(task => card(task)).join('')}
    <button class="add" data-action="new">${icon('plus', 17)}Добавить задачу</button>
  </section>`
}

function workload() {
  const rows = Object.entries(assignees).map(([id, name]) => {
    const tasks = board.tasks.filter(task => task.assignee === id)
    if (!tasks.length && !id) return ''
    const count = status => tasks.filter(task => task.status === status).length
    const active = tasks.length - count('done')
    return `<button class="load-row" data-action="by-person" data-person="${id}">
      <span class="load-name">${avatar(id)}${name}</span>
      <span class="load-track">${Object.entries(statuses).map(([key, text]) =>
        `<span class="${key}" title="${text} · ${count(key)}"
          style="flex-grow:${count(key)}"></span>`).join('')}</span>
      <span class="load-count">Открыто <strong>${active}</strong> из ${tasks.length}</span>
      ${icon('arrow', 16)}
    </button>`
  })
  return `<section class="workload">
    <div class="load-heading"><h2>Нагрузка команды</h2>
      <div class="legend">${Object.entries(statuses).map(([key, text]) =>
        `<span class="${key}">${text}</span>`).join('')}</div>
    </div>
    ${rows.join('')}
  </section>`
}

function renderViews(mode) {
  $('#workspace').hidden = !['board', 'list'].includes(mode)
  view.className = mode
  if (mode === 'team') {
    view.innerHTML = `<h2>Команда проекта</h2>${Object.entries(assignees).map(([id, name]) => {
      const tasks = board.tasks.filter(task => task.assignee === id)
      if (!id && !tasks.length) return ''
      return `<button class="person" data-action="by-person" data-person="${id}">
        ${avatar(id)}<span><strong>${name}</strong>Завершено ${progress(tasks).count} из ${tasks.length}</span>${icon('arrow')}</button>`
    }).join('')}`
    return
  }
  if (mode === 'stats') {
    const groups = [
      ['Статусы задач', statuses, 'status'],
      ['Задачи по направлениям', filterNames.label, 'label'],
      ['Приоритеты', priorities, 'priority'],
    ]
    view.innerHTML = groups.map(([title, values, field]) =>
      `<section><h2>${title}</h2>${Object.entries(values).map(([key, text]) => {
        const amount = board.tasks.filter(task => task[field] === key).length
        return `<div class="bar ${labels[key] || key}"><span>${text}</span> <b>${amount}</b>
          <meter min="0" max="${board.tasks.length || 1}" value="${amount}"></meter></div>`
      }).join('')}</section>`).join('') + workload()
    return
  }

  const search = query.value.trim().toLowerCase()
  const keys = activeFilters()
  const tasks = board.tasks.filter(task => keys.every(key => task[key] === filters[key]) &&
    [task.title, task.description, task.label, assignees[task.assignee]].join(' ').toLowerCase().includes(search))
  $$('.switch a').forEach(link => link.classList.toggle('selected', link.hash === '#' + mode))
  $('.filter b').hidden = !keys.length
  $('.filter b').textContent = keys.length
  $('#active-filters').innerHTML = keys.map(key => `<button class="chip" data-action="remove-filter" data-key="${key}">${filterNames[key][filters[key]]}${icon('close', 14)}</button>`).join('')
  if (!tasks.length && (search || keys.length)) {
    view.innerHTML = '<div class="empty-view"><h2>Задач не найдено</h2><button class="btn" data-action="clear">Сбросить фильтры и поиск</button></div>'
  } else if (mode === 'list') {
    view.innerHTML = tasks.map(task => card(task, true)).join('') || '<button class="add" data-action="new">Добавить первую задачу</button>'
  } else {
    view.innerHTML = Object.keys(statuses).map(status => column(status, tasks)).join('')
  }
}

function render() {
  if (!board) return
  const mode = route()
  const section = ['list', 'board'].includes(mode) ? 'tasks' : mode
  const { count, percent } = progress(board.tasks)
  $('#project-name').textContent = board.title
  $('#complete').style.width = percent + '%'
  $('#done').textContent = `Готово ${count} из ${board.tasks.length}`
  $$('nav a').forEach(link => link.classList.toggle('active', link.dataset.section === section))
  document.title = `${board.title} · ${$('nav .active').textContent} · Поток`
  renderViews(mode)
}

function options(values, value, all = false) {
  return Object.entries(all ? { '*': 'Все', ...values } : values)
    .map(([key, name]) => `<option value="${key}" ${key === value ? 'selected' : ''}>${name}</option>`).join('')
}

function showForm(title, content, submitLabel, onSubmit, extra = '') {
  modal.innerHTML = `<form>
    <div class="modal-heading"><h2 id="modal-heading">${title}</h2>
      <button type="button" class="icon-btn" aria-label="Закрыть" data-action="close">${icon('close', 21)}</button>
    </div>
    ${content}
    <p role="alert" hidden></p>
    <div class="actions">${extra}
      ${onSubmit ? '<button type="button" class="btn" data-action="close">Отмена</button>' : ''}
      <button class="btn primary" type="submit">${submitLabel}</button>
    </div></form>`
  const form = $('form')
  form.onsubmit = async event => {
    event.preventDefault()
    if (form.inert) return
    const values = Object.fromEntries(new FormData(form))
    form.inert = true
    try {
      if (onSubmit) await onSubmit(values)
      modal.close()
      render()
    } catch (error) {
      const message = $('form [role="alert"]')
      message.textContent = explain(error)
      message.hidden = false
    } finally {
      form.inert = false
    }
  }
  if (!modal.open) modal.showModal()
  $('form [autofocus]')?.focus()
}

function showTask(task = {}, duplicate = false) {
  const edit = Boolean(task.id && !duplicate)
  showForm(edit ? 'Редактировать задачу' : 'Новая задача', `
    <label>Название<input name="title" value="${escape(task.title || '')}" maxlength="160" placeholder="Что нужно сделать?" required autofocus></label>
    <label>Описание<textarea name="description" rows="3" maxlength="4000" placeholder="Дополнительные детали">${escape(task.description || '')}</textarea></label>
    <div class="fields">
      <label>Статус<select name="status">${options(statuses, task.status)}</select></label>
      <label>Категория<select name="label">${options(filterNames.label, task.label)}</select></label>
      <label>Приоритет<select name="priority">${options(priorities, task.priority || 'medium')}</select></label>
      <label>Срок<input type="date" name="due" value="${task.due || ''}" min="0001-01-01" max="9999-12-31"></label>
    </div>
    <label>Исполнитель<select name="assignee">${options(assignees, task.assignee || '')}</select></label>`,
    edit ? 'Сохранить' : 'Создать задачу', async values => {
      if (edit) await update(task, values)
      else {
        const created = await request('tasks', 'POST', values)
        board.tasks.unshift(created)
        clearFilters()
        notify('Задача создана')
      }
    },
    edit ? `<button class="icon-btn danger" type="button" title="Удалить задачу" aria-label="Удалить задачу" data-action="delete" data-id="${task.id}">${icon('delete')}</button>` : '')
}

async function update(task, values) {
  const saved = await request('tasks/' + task.id, 'PUT', { ...task, ...values })
  Object.assign(task, saved)
  notify('Изменения сохранены')
}

async function move(task, status) {
  if (!task || task.status === status) return
  try {
    await update(task, { status })
    render()
  } catch (error) {
    notify(explain(error))
  }
}

function clearFilters() {
  query.value = ''
  for (const key of Object.keys(filters)) filters[key] = '*'
}

function showMenu(trigger, task) {
  menu.dataset.id = task.id
  menu.innerHTML = `<button data-action="edit">${icon('pencil', 16)}Изменить</button>
    <button data-action="copy">${icon('copy', 16)}Дублировать</button>
    <small>Переместить в</small>${Object.keys(statuses).filter(key => key !== task.status)
      .map(key => `<button data-action="move" class="state ${key}" data-status="${key}">${icon(key, 17)}${statuses[key]}</button>`).join('')}
    <button class="danger" data-action="delete">${icon('delete', 16)}Удалить</button>`
  menu.showPopover()
  const box = trigger.getBoundingClientRect()
  menu.style.left = Math.max(8, Math.min(box.right, innerWidth - 8) - menu.offsetWidth) + 'px'
  menu.style.top = (box.bottom + menu.offsetHeight > innerHeight - 8
    ? Math.max(8, box.top - menu.offsetHeight - 4) : box.bottom + 4) + 'px'
  $('#menu button').focus({ preventScroll: true })
}

function handleAction(button) {
  const task = board?.tasks.find(t => t.id === Number(button.closest('[data-id]')?.dataset.id))
  const { action, key, status, person } = button.dataset
  if (menu.matches(':popover-open')) menu.hidePopover()
  switch (action) {
    case 'reset-demo':
      if (board?.demo !== true) break
      showForm('Сбросить локальную копию?', '<p>Ваши изменения в этом браузере удалятся. На доске снова появятся исходные задачи.</p>', 'Сбросить', async () => {
        await saveDemo(null)
        board = structuredClone(demoSeed)
        clearFilters()
        location.hash = 'board'
        notify('Демо-доска восстановлена')
      })
      $('form .primary').classList.add('delete')
      $('form [data-action="close"].btn').focus()
      break
    case 'help':
      showForm('Работа с доской', `<p>Откройте задачу, чтобы изменить её описание, статус, срок или исполнителя. Перетащите карточку в другую колонку или выберите новый статус в меню «…».</p>
        <p>В разделе «Команда» выберите участника, чтобы увидеть его задачи. Поиск учитывает название, описание, категорию и имя исполнителя.</p>
        <div class="key"><kbd>/</kbd>Поиск задач</div><div class="key"><kbd>N</kbd>Новая задача</div><div class="key"><kbd>Esc</kbd>Закрыть окно или очистить поиск</div>
        <small>Поток · Версия ${escape(board?.version || '—')}</small>`, 'Понятно')
      break
    case 'rename':
      showForm('Название проекта', `<label>Название<input name="title" maxlength="80" required autofocus value="${escape(board.title)}"></label>`,
        'Сохранить', async values => {
          board.title = (await request('board', 'PATCH', values)).title
          notify('Название обновлено')
        })
      break
    case 'new':
      showTask({ status: button.closest('[data-column]')?.dataset.column || 'todo' })
      break
    case 'menu': showMenu(button, task); break
    case 'edit': showTask(task); break
    case 'copy': showTask(task, true); break
    case 'delete':
      showForm('Удалить задачу?', `<p>«${escape(task.title)}» будет удалена без возможности восстановления.</p>`, 'Удалить', async () => {
        await request('tasks/' + task.id, 'DELETE')
        board.tasks = board.tasks.filter(item => item.id !== task.id)
        notify('Задача удалена')
      })
      $('form .primary').classList.add('delete')
      $('form [data-action="close"].btn').focus()
      break
    case 'move': move(task, status); break
    case 'by-person':
      clearFilters()
      filters.assignee = person
      location.hash = 'board'
      break
    case 'filters':
      showForm('Фильтры', `<label>Исполнитель<select name="assignee">${options(assignees, filters.assignee, true)}</select></label>
        <label>Категория<select name="label">${options(filterNames.label, filters.label, true)}</select></label>
        <label>Приоритет<select name="priority">${options(priorities, filters.priority, true)}</select></label>`,
        'Применить', values => Object.assign(filters, values),
        '<button type="button" class="reset" data-action="reset">Сбросить</button>')
      break
    case 'reset':
      for (const select of $$('form select')) select.value = '*'
      $('form').requestSubmit()
      break
    case 'remove-filter': filters[key] = '*'; render(); break
    case 'clear': clearFilters(); render(); break
    case 'retry': loadBoard(); break
    case 'close': modal.close(); break
  }
}

document.addEventListener('click', event => {
  const button = event.target.closest('[data-action]')
  if (button) handleAction(button)
  else if (event.target === modal && !$('form').inert) modal.close()
  else if (event.target.closest('.card, .row')) {
    showTask(board.tasks.find(t => t.id === Number(event.target.closest('[data-id]').dataset.id)))
  }
})
modal.addEventListener('cancel', event => {
  if ($('form').inert) event.preventDefault()
})
query.addEventListener('input', () => {
  if (!['list', 'board'].includes(route())) location.hash = 'board'
  else render()
})
document.addEventListener('keydown', event => {
  if (!board || event.altKey || event.metaKey || event.ctrlKey || modal.open || menu.matches(':popover-open')) return
  if (event.target === query) {
    if (event.key === 'Escape') {
      query.value = ''
      query.blur()
      render()
    }
    return
  }
  if (event.key === '/') {
    event.preventDefault()
    query.select()
  } else if (event.code === 'KeyN') {
    event.preventDefault()
    if (!['list', 'board'].includes(route())) location.hash = 'board'
    showTask()
  }
})
window.addEventListener('hashchange', () => {
  if (menu.matches(':popover-open')) menu.hidePopover()
  render()
})

function clearDrag() {
  dragging = null
  $$('.dragging, .target').forEach(el => el.classList.remove('dragging', 'target'))
}
view.addEventListener('dragstart', event => {
  const source = event.target.closest('.card')
  if (!source) return event.preventDefault()
  dragging = board.tasks.find(t => t.id === Number(source.dataset.id))
  event.dataTransfer.setData('text/plain', String(dragging.id))
  event.dataTransfer.effectAllowed = 'move'
  source.classList.add('dragging')
})
view.addEventListener('dragover', event => {
  const target = event.target.closest('.column')
  if (!dragging || !target) return
  event.preventDefault()
  $$('.column').forEach(col => col.classList.toggle('target', target === col && dragging.status !== col.dataset.column))
})
view.addEventListener('drop', event => {
  if (!dragging) return
  event.preventDefault()
  const status = event.target.closest('.column')?.dataset.column
  if (status) move(dragging, status)
  clearDrag()
})
view.addEventListener('dragend', clearDrag)

async function loadBoard() {
  const startup = $('#startup')
  startup.textContent = 'Загружаем проект…'
  try {
    board = await request('board')
    $('#demo').hidden = board.demo !== true
    render()
    startup.hidden = true
    $('#project').hidden = false
  } catch (error) {
    startup.innerHTML = `<p>${escape(explain(error))}</p><button class="btn" data-action="retry">Повторить</button>`
  }
}

$$('[data-icon]').forEach(node => { node.outerHTML = icon(node.dataset.icon) })
$('.members').innerHTML = Object.keys(people).map(avatar).join('')
loadBoard()

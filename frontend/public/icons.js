const shapes = {
  tasks: '<rect x="3" y="3" width="18" height="18" rx="5"/><path d="m8 12 3 3 5-6"/>',
  users: '<circle cx="9" cy="8" r="4"/><path d="M2 21v-1a6 5 0 0 1 6-5h2a6 5 0 0 1 6 5v1m0-17a4 4 0 0 1 0 8m2 3a5 5 0 0 1 4 5v1"/>',
  stats: '<path d="M4 20v-7m8 7V4m8 16V9" stroke-width="2.8"/>',
  search: '<circle cx="10.5" cy="10.5" r="7.5"/><path d="m16 16 5 5"/>',
  help: '<circle cx="12" cy="12" r="9.5"/><path d="M9 9a3 3 0 1 1 4.5 2.6C12.2 12.4 12 13 12 14m0 3v.1"/>',
  pencil: '<path d="m14 5 5 5M3 21l5-1L21 7a2 2 0 0 0 0-3l-1-1a2 2 0 0 0-3 0L4 16Z"/>',
  board: '<rect x="3" y="4" width="18" height="16" rx="3"/><path d="M9 4v16m6-16v16"/>',
  list: '<path d="M9 5h12M9 12h12M9 19h12M3 5h.3M3 12h.3M3 19h.3"/>',
  filters: '<path d="M3 7h3m5 0h10M3 17h10m5 0h3"/><circle cx="8.5" cy="7" r="2.5"/><circle cx="15.5" cy="17" r="2.5"/>',
  plus: '<path d="M5 12h14M12 5v14"/>',
  close: '<path d="m6 6 12 12M6 18 18 6"/>',
  more: '<path d="M4.5 12h.1m7.35 0h.1m7.35 0h.1" stroke-width="3.3"/>',
  calendar: '<rect x="3" y="5" width="18" height="16" rx="3"/><path d="M7.5 3v4m9-4v4M3 10h18"/>',
  todo: '<circle cx="12" cy="12" r="9" stroke-dasharray="3.5 3.57" stroke-width="2.4"/>',
  doing: '<circle cx="12" cy="12" r="9.2" stroke-width="2.4"/><path d="M12 6v12a6 6 0 1 0 0-12Z" fill="currentColor" stroke="none"/>',
  review: '<circle cx="12" cy="12" r="9.2" stroke-width="2.4"/><path d="M12 7v5l3 2"/>',
  done: '<circle cx="12" cy="12" r="10.5" fill="currentColor" stroke="none"/><path d="m7.7 12.5 2.9 2.8 5.8-6.2" stroke="white" stroke-width="2.3"/>',
  delete: '<path d="M3 6h18m-16 0 1 13q0 2 2 2h8q2 0 2-2l1-13M9 6V3h6v3m-5 4v7m4-7v7"/>',
  copy: '<rect x="8" y="8" width="13" height="13" rx="3"/><path d="M4 16q-1 0-1-2V6q0-3 3-3h8q2 0 2 1"/>',
  arrow: '<path d="M5 12h14m-6-6 6 6-6 6"/>',
  priority: '<path d="M5 19v-5m7 5V9m7 10V4" stroke-width="3.6"/>',
  person: '<circle cx="12" cy="8" r="4"/><path d="M4 21q0-6 8-6t8 6"/>',
}

export function icon(name, size = 18) {
  return `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor"
    stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${shapes[name]}</svg>`
}

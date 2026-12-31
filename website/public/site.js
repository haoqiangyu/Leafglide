const $ = selector => document.querySelector(selector)
const $$ = selector => [...document.querySelectorAll(selector)]
const small = matchMedia('(max-width: 820px)')
const en = document.documentElement.lang === 'en'
const menu = $('#menu')
const locale = $('.locale')

function toggleMenu(open) {
  $('#nav').classList.toggle('open', open)
  menu.setAttribute('aria-expanded', String(open))
}

if (menu && locale) {
  menu.onclick = () => toggleMenu(menu.getAttribute('aria-expanded') !== 'true')
  document.addEventListener('click', event => {
    if (!menu.contains(event.target)) toggleMenu(false)
    if (!locale.contains(event.target)) locale.open = false
  })
  document.addEventListener('keydown', event => {
    if (event.key !== 'Escape') return
    if (locale.open) {
      locale.open = false
      $('.locale summary').focus()
    } else if (menu.getAttribute('aria-expanded') === 'true') {
      toggleMenu(false)
      menu.focus()
    }
  })
  small.addEventListener('change', () => toggleMenu(false))
}

async function copyCodeText(codeEl, outputEl, copiedMsg, fallbackMsg) {
  try {
    await navigator.clipboard.writeText(codeEl.textContent)
    outputEl.value = copiedMsg
  } catch {
    window.getSelection().selectAllChildren(codeEl)
    outputEl.value = fallbackMsg
  }
}

for (const bar of $$('.brew-inline')) {
  const btn = bar.querySelector('.copy-inline')
  const code = bar.querySelector('code')
  const toast = bar.querySelector('.copy-toast')
  btn.onclick = () => copyCodeText(
    code,
    toast,
    bar.dataset.copied || (en ? 'Copied!' : '已复制命令'),
    bar.dataset.fallback || (en ? 'Press ⌘C to copy' : '请按 ⌘C 复制')
  )
}

if ($('.guide')) {
  const list = $('.guide details')
  list.open = !small.matches
  small.addEventListener('change', () => { list.open = !small.matches })
  const links = $$('.guide aside a')
  const sections = $$('.guide .prose h2')
  let current
  function highlightSection() {
    const active = links[sections.findLastIndex(section => section.getBoundingClientRect().top < 80)]
    if (current === active) return
    current?.removeAttribute('aria-current')
    current = active
    if (active) {
      active.setAttribute('aria-current', 'location')
      if (!small.matches) {
        const aside = $('.guide aside')
        const top = active.offsetTop - aside.scrollTop
        if (top < 0 || top + active.clientHeight > aside.clientHeight) aside.scrollTop = active.offsetTop - 80
      }
    }
  }
  window.addEventListener('scroll', highlightSection, { passive: true })
  highlightSection()
}

if ($('#brew') && $('dialog')) setupInstall()
if ($('.reader')) setupReader()

function setupInstall() {
  const dialog = $('dialog')
  const status = $('.brew-help output')
  $('#brew').onclick = () => {
    status.value = ''
    dialog.showModal()
  }
  $('#close').onclick = () => dialog.close()
  dialog.onclick = event => {
    if (event.target !== dialog) return
    const rect = dialog.getBoundingClientRect()
    if (event.clientX < rect.left || event.clientX > rect.right ||
        event.clientY < rect.top || event.clientY > rect.bottom) dialog.close()
  }
  $('#copy').onclick = () => copyCodeText(
    $('.command code'),
    status,
    dialog.dataset.copied || (en ? 'Copied!' : '已复制命令'),
    dialog.dataset.fallback || (en ? 'Press ⌘C to copy' : '请按 ⌘C 复制')
  )
}

function setupReader() {
  const reader = $('.reader')
  const noResultsMsg = reader.dataset.noResults || (en ? 'No results' : '无结果')
  const pane = $('.scroll')
  const outline = $('.outline')
  const headings = $$('.note [id]')
  const buttons = $$('.chapters button')
  const note = $('.note')
  const raw = $('.raw')
  const finder = $('.find')
  const input = $('.find input')
  const trail = []
  let pointer = 0
  let current = 0
  let target
  let matches = []
  let matchIndex = 0

  function sidebar(open) {
    outline.hidden = !open
    $('#sidebar').setAttribute('aria-expanded', String(open))
  }
  sidebar(!small.matches)
  small.addEventListener('change', () => sidebar(!small.matches))
  $('#sidebar').onclick = () => sidebar(outline.hidden)
  $('.paper').addEventListener('click', () => { if (small.matches) sidebar(false) })
  function update() {
    const limit = pane.scrollHeight - pane.clientHeight
    $('.progress span').textContent = Math.min(100, Math.max(0, Math.round((pane.scrollTop / (limit || 1)) * 100))) + '%'
    if (note.hidden) return
    // The last few headings can share the same (bottom) scroll position.
    if (target?.top !== pane.scrollTop) target = undefined
    const index = target?.index ?? headings.findLastIndex(h => h.offsetTop <= pane.scrollTop + 50)
    if (index >= 0 && index !== current) {
      buttons[current].removeAttribute('aria-current')
      buttons[index].setAttribute('aria-current', 'true')
      current = index
    }
  }
  pane.addEventListener('scroll', update, { passive: true })
  new ResizeObserver(update).observe(pane)

  function showSource(enabled) {
    closeSearch()
    raw.hidden = !enabled
    note.hidden = enabled
    $('#source').setAttribute('aria-pressed', String(enabled))
  }
  function goTo({ top, index }) {
    if (note.hidden) showSource(false)
    pane.scrollTop = index == null ? top : headings[index].offsetTop - 29
    target = { top: pane.scrollTop, index }
    $('#back').disabled = pointer === 0
    $('#forward').disabled = pointer >= trail.length - 1
    update()
  }
  goTo({ top: 0 })
  buttons.forEach((button, index) => {
    button.onclick = () => {
      if (note.hidden) showSource(false)
      trail.splice(pointer, trail.length, { top: pane.scrollTop }, { index })
      goTo(trail[++pointer])
      if (small.matches) {
        sidebar(false)
        pane.focus({ preventScroll: true })
      }
    }
  })
  $('#back').onclick = () => goTo(trail[--pointer])
  $('#forward').onclick = () => goTo(trail[++pointer])
  $('#source').onclick = () => {
    const fraction = pane.scrollTop / ((pane.scrollHeight - pane.clientHeight) || 1)
    showSource(raw.hidden)
    pane.scrollTop = fraction * (pane.scrollHeight - pane.clientHeight)
  }
  $('#theme').onclick = event => {
    const dark = reader.classList.toggle('dark')
    event.currentTarget.setAttribute('aria-pressed', String(dark))
  }
  let size = 0
  $('#size').onclick = () => {
    size = (size + 1) % 3
    reader.classList.toggle('large', size === 1)
    reader.classList.toggle('small', size === 2)
    update()
  }

  // Keep the browser's own Find command available for the full website.
  function clearResults() {
    for (const mark of matches) mark.replaceWith(document.createTextNode(mark.textContent))
    matches = []
    note.normalize()
    raw.normalize()
    $('.find output').value = ''
  }
  function closeSearch() {
    finder.hidden = true
    $('#search').setAttribute('aria-pressed', 'false')
    input.value = ''
    clearResults()
  }
  $('#search').onclick = () => {
    if (!finder.hidden) return closeSearch()
    if (small.matches) sidebar(false)
    $('#search').setAttribute('aria-pressed', 'true')
    finder.hidden = false
    input.focus({ preventScroll: true })
    find()
  }
  function selectMatch(step) {
    if (!matches.length) return
    matches[matchIndex].classList.remove('active')
    matchIndex = (matchIndex + step + matches.length) % matches.length
    const mark = matches[matchIndex]
    mark.classList.add('active')
    $('.find output').value = `${matchIndex + 1}/${matches.length}`
    const center = pane.getBoundingClientRect().top + pane.clientHeight / 2
    pane.scrollTop += mark.getBoundingClientRect().top - center
  }
  function find() {
    clearResults()
    const query = input.value.trim()
    if (query) {
      const walker = document.createTreeWalker(note.hidden ? raw : note, NodeFilter.SHOW_TEXT)
      const nodes = []
      while (walker.nextNode()) nodes.push(walker.currentNode)
      const pattern = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'giu')
      for (const node of nodes) {
        const text = node.nodeValue
        let offset = 0
        for (const hit of text.matchAll(pattern)) {
          const mark = document.createElement('mark')
          mark.textContent = hit[0]
          node.before(text.slice(offset, hit.index), mark)
          matches.push(mark)
          offset = hit.index + hit[0].length
        }
        if (offset) node.nodeValue = text.slice(offset)
      }
      matchIndex = 0
      if (matches.length) selectMatch(0)
      else $('.find output').value = noResultsMsg
    }
    $('#previous').disabled = $('#next').disabled = matches.length < 2
  }
  input.oninput = find
  input.onkeydown = event => {
    if (event.key === 'Enter' && !event.isComposing) selectMatch(event.shiftKey ? -1 : 1)
  }
  $('#previous').onclick = () => selectMatch(-1)
  $('#next').onclick = () => selectMatch(1)
  $('#done').onclick = () => {
    closeSearch()
    $('#search').focus({ preventScroll: true })
  }
  reader.addEventListener('keydown', event => {
    if (event.key !== 'Escape') return
    if (!finder.hidden) $('#done').click()
    else if (small.matches && !outline.hidden) {
      sidebar(false)
      $('#sidebar').focus({ preventScroll: true })
    }
  })
}

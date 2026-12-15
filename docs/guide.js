'use strict'

// This interactive example only uses the four controls below. It never probes the browser for hardware.
function example({ language, memory, storage, apple }) {
  const system = apple === 'yes'
  if (language === 'other' || storage === 'no') {
    return system ? 'Try Apple on-device speech. macOS may download language assets.' :
      'No compatible recommendation for these choices. Review the language and free space in Manage Models.'
  }
  if (memory === 'small' && system) return 'Try Apple on-device speech first on this smaller Mac.'
  if (language === 'en') return 'Try Parakeet v2 for English. The current download is about 464 MB.'
  return 'Try Parakeet v3 for its 25 languages. The current download is about 483 MB.'
}

const chooser = document.querySelector('.chooser')
const showExample = () => {
  const selection = Array.from(chooser.querySelectorAll('select'), input => [input.id, input.value])
  chooser.querySelector('output').textContent = example(Object.fromEntries(selection))
}
chooser.addEventListener('change', showExample)
showExample()
chooser.hidden = false

const links = Array.from(document.querySelectorAll('aside a'))
const updateNavigation = () => {
  const current = links.filter(link => document.querySelector(link.hash).getBoundingClientRect().top <= 128).pop()
  for (const link of links) {
    if (link === current) link.setAttribute('aria-current', 'location')
    else link.removeAttribute('aria-current')
  }
}
window.addEventListener('scroll', updateNavigation, { passive: true })
updateNavigation()

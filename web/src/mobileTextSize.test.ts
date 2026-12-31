// スマホ版（mobile/web/index.html）の「文字サイズに合わせる」script を、そのまま読んで動かす（F-042）。
// Flutter のテストではブラウザの script を動かせないので、jsdom のあるここに置く
/// <reference types="node" />
import { readFileSync } from 'node:fs'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

// `?raw` で読むと、index.html を変えたあとに vitest のキャッシュで動かなくなるので、ファイルから直接読む
const html = readFileSync('../mobile/web/index.html', 'utf8')

const script = /<script id="text-size">([\s\S]*?)<\/script>/.exec(html)?.[1] ?? ''
const root = document.documentElement

/** iPhone の「文字サイズ」（-apple-system-body の大きさ。標準は 17px） */
let bodyPx: string
let listeners: AbortController

function run({ touch = 5, apple = true } = {}) {
  // script が足す聞き役を、テストごとに外す
  const signal = listeners.signal
  const withSignal = (t: EventTarget) => ({
    addEventListener: (type: string, f: EventListener) => t.addEventListener(type, f, { signal }),
  })
  const css = { supports: (p: string, v: string) => apple && p === 'font' && v === '-apple-system-body' }
  // jsdom は -apple-system-body を知らず、入れた書体を捨てるので、入れた文字列を覚えておく
  const styles = new Map<Element, string>()
  const createElement = (t: string) => {
    const el = document.createElement(t)
    const style = el.style
    Object.defineProperty(el, 'style', {
      value: {
        get cssText() { return styles.get(el) ?? '' },
        set cssText(v: string) { styles.set(el, v); style.cssText = v },
      },
    })
    return el
  }
  // 設定が分かるのは、画面に入っていて、iPhone の設定に合わせて変わる書体の要素だけ（ほかは標準の 16px）
  const computed = (el: Element) => ({
    fontSize: el.isConnected && /(^|;)\s*font:\s*-apple-system-body\s*(;|$)/.test(styles.get(el) ?? '') ? bodyPx : '16px',
  })
  const doc = {
    documentElement: root,
    createElement,
    get hidden() { return document.hidden },
    ...withSignal(document),
  }
  new Function('window', 'document', 'navigator', 'CSS', 'getComputedStyle', script)(
    { CSS: css, ...withSignal(window) }, doc, { maxTouchPoints: touch }, css, computed,
  )
}

beforeEach(() => {
  bodyPx = '17px'
  listeners = new AbortController()
})
afterEach(() => {
  listeners.abort()
  root.style.fontSize = ''
  vi.restoreAllMocks()
})

describe('スマホ版の文字の大きさ', () => {
  it('script が index.html にある', () => expect(script).toContain('-apple-system-body'))

  it.each([
    ['標準', '17px', ''],
    ['小さい設定でも、今までより小さくしない', '14px', ''],
    ['ふつうの設定でいちばん大きい', '23px', `${(16 * 23) / 17}px`],
    ['アクセシビリティの特大は2倍で止める', '53px', '32px'],
    ['大きさが読めない', '', ''],
  ])('%s（%s）', (_, px, expected) => {
    bodyPx = px
    run()
    expect(parseFloat(root.style.fontSize) || 0).toBeCloseTo(parseFloat(expected) || 0, 3)
    // 測るための印は残さない
    expect(root.querySelector(':scope > span')).toBeNull()
  })

  it.each([
    ['タッチのない端末（Mac）', { touch: 0 }],
    ['Apple の書体を知らないブラウザ（Android）', { apple: false }],
  ])('%s では何もしない', (_, opts) => {
    bodyPx = '53px'
    run(opts)
    expect(root.style.fontSize).toBe('')
  })

  it('設定を変えて戻ってきたら合わせ直し、標準に戻せば元に戻る', () => {
    run()
    bodyPx = '34px'
    document.dispatchEvent(new Event('visibilitychange'))
    expect(root.style.fontSize).toBe('32px')
    bodyPx = '17px'
    window.dispatchEvent(new Event('pageshow'))
    expect(root.style.fontSize).toBe('')
  })

  it.each([
    ['visibilitychange', document],
    ['pageshow', window],
    ['focus', window],
  ])('%s だけでも合わせ直す', (type, target) => {
    run()
    bodyPx = '34px'
    target.dispatchEvent(new Event(type))
    expect(root.style.fontSize).toBe('32px')
  })
})

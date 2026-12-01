import { render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import App from './App'
import type { Item } from './types'

/** fetch をメモリ上の簡易 backend に差し替える */
function installFakeBackend(seed: Partial<Item>[] = []) {
  let seq = 0
  const items: Item[] = seed.map((s) => ({
    id: String(++seq),
    name: '',
    category: 'other',
    quantity: 1,
    unit: '個',
    location: 'fridge',
    expiry_date: null,
    note: null,
    created_at: '2026-12-01T00:00:00Z',
    updated_at: '2026-12-01T00:00:00Z',
    ...s,
  }))
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } })

  const fetchMock = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(String(input))
    const method = init?.method ?? 'GET'
    const body = init?.body ? JSON.parse(String(init.body)) : undefined
    if (method === 'GET' && url.pathname === '/api/items') {
      const loc = url.searchParams.get('location')
      const q = url.searchParams.get('q')
      return json(items.filter((i) => (!loc || i.location === loc) && (!q || i.name.includes(q))))
    }
    if (method === 'GET' && url.pathname === '/api/summary') {
      return json({ total: items.length, expired: 0, expiring_soon: 0, by_location: [] })
    }
    if (method === 'POST' && url.pathname === '/api/items') {
      if (!body.name) return json({ error: '名前を入力してください' }, 400)
      const item = { ...items[0], ...body, id: String(++seq) }
      items.push(item)
      return json(item, 201)
    }
    const m = url.pathname.match(/^\/api\/items\/(\w+)(\/consume)?$/)
    const target = m && items.find((i) => i.id === m[1])
    if (target && m[2] && method === 'POST') {
      target.quantity -= body.amount
      if (target.quantity <= 0) {
        items.splice(items.indexOf(target), 1)
        return new Response(null, { status: 204 })
      }
      return json(target)
    }
    if (target && method === 'PATCH') {
      Object.assign(target, body)
      return json(target)
    }
    if (target && method === 'DELETE') {
      items.splice(items.indexOf(target), 1)
      return new Response(null, { status: 204 })
    }
    return json({ error: 'not found' }, 404)
  })
  vi.stubGlobal('fetch', fetchMock)
  return { items, fetchMock }
}

beforeEach(() => {
  vi.unstubAllGlobals()
  vi.spyOn(window, 'confirm').mockReturnValue(true)
})

describe('App', () => {
  it('在庫を一覧表示し、場所で絞り込める', async () => {
    installFakeBackend([
      { name: '牛乳', location: 'fridge' },
      { name: 'アイス', location: 'freezer' },
    ])
    const user = userEvent.setup()
    render(<App />)
    expect(await screen.findByText('牛乳')).toBeInTheDocument()
    expect(screen.getByText('アイス')).toBeInTheDocument()

    await user.click(within(screen.getByRole('group', { name: '保管場所' })).getByRole('button', { name: '冷凍' }))
    await waitFor(() => expect(screen.queryByText('牛乳')).not.toBeInTheDocument())
    expect(screen.getByText('アイス')).toBeInTheDocument()
  })

  it('ダイアログから追加できる', async () => {
    const backend = installFakeBackend()
    const user = userEvent.setup()
    render(<App />)
    expect(await screen.findByText(/まだ食材がありません/)).toBeInTheDocument()

    await user.click(screen.getByRole('button', { name: '＋ 食材を追加' }))
    const dialog = screen.getByRole('dialog', { name: '食材を追加' })

    // 名前が空ならエラー
    await user.click(within(dialog).getByRole('button', { name: '追加' }))
    expect(within(dialog).getByRole('alert')).toHaveTextContent('名前を入力してください')

    await user.type(within(dialog).getByLabelText('名前'), 'ヨーグルト')
    await user.click(within(dialog).getByLabelText('冷凍'))
    await user.click(within(dialog).getByRole('button', { name: '3日後' }))
    await user.click(within(dialog).getByRole('button', { name: '追加' }))

    expect(await screen.findByText('ヨーグルト')).toBeInTheDocument()
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument()
    expect(backend.items[0]).toMatchObject({ name: 'ヨーグルト', location: 'freezer' })
    expect(backend.items[0].expiry_date).toMatch(/^\d{4}-\d{2}-\d{2}$/)
    expect(screen.getByRole('status')).toHaveTextContent('「ヨーグルト」を追加しました')
  })

  it('「使った」と＋で数量が変わり、使い切ると消える', async () => {
    installFakeBackend([{ name: '卵', quantity: 1 }])
    const user = userEvent.setup()
    render(<App />)
    await screen.findByText('卵')

    await user.click(screen.getByRole('button', { name: '卵を1増やす' }))
    await waitFor(() => expect(screen.getByRole('status')).toHaveTextContent('「卵」2個'))

    await user.click(screen.getByRole('button', { name: '卵を使った' }))
    await waitFor(() => expect(screen.getByRole('status')).toHaveTextContent('「卵」残り 1個'))

    await user.click(screen.getByRole('button', { name: '卵を使った' }))
    await waitFor(() => expect(screen.queryByText('卵')).not.toBeInTheDocument())
    expect(screen.getByRole('status')).toHaveTextContent('「卵」を使い切りました')
  })

  it('確認して削除できる。キャンセルなら消さない', async () => {
    const backend = installFakeBackend([{ name: '豆腐' }])
    const user = userEvent.setup()
    render(<App />)
    await screen.findByText('豆腐')

    vi.mocked(window.confirm).mockReturnValueOnce(false)
    await user.click(screen.getByRole('button', { name: '削除' }))
    expect(backend.items).toHaveLength(1)

    await user.click(screen.getByRole('button', { name: '削除' }))
    await waitFor(() => expect(screen.queryByText('豆腐')).not.toBeInTheDocument())
    expect(backend.items).toHaveLength(0)
    expect(window.confirm).toHaveBeenLastCalledWith('「豆腐」を削除しますか？')
  })

  it('サーバーに接続できないとエラーを表示', async () => {
    vi.stubGlobal('fetch', vi.fn().mockRejectedValue(new TypeError('Failed to fetch')))
    render(<App />)
    expect(await screen.findByRole('alert')).toHaveTextContent('サーバーに接続できません')
    expect(screen.getByRole('button', { name: '再読み込み' })).toBeInTheDocument()
  })
})

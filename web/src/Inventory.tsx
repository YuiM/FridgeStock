import { useCallback, useEffect, useRef, useState } from 'react'
import { api, ApiError } from './api'
import { ItemDialog } from './components/ItemDialog'
import { ItemTable } from './components/ItemTable'
import { SummaryCards } from './components/SummaryCards'
import { LOCATIONS, type Household, type Item, type ItemInput, type StorageLocation, type Summary } from './types'
import { formatQuantity, sortItems, type SortKey } from './utils'

const SOON_DAYS = 3

interface Props {
  household: Household | null
  onOpenHousehold: () => void
  /** 家族への参加が取り消されていた（401） */
  onUnauthorized: () => void
}

/** 家族の在庫画面 */
export function Inventory({ household, onOpenHousehold, onUnauthorized }: Props) {
  const [items, setItems] = useState<Item[]>([])
  const [summary, setSummary] = useState<Summary | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)

  const [location, setLocation] = useState<StorageLocation | null>(null)
  const [query, setQuery] = useState('')
  const [debouncedQuery, setDebouncedQuery] = useState('')
  const [onlySoon, setOnlySoon] = useState(false)
  const [sortKey, setSortKey] = useState<SortKey>('expiry')
  const [sortAsc, setSortAsc] = useState(true)

  /** undefined = 閉, null = 新規, Item = 編集 */
  const [editing, setEditing] = useState<Item | null | undefined>(undefined)
  const [busyId, setBusyId] = useState<string | null>(null)
  const [toast, setToast] = useState<string | null>(null)
  const requestId = useRef(0)
  // 表示用の「今日」。日付をまたいだら再読み込みで更新される
  const [today] = useState(() => new Date())

  useEffect(() => {
    const t = setTimeout(() => setDebouncedQuery(query), 250)
    return () => clearTimeout(t)
  }, [query])

  const load = useCallback(async () => {
    const id = ++requestId.current
    try {
      const [list, sum] = await Promise.all([
        api.listItems({
          location: location ?? undefined,
          q: debouncedQuery,
          expiringWithinDays: onlySoon ? SOON_DAYS : undefined,
        }),
        api.summary(SOON_DAYS),
      ])
      if (id !== requestId.current) return
      setItems(list)
      setSummary(sum)
      setError(null)
    } catch (e) {
      if (id !== requestId.current) return
      if (e instanceof ApiError && e.status === 401) return onUnauthorized()
      setError(e instanceof ApiError ? e.message : '読み込みに失敗しました')
    } finally {
      if (id === requestId.current) setLoading(false)
    }
  }, [location, debouncedQuery, onlySoon, onUnauthorized])

  // データ取得はまさに「外部システムとの同期」なので effect で行う
  useEffect(() => {
    // oxlint-disable-next-line react/set-state-in-effect
    load()
  }, [load])

  useEffect(() => {
    if (!toast) return
    const t = setTimeout(() => setToast(null), 3000)
    return () => clearTimeout(t)
  }, [toast])

  async function run(item: Item, action: () => Promise<string>) {
    setBusyId(item.id)
    try {
      setToast(await action())
      await load()
    } catch (e) {
      if (e instanceof ApiError && e.status === 401) return onUnauthorized()
      setToast(e instanceof Error ? e.message : '操作に失敗しました')
    } finally {
      setBusyId(null)
    }
  }

  const handleConsume = (item: Item) =>
    run(item, async () => {
      // 1 未満（0.5 玉など）は使い切り
      const amount = item.quantity < 1 ? item.quantity : 1
      const result = await api.consumeItem(item.id, amount)
      return result
        ? `「${item.name}」残り ${formatQuantity(result.quantity)}${result.unit}`
        : `「${item.name}」を使い切りました`
    })

  const handleIncrement = (item: Item) =>
    run(item, async () => {
      const result = await api.updateItem(item.id, { quantity: item.quantity + 1 })
      return `「${item.name}」${formatQuantity(result.quantity)}${result.unit}`
    })

  const handleDelete = (item: Item) => {
    if (!window.confirm(`「${item.name}」を削除しますか？`)) return
    run(item, async () => {
      await api.deleteItem(item.id)
      return `「${item.name}」を削除しました`
    })
  }

  async function handleSubmit(input: ItemInput) {
    if (editing) {
      await api.updateItem(editing.id, input)
      setToast(`「${input.name}」を更新しました`)
    } else {
      await api.createItem(input)
      setToast(`「${input.name}」を追加しました`)
    }
    setEditing(undefined)
    await load()
  }

  function handleSort(key: SortKey) {
    if (key === sortKey) setSortAsc((a) => !a)
    else {
      setSortKey(key)
      setSortAsc(true)
    }
  }

  const filtered = location != null || debouncedQuery.trim() !== '' || onlySoon
  const visible = sortItems(items, sortKey, sortAsc)

  return (
    <div className="app">
      <header className="header">
        <h1>
          <span aria-hidden>🧊</span> {household?.name ?? 'FridgeStock'}
        </h1>
        <div className="header-actions">
          <button type="button" className="btn" onClick={onOpenHousehold}>
            家族・招待コード
          </button>
          <button type="button" className="btn btn-primary" onClick={() => setEditing(null)}>
            ＋ 食材を追加
          </button>
        </div>
      </header>

      <SummaryCards
        summary={summary}
        onShowSoon={() => {
          setOnlySoon(true)
          setLocation(null)
        }}
      />

      <section className="toolbar" aria-label="絞り込み">
        <input
          type="search"
          className="search"
          placeholder="名前で検索"
          aria-label="名前で検索"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
        <div className="segmented" role="group" aria-label="保管場所">
          {[{ value: null, label: 'すべて' }, ...LOCATIONS].map((l) => (
            <button
              key={l.label}
              type="button"
              className={location === l.value ? 'active' : ''}
              aria-pressed={location === l.value}
              onClick={() => setLocation(l.value)}
            >
              {l.label}
            </button>
          ))}
        </div>
        <label className="toggle">
          <input type="checkbox" checked={onlySoon} onChange={(e) => setOnlySoon(e.target.checked)} />
          期限が近いもの（{SOON_DAYS}日以内・期限切れ）だけ
        </label>
      </section>

      <main>
        {error ? (
          <div className="message" role="alert">
            <p>{error}</p>
            <button type="button" className="btn" onClick={load}>
              再読み込み
            </button>
          </div>
        ) : !loading && visible.length === 0 ? (
          <div className="message">
            <p>{filtered ? '条件に合う食材はありません' : 'まだ食材がありません。「食材を追加」から登録しましょう。'}</p>
          </div>
        ) : (
          <ItemTable
            items={visible}
            today={today}
            sortKey={sortKey}
            sortAsc={sortAsc}
            busyId={busyId}
            onSort={handleSort}
            onEdit={(item) => setEditing(item)}
            onDelete={handleDelete}
            onIncrement={handleIncrement}
            onConsume={handleConsume}
          />
        )}
      </main>

      {editing !== undefined && (
        <ItemDialog
          key={editing?.id ?? 'new'}
          item={editing}
          onClose={() => setEditing(undefined)}
          onSubmit={handleSubmit}
        />
      )}

      <div className="toast" role="status" aria-live="polite">
        {toast}
      </div>
    </div>
  )
}

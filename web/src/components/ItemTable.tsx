import type { Item } from '../types'
import {
  categoryOf,
  expiryLabel,
  expiryStatus,
  formatDateJa,
  formatQuantity,
  locationLabel,
  type SortKey,
} from '../utils'

interface Props {
  items: Item[]
  today: Date
  sortKey: SortKey
  sortAsc: boolean
  busyId: string | null
  onSort: (key: SortKey) => void
  onEdit: (item: Item) => void
  onDelete: (item: Item) => void
  onIncrement: (item: Item) => void
  onConsume: (item: Item) => void
}

const COLUMNS: { key: SortKey; label: string; className?: string }[] = [
  { key: 'name', label: '名前' },
  { key: 'location', label: '場所' },
  { key: 'quantity', label: '数量', className: 'col-qty' },
  { key: 'expiry', label: '期限' },
]

export function ItemTable(props: Props) {
  const { items, today, sortKey, sortAsc, busyId } = props
  return (
    <div className="table-wrap">
      <table className="items">
        <thead>
          <tr>
            {COLUMNS.map((c) => (
              <th
                key={c.key}
                className={c.className}
                aria-sort={sortKey === c.key ? (sortAsc ? 'ascending' : 'descending') : 'none'}
              >
                <button type="button" className="sort" onClick={() => props.onSort(c.key)}>
                  {c.label}
                  <span className="sort-mark" aria-hidden>
                    {sortKey === c.key ? (sortAsc ? '▲' : '▼') : ''}
                  </span>
                </button>
              </th>
            ))}
            <th className="col-note">メモ</th>
            <th className="col-actions">
              <span className="visually-hidden">操作</span>
            </th>
          </tr>
        </thead>
        <tbody>
          {items.map((item) => {
            const cat = categoryOf(item.category)
            const status = expiryStatus(item.expiry_date, today)
            const busy = busyId === item.id
            return (
              <tr key={item.id} aria-busy={busy}>
                <td>
                  <span className="name">
                    <span className="emoji" title={cat.label} aria-hidden>
                      {cat.emoji}
                    </span>
                    {item.name}
                  </span>
                </td>
                <td>
                  <span className={`loc loc-${item.location}`}>{locationLabel(item.location)}</span>
                </td>
                <td className="col-qty">
                  <div className="qty">
                    <button
                      type="button"
                      className="icon-btn"
                      aria-label={`${item.name}を使った`}
                      title="使った（1減らす）"
                      disabled={busy}
                      onClick={() => props.onConsume(item)}
                    >
                      −
                    </button>
                    <span className="qty-value">
                      {formatQuantity(item.quantity)}
                      <small>{item.unit}</small>
                    </span>
                    <button
                      type="button"
                      className="icon-btn"
                      aria-label={`${item.name}を1増やす`}
                      title="1増やす"
                      disabled={busy}
                      onClick={() => props.onIncrement(item)}
                    >
                      ＋
                    </button>
                  </div>
                </td>
                <td>
                  <span className={`badge badge-${status}`}>{expiryLabel(item.expiry_date, today)}</span>
                  {item.expiry_date && <span className="date">{formatDateJa(item.expiry_date)}</span>}
                </td>
                <td className="col-note">
                  <span className="note">{item.note}</span>
                </td>
                <td className="col-actions">
                  <button type="button" className="link-btn" onClick={() => props.onEdit(item)}>
                    編集
                  </button>
                  <button
                    type="button"
                    className="link-btn danger"
                    disabled={busy}
                    onClick={() => props.onDelete(item)}
                  >
                    削除
                  </button>
                </td>
              </tr>
            )
          })}
        </tbody>
      </table>
    </div>
  )
}

import { useEffect, useRef, useState, type FormEvent } from 'react'
import { CATEGORIES, LOCATIONS, type Item, type ItemInput, type StorageLocation } from '../types'
import { addDays, formatQuantity, toDateString } from '../utils'

interface Props {
  /** null = 新規追加, Item = 編集。閉じるときは親がアンマウントする */
  item: Item | null
  onClose: () => void
  onSubmit: (input: ItemInput) => Promise<void>
}

const UNITS = ['個', '本', 'パック', '袋', 'g', '枚', '玉']
const QUICK_DATES: [string, number][] = [
  ['今日', 0],
  ['3日後', 3],
  ['1週間後', 7],
  ['2週間後', 14],
  ['1ヶ月後', 30],
]

interface FormState {
  name: string
  category: string
  quantity: string
  unit: string
  location: StorageLocation
  expiry_date: string
  note: string
}

function initialState(item: Item | null): FormState {
  return {
    name: item?.name ?? '',
    category: item?.category ?? 'other',
    quantity: formatQuantity(item?.quantity ?? 1),
    unit: item?.unit ?? '個',
    location: item?.location ?? 'fridge',
    expiry_date: item?.expiry_date ?? '',
    note: item?.note ?? '',
  }
}

export function ItemDialog({ item, onClose, onSubmit }: Props) {
  const dialogRef = useRef<HTMLDialogElement>(null)
  const [form, setForm] = useState<FormState>(() => initialState(item))
  const [error, setError] = useState<string | null>(null)
  const [saving, setSaving] = useState(false)
  const isEdit = item != null

  // マウント時にモーダルとして開く（閉じるのは親がアンマウントして行う）
  useEffect(() => {
    const dialog = dialogRef.current
    if (dialog && !dialog.open) dialog.showModal?.()
  }, [])

  const set = <K extends keyof FormState>(key: K, value: FormState[K]) =>
    setForm((f) => ({ ...f, [key]: value }))

  async function handleSubmit(e: FormEvent) {
    e.preventDefault()
    const name = form.name.trim()
    const quantity = Number(form.quantity)
    if (!name) return setError('名前を入力してください')
    if (!Number.isFinite(quantity) || quantity < 0) return setError('数量は0以上の数値にしてください')
    setSaving(true)
    setError(null)
    try {
      await onSubmit({
        name,
        category: form.category,
        quantity,
        unit: form.unit.trim(),
        location: form.location,
        expiry_date: form.expiry_date || null,
        note: form.note.trim() || null,
      })
    } catch (err) {
      setError(err instanceof Error ? err.message : '保存に失敗しました')
    } finally {
      setSaving(false)
    }
  }

  return (
    <dialog
      ref={dialogRef}
      className="dialog"
      aria-labelledby="dialog-title"
      onCancel={(e) => {
        e.preventDefault()
        onClose()
      }}
    >
      <form onSubmit={handleSubmit} noValidate>
        <h2 id="dialog-title">{isEdit ? '食材を編集' : '食材を追加'}</h2>

        <label className="field">
          <span>名前</span>
          <input
            autoFocus
            value={form.name}
            placeholder="例: 牛乳"
            maxLength={100}
            onChange={(e) => set('name', e.target.value)}
          />
        </label>

        <div className="row">
          <label className="field grow">
            <span>カテゴリ</span>
            <select value={form.category} onChange={(e) => set('category', e.target.value)}>
              {CATEGORIES.map((c) => (
                <option key={c.key} value={c.key}>
                  {c.emoji} {c.label}
                </option>
              ))}
            </select>
          </label>
          <label className="field narrow">
            <span>数量</span>
            <input
              type="number"
              inputMode="decimal"
              min={0}
              step="any"
              value={form.quantity}
              onChange={(e) => set('quantity', e.target.value)}
            />
          </label>
          <label className="field narrow">
            <span>単位</span>
            <input list="unit-options" value={form.unit} onChange={(e) => set('unit', e.target.value)} />
            <datalist id="unit-options">
              {UNITS.map((u) => (
                <option key={u} value={u} />
              ))}
            </datalist>
          </label>
        </div>

        <fieldset className="field">
          <legend>保管場所</legend>
          <div className="segmented">
            {LOCATIONS.map((l) => (
              <label key={l.value} className={form.location === l.value ? 'active' : ''}>
                <input
                  type="radio"
                  name="location"
                  value={l.value}
                  checked={form.location === l.value}
                  onChange={() => set('location', l.value)}
                />
                {l.label}
              </label>
            ))}
          </div>
        </fieldset>

        <div className="field">
          <label htmlFor="expiry">賞味・消費期限</label>
          <div className="row">
            <input
              id="expiry"
              type="date"
              value={form.expiry_date}
              onChange={(e) => set('expiry_date', e.target.value)}
            />
            {form.expiry_date && (
              <button type="button" className="link-btn" onClick={() => set('expiry_date', '')}>
                期限なしにする
              </button>
            )}
          </div>
          <div className="chips">
            {QUICK_DATES.map(([label, days]) => (
              <button
                key={label}
                type="button"
                className="chip"
                onClick={() => set('expiry_date', toDateString(addDays(new Date(), days)))}
              >
                {label}
              </button>
            ))}
          </div>
        </div>

        <label className="field">
          <span>メモ（任意）</span>
          <textarea rows={2} value={form.note} onChange={(e) => set('note', e.target.value)} />
        </label>

        {error && (
          <p className="form-error" role="alert">
            {error}
          </p>
        )}

        <div className="dialog-actions">
          <button type="button" className="btn" onClick={onClose}>
            キャンセル
          </button>
          <button type="submit" className="btn btn-primary" disabled={saving}>
            {saving ? '保存中…' : isEdit ? '保存' : '追加'}
          </button>
        </div>
      </form>
    </dialog>
  )
}

import { CATEGORIES, LOCATIONS, type Item, type StorageLocation } from './types'

export type ExpiryStatus = 'expired' | 'soon' | 'ok' | 'none'

/** ローカル日付の YYYY-MM-DD */
export function toDateString(d: Date): string {
  const y = d.getFullYear()
  const m = String(d.getMonth() + 1).padStart(2, '0')
  const day = String(d.getDate()).padStart(2, '0')
  return `${y}-${m}-${day}`
}

export function addDays(date: Date, days: number): Date {
  const d = new Date(date.getFullYear(), date.getMonth(), date.getDate())
  d.setDate(d.getDate() + days)
  return d
}

/** 今日から期限までの日数。期限なしは null。 */
export function daysLeft(expiry: string | null, today: Date): number | null {
  if (!expiry) return null
  const [y, m, d] = expiry.split('-').map(Number)
  const target = Date.UTC(y, m - 1, d)
  const base = Date.UTC(today.getFullYear(), today.getMonth(), today.getDate())
  return Math.round((target - base) / 86_400_000)
}

export function expiryStatus(expiry: string | null, today: Date, soonDays = 3): ExpiryStatus {
  const d = daysLeft(expiry, today)
  if (d == null) return 'none'
  if (d < 0) return 'expired'
  if (d <= soonDays) return 'soon'
  return 'ok'
}

export function expiryLabel(expiry: string | null, today: Date): string {
  const d = daysLeft(expiry, today)
  if (d == null) return '期限なし'
  if (d < 0) return `${-d}日超過`
  if (d === 0) return '今日まで'
  if (d === 1) return '明日まで'
  return `あと${d}日`
}

const WEEKDAYS = ['日', '月', '火', '水', '木', '金', '土']

/** 2026-12-10 → 12/10(木) */
export function formatDateJa(expiry: string): string {
  const [y, m, d] = expiry.split('-').map(Number)
  const date = new Date(y, m - 1, d)
  return `${m}/${d}(${WEEKDAYS[date.getDay()]})`
}

export function formatQuantity(q: number): string {
  return Number.isInteger(q) ? String(q) : String(Number(q.toFixed(2)))
}

export function categoryOf(key: string) {
  return CATEGORIES.find((c) => c.key === key) ?? CATEGORIES[CATEGORIES.length - 1]
}

export function locationLabel(loc: StorageLocation): string {
  return LOCATIONS.find((l) => l.value === loc)?.label ?? loc
}

export type SortKey = 'expiry' | 'name' | 'location' | 'quantity' | 'updated'

const LOCATION_ORDER: Record<StorageLocation, number> = {
  fridge: 0,
  freezer: 1,
  vegetable: 2,
  pantry: 3,
}

export function sortItems(items: Item[], key: SortKey, asc: boolean): Item[] {
  const dir = asc ? 1 : -1
  const cmpName = (a: Item, b: Item) => a.name.localeCompare(b.name, 'ja')
  return [...items].sort((a, b) => {
    let r = 0
    switch (key) {
      case 'expiry':
        // 期限なしは昇順・降順どちらでも最後
        if (a.expiry_date == null || b.expiry_date == null) {
          if (a.expiry_date === b.expiry_date) return cmpName(a, b)
          return a.expiry_date == null ? 1 : -1
        }
        r = a.expiry_date.localeCompare(b.expiry_date)
        break
      case 'name':
        r = cmpName(a, b)
        break
      case 'location':
        r = LOCATION_ORDER[a.location] - LOCATION_ORDER[b.location]
        break
      case 'quantity':
        r = a.quantity - b.quantity
        break
      case 'updated':
        r = a.updated_at.localeCompare(b.updated_at)
        break
    }
    return r !== 0 ? r * dir : cmpName(a, b)
  })
}

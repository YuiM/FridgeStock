import { describe, expect, it } from 'vitest'
import type { Item } from './types'
import { daysLeft, expiryLabel, expiryStatus, formatDateJa, formatQuantity, sortItems } from './utils'

const today = new Date(2026, 11, 1, 15, 30) // 2026-12-01 15:30

describe('期限の計算', () => {
  it('残り日数', () => {
    expect(daysLeft(null, today)).toBeNull()
    expect(daysLeft('2026-12-01', today)).toBe(0)
    expect(daysLeft('2026-11-29', today)).toBe(-2)
    expect(daysLeft('2027-01-01', today)).toBe(31)
  })

  it('ラベルと状態', () => {
    expect(expiryLabel(null, today)).toBe('期限なし')
    expect(expiryLabel('2026-11-30', today)).toBe('1日超過')
    expect(expiryLabel('2026-12-01', today)).toBe('今日まで')
    expect(expiryLabel('2026-12-02', today)).toBe('明日まで')
    expect(expiryLabel('2026-12-05', today)).toBe('あと4日')
    expect(expiryStatus('2026-11-30', today)).toBe('expired')
    expect(expiryStatus('2026-12-04', today)).toBe('soon')
    expect(expiryStatus('2026-12-05', today)).toBe('ok')
    expect(expiryStatus(null, today)).toBe('none')
  })

  it('日付と数量の表示', () => {
    expect(formatDateJa('2026-12-10')).toBe('12/10(木)')
    expect(formatQuantity(2)).toBe('2')
    expect(formatQuantity(0.5)).toBe('0.5')
    expect(formatQuantity(1 / 3)).toBe('0.33')
  })
})

describe('並べ替え', () => {
  const item = (name: string, expiry: string | null, quantity = 1): Item => ({
    id: name,
    name,
    category: 'other',
    quantity,
    unit: '個',
    location: 'fridge',
    expiry_date: expiry,
    note: null,
    created_at: '',
    updated_at: '',
  })
  const items = [item('卵', '2026-12-10', 6), item('醤油', null), item('牛乳', '2026-12-03', 1)]

  it('期限順は期限なしを常に最後にする', () => {
    expect(sortItems(items, 'expiry', true).map((i) => i.name)).toEqual(['牛乳', '卵', '醤油'])
    expect(sortItems(items, 'expiry', false).map((i) => i.name)).toEqual(['卵', '牛乳', '醤油'])
  })

  it('数量順', () => {
    expect(sortItems(items, 'quantity', false)[0].name).toBe('卵')
  })
})

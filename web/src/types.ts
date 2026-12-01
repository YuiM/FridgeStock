export type StorageLocation = 'fridge' | 'freezer' | 'vegetable' | 'pantry'

export const LOCATIONS: { value: StorageLocation; label: string }[] = [
  { value: 'fridge', label: '冷蔵' },
  { value: 'freezer', label: '冷凍' },
  { value: 'vegetable', label: '野菜室' },
  { value: 'pantry', label: '常温' },
]

export const CATEGORIES: { key: string; label: string; emoji: string }[] = [
  { key: 'vegetable', label: '野菜', emoji: '🥬' },
  { key: 'fruit', label: '果物', emoji: '🍎' },
  { key: 'meat', label: '肉', emoji: '🥩' },
  { key: 'fish', label: '魚', emoji: '🐟' },
  { key: 'dairy', label: '乳製品', emoji: '🥛' },
  { key: 'egg', label: '卵', emoji: '🥚' },
  { key: 'drink', label: '飲み物', emoji: '🧃' },
  { key: 'seasoning', label: '調味料', emoji: '🧂' },
  { key: 'prepared', label: '惣菜・作り置き', emoji: '🍱' },
  { key: 'frozen', label: '冷凍食品', emoji: '🧊' },
  { key: 'other', label: 'その他', emoji: '📦' },
]

export interface Item {
  id: string
  name: string
  category: string
  quantity: number
  unit: string
  location: StorageLocation
  /** YYYY-MM-DD */
  expiry_date: string | null
  note: string | null
  created_at: string
  updated_at: string
}

export interface ItemInput {
  name: string
  category: string
  quantity: number
  unit: string
  location: StorageLocation
  expiry_date: string | null
  note: string | null
}

export interface Summary {
  total: number
  expired: number
  expiring_soon: number
  by_location: { location: StorageLocation; count: number }[]
}

export interface Household {
  id: string
  name: string
  /** XXXX-XXXX */
  invite_code: string
  device_count: number
}

/** 家族の作成・参加の結果 */
export interface HouseholdSession {
  household: Household
  token: string
}

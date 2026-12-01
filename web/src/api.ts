import type { Item, ItemInput, StorageLocation, Summary } from './types'

export const API_BASE_URL: string =
  import.meta.env.VITE_API_BASE_URL ?? 'http://localhost:8080'

export class ApiError extends Error {
  readonly status?: number
  constructor(message: string, status?: number) {
    super(message)
    this.status = status
  }
}

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  let res: Response
  try {
    res = await fetch(`${API_BASE_URL}${path}`, {
      ...init,
      headers: init?.body ? { 'content-type': 'application/json' } : undefined,
    })
  } catch {
    throw new ApiError(`サーバーに接続できません（${API_BASE_URL}）`)
  }
  const text = await res.text()
  if (!res.ok) {
    let message = `エラーが発生しました（${res.status}）`
    try {
      const body = JSON.parse(text)
      if (typeof body?.error === 'string') message = body.error
    } catch {
      /* 本文が JSON でなければ既定メッセージ */
    }
    throw new ApiError(message, res.status)
  }
  return (text ? JSON.parse(text) : null) as T
}

export interface ListParams {
  location?: StorageLocation
  q?: string
  expiringWithinDays?: number
}

export const api = {
  listItems(params: ListParams = {}): Promise<Item[]> {
    const qs = new URLSearchParams()
    if (params.location) qs.set('location', params.location)
    if (params.q?.trim()) qs.set('q', params.q.trim())
    if (params.expiringWithinDays != null)
      qs.set('expiring_within_days', String(params.expiringWithinDays))
    const query = qs.toString()
    return request<Item[]>(`/api/items${query ? `?${query}` : ''}`)
  },
  summary(soonDays = 3): Promise<Summary> {
    return request<Summary>(`/api/summary?soon_days=${soonDays}`)
  },
  createItem(input: ItemInput): Promise<Item> {
    return request<Item>('/api/items', { method: 'POST', body: JSON.stringify(input) })
  },
  updateItem(id: string, input: Partial<ItemInput>): Promise<Item> {
    return request<Item>(`/api/items/${id}`, { method: 'PATCH', body: JSON.stringify(input) })
  },
  deleteItem(id: string): Promise<void> {
    return request<void>(`/api/items/${id}`, { method: 'DELETE' })
  },
  /** 使い切ったら null */
  consumeItem(id: string, amount: number): Promise<Item | null> {
    return request<Item | null>(`/api/items/${id}/consume`, {
      method: 'POST',
      body: JSON.stringify({ amount }),
    })
  },
}

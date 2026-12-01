import { useEffect, useRef, useState } from 'react'
import type { Household } from '../types'

interface Props {
  household: Household | null
  onClose: () => void
  onRegenerate: () => Promise<void>
  onLeave: () => Promise<void>
}

/** 家族の情報: 招待コードの共有・作り直し、このブラウザで抜ける */
export function HouseholdDialog({ household, onClose, onRegenerate, onLeave }: Props) {
  const dialogRef = useRef<HTMLDialogElement>(null)
  const [message, setMessage] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    const dialog = dialogRef.current
    if (dialog && !dialog.open) dialog.showModal?.()
  }, [])

  async function run(action: () => Promise<void>, done?: string) {
    setBusy(true)
    setMessage(null)
    try {
      await action()
      if (done) setMessage(done)
    } catch (e) {
      setMessage(e instanceof Error ? e.message : 'うまくいきませんでした')
    } finally {
      setBusy(false)
    }
  }

  async function copy() {
    if (!household) return
    try {
      await navigator.clipboard.writeText(household.invite_code)
      setMessage('招待コードをコピーしました')
    } catch {
      setMessage('コピーできませんでした。コードを手で写してください')
    }
  }

  function regenerate() {
    if (!window.confirm('招待コードを作り直しますか？\n今のコードでは参加できなくなります（参加済みの端末はそのまま）。')) return
    run(onRegenerate, '新しい招待コードを発行しました')
  }

  function leave() {
    if (!window.confirm('このブラウザで家族から抜けますか？\n在庫データは家族のもとに残ります。もう一度参加するには招待コードが必要です。')) return
    run(onLeave)
  }

  return (
    <dialog
      ref={dialogRef}
      className="dialog"
      aria-labelledby="household-title"
      onCancel={(e) => {
        e.preventDefault()
        onClose()
      }}
    >
      <div className="dialog-body">
        <h2 id="household-title">家族</h2>
        {household ? (
          <>
            <p className="household-name">{household.name}</p>
            <p className="muted">参加している端末: {household.device_count}台</p>

            <div className="invite">
              <span className="muted">招待コード</span>
              <output className="invite-code" aria-label="招待コード">
                {household.invite_code}
              </output>
              <p className="muted">家族のアプリで「招待コードで参加」を選び、このコードを入力してもらいます。</p>
              <button type="button" className="btn btn-primary" onClick={copy}>
                コピー
              </button>
            </div>

            {message && (
              <p className="household-message" role="status">
                {message}
              </p>
            )}

            <div className="household-actions">
              <button type="button" className="link-btn" disabled={busy} onClick={regenerate}>
                招待コードを作り直す
              </button>
              <button type="button" className="link-btn danger" disabled={busy} onClick={leave}>
                このブラウザで家族から抜ける
              </button>
            </div>
          </>
        ) : (
          <p className="muted">読み込み中…</p>
        )}
        <div className="dialog-actions">
          <button type="button" className="btn" onClick={onClose}>
            閉じる
          </button>
        </div>
      </div>
    </dialog>
  )
}

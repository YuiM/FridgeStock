import { useState, type FormEvent } from 'react'
import type { HouseholdSession } from '../types'

interface Props {
  onCreate: (name: string) => Promise<HouseholdSession>
  onJoin: (code: string) => Promise<HouseholdSession>
}

/** 最初の画面: 家族を作る or 招待コードで参加する */
export function Onboarding({ onCreate, onJoin }: Props) {
  const [name, setName] = useState('')
  const [code, setCode] = useState('')
  const [error, setError] = useState<{ form: 'create' | 'join'; message: string } | null>(null)
  const [busy, setBusy] = useState(false)

  async function submit(form: 'create' | 'join', e: FormEvent) {
    e.preventDefault()
    const value = form === 'create' ? name.trim() : code.trim()
    if (!value) {
      setError({
        form,
        message: form === 'create' ? '家族の名前を入力してください' : '招待コードを入力してください',
      })
      return
    }
    setBusy(true)
    setError(null)
    try {
      await (form === 'create' ? onCreate(value) : onJoin(value))
    } catch (err) {
      setError({ form, message: err instanceof Error ? err.message : 'うまくいきませんでした' })
      setBusy(false)
    }
  }

  return (
    <div className="app onboarding">
      <header className="onboarding-hero">
        <div className="onboarding-icon" aria-hidden>
          🧊
        </div>
        <h1>FridgeStock</h1>
        <p>
          冷蔵庫の在庫を家族で共有します。
          <br />
          はじめに家族を作るか、招待コードで参加してください。
        </p>
      </header>

      <div className="onboarding-cards">
        <form className="card" onSubmit={(e) => submit('create', e)} noValidate>
          <h2>家族を作る</h2>
          <p className="muted">作ると招待コードが発行されます。家族にコードを伝えて参加してもらいましょう。</p>
          <label className="field">
            <span>家族の名前</span>
            <input
              value={name}
              maxLength={50}
              placeholder="例: 森家"
              onChange={(e) => setName(e.target.value)}
            />
          </label>
          {error?.form === 'create' && (
            <p className="form-error" role="alert">
              {error.message}
            </p>
          )}
          <button type="submit" className="btn btn-primary" disabled={busy}>
            家族を作る
          </button>
        </form>

        <form className="card" onSubmit={(e) => submit('join', e)} noValidate>
          <h2>招待コードで参加</h2>
          <p className="muted">家族から受け取った 8 文字のコードを入力します。</p>
          <label className="field">
            <span>招待コード</span>
            <input
              className="code-input"
              value={code}
              placeholder="XXXX-XXXX"
              autoComplete="off"
              autoCapitalize="characters"
              spellCheck={false}
              maxLength={12}
              onChange={(e) => setCode(e.target.value.toUpperCase())}
            />
          </label>
          {error?.form === 'join' && (
            <p className="form-error" role="alert">
              {error.message}
            </p>
          )}
          <button type="submit" className="btn" disabled={busy}>
            参加する
          </button>
        </form>
      </div>
    </div>
  )
}

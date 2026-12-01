import { useCallback, useEffect, useState } from 'react'
import { api, ApiError, getToken, setToken } from './api'
import { HouseholdDialog } from './components/HouseholdDialog'
import { Onboarding } from './components/Onboarding'
import { Inventory } from './Inventory'
import type { Household, HouseholdSession } from './types'

/** 家族に参加しているかで、最初の画面と在庫画面を切り替える */
export default function App() {
  const [token, setTokenState] = useState<string | null>(() => getToken())
  const [household, setHousehold] = useState<Household | null>(null)
  const [showHousehold, setShowHousehold] = useState(false)

  const signOut = useCallback(() => {
    setToken(null)
    setTokenState(null)
    setHousehold(null)
    setShowHousehold(false)
  }, [])

  const signIn = useCallback((session: HouseholdSession) => {
    setToken(session.token)
    setTokenState(session.token)
    setHousehold(session.household)
    return session
  }, [])

  // 保存済みトークンで開いたときは家族情報を取りに行く
  useEffect(() => {
    if (!token || household) return
    let cancelled = false
    api
      .household()
      .then((h) => !cancelled && setHousehold(h))
      .catch((e) => {
        if (!cancelled && e instanceof ApiError && e.status === 401) signOut()
      })
    return () => {
      cancelled = true
    }
  }, [token, household, signOut])

  if (!token) {
    return (
      <Onboarding
        onCreate={async (name) => signIn(await api.createHousehold(name))}
        onJoin={async (code) => signIn(await api.joinHousehold(code))}
      />
    )
  }

  return (
    <>
      <Inventory
        key={token}
        household={household}
        onOpenHousehold={() => {
          setShowHousehold(true)
          // 参加端末数などを最新に
          api.household().then(setHousehold, () => {})
        }}
        onUnauthorized={signOut}
      />
      {showHousehold && (
        <HouseholdDialog
          household={household}
          onClose={() => setShowHousehold(false)}
          onRegenerate={async () => setHousehold(await api.regenerateInviteCode())}
          onLeave={async () => {
            try {
              await api.leaveHousehold()
            } catch (e) {
              if (!(e instanceof ApiError && e.status === 401)) throw e
            }
            signOut()
          }}
        />
      )}
    </>
  )
}

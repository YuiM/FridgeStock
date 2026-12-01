import { LOCATIONS, type Summary } from '../types'

interface Props {
  summary: Summary | null
  onShowSoon: () => void
}

export function SummaryCards({ summary, onShowSoon }: Props) {
  const count = (loc: string) =>
    summary?.by_location.find((b) => b.location === loc)?.count ?? 0
  return (
    <section className="summary" aria-label="在庫サマリー">
      <div className="stat">
        <span className="stat-value">{summary?.total ?? '–'}</span>
        <span className="stat-label">在庫</span>
      </div>
      <button type="button" className="stat stat-soon" onClick={onShowSoon}>
        <span className="stat-value">{summary?.expiring_soon ?? '–'}</span>
        <span className="stat-label">3日以内</span>
      </button>
      <button type="button" className="stat stat-expired" onClick={onShowSoon}>
        <span className="stat-value">{summary?.expired ?? '–'}</span>
        <span className="stat-label">期限切れ</span>
      </button>
      <div className="stat stat-locations">
        {LOCATIONS.map((l) => (
          <span key={l.value}>
            {l.label} <strong>{summary ? count(l.value) : '–'}</strong>
          </span>
        ))}
      </div>
    </section>
  )
}

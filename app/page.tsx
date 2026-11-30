import Link from 'next/link'
import { t } from '@/lib/i18n'

export default function Home() {
  return (
    <main className="mx-auto flex min-h-screen max-w-xl flex-col items-start justify-center gap-5 px-6">
      <h1 className="text-4xl font-extrabold" style={{ fontFamily: 'var(--font-almarai)' }}>{t('ar', 'reg.title')}</h1>
      <p className="text-ink/70">{t('ar', 'reg.subtitle')}</p>
      <Link href="/register" className="rounded-lg bg-signal px-6 py-3 font-extrabold text-white">{t('ar', 'reg.submit')}</Link>
    </main>
  )
}

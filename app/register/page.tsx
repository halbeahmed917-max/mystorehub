'use client'

import { useEffect, useMemo, useState } from 'react'
import { AnimatePresence, motion } from 'framer-motion'
import { createClient } from '@/lib/supabase/client'
import { t, dirOf, type Lang, type Key } from '@/lib/i18n'
import { THEMES, THEME_IDS, type ThemeId } from '@/lib/themes'

const ROOT = process.env.NEXT_PUBLIC_ROOT_DOMAIN ?? 'localhost:3000'
const SLUG_RE = /^[a-z0-9][a-z0-9-]{1,28}[a-z0-9]$/
const SWATCHES = ['#0F766E', '#1D4ED8', '#B91C1C', '#7C3AED', '#C2410C', '#111827']
const THEME_LABEL: Record<ThemeId, { ar: string; en: string }> = {
  classic: { ar: 'كلاسيك', en: 'Classic' },
  modern: { ar: 'عصري', en: 'Modern' },
  luxury: { ar: 'فاخر', en: 'Luxury' },
  youth: { ar: 'شبابي', en: 'Youth' },
  minimal: { ar: 'مينيمال', en: 'Minimal' },
}

function slugify(v: string) {
  return v
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 30)
}

function shopUrl(slug: string) {
  const proto = ROOT.startsWith('localhost') ? 'http' : 'https'
  return `${proto}://${slug || 'your-store'}.${ROOT}`
}

type SlugState = 'idle' | 'checking' | 'ok' | 'taken' | 'invalid'

export default function RegisterPage() {
  const supabase = useMemo(() => createClient(), [])

  const [lang, setLang] = useState<Lang>('ar')
  const tr = (k: Key) => t(lang, k)

  const [name, setName] = useState('')
  const [slug, setSlug] = useState('')
  const [slugEdited, setSlugEdited] = useState(false)
  const [slugState, setSlugState] = useState<SlugState>('idle')
  const [whatsapp, setWhatsapp] = useState('')
  const [theme, setTheme] = useState<ThemeId>('classic')
  const [color, setColor] = useState(SWATCHES[0])

  const [userEmail, setUserEmail] = useState<string | null>(null)
  const [hasAccount, setHasAccount] = useState(false)
  const [fullName, setFullName] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')

  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<Key | null>(null)
  const [needsConfirm, setNeedsConfirm] = useState(false)
  const [doneUrl, setDoneUrl] = useState<string | null>(null)

  // existing session?
  useEffect(() => {
    supabase.auth.getUser().then(({ data }) => setUserEmail(data.user?.email ?? null))
  }, [supabase])

  // auto-suggest slug from the store name until the user edits it
  useEffect(() => {
    if (!slugEdited) setSlug(slugify(name))
  }, [name, slugEdited])

  // debounced availability check
  useEffect(() => {
    if (!slug) return setSlugState('idle')
    if (!SLUG_RE.test(slug)) return setSlugState('invalid')
    setSlugState('checking')
    const id = setTimeout(async () => {
      const { data, error } = await supabase.rpc('is_slug_available', { p_slug: slug })
      setSlugState(error ? 'invalid' : data ? 'ok' : 'taken')
    }, 400)
    return () => clearTimeout(id)
  }, [slug, supabase])

  const canSubmit =
    !loading &&
    name.trim().length >= 2 &&
    slugState === 'ok' &&
    (userEmail || (email && password.length >= 8 && (hasAccount || fullName.trim().length >= 2)))

  async function submit(e: React.MouseEvent) {
    e.preventDefault()
    if (!canSubmit) return
    setLoading(true)
    setError(null)
    try {
      if (!userEmail) {
        if (hasAccount) {
          const { error } = await supabase.auth.signInWithPassword({ email, password })
          if (error) throw error
        } else {
          const { data, error } = await supabase.auth.signUp({
            email,
            password,
            options: { data: { full_name: fullName.trim() } },
          })
          if (error) throw error
          if (data.user && data.user.identities?.length === 0) throw new Error('account_exists')
          if (!data.session) {
            setNeedsConfirm(true) // project has "Confirm email" enabled
            return
          }
        }
      }

      const { error } = await supabase.rpc('create_shop', {
        p_name: name.trim(),
        p_slug: slug,
        p_whatsapp: whatsapp.replace(/[^\d+]/g, '') || null,
        p_theme: theme,
        p_primary_color: color,
        p_currency: 'SDG',
        p_lang: lang,
      })
      if (error) throw error
      setDoneUrl(shopUrl(slug))
    } catch (err) {
      const msg = err instanceof Error ? err.message : ''
      const code = (['not_authenticated', 'invalid_name', 'invalid_slug', 'reserved_slug', 'slug_taken', 'shop_limit', 'account_exists'] as const).find((c) => msg.includes(c))
      setError(code ? (`err.${code}` as Key) : 'err.generic')
    } finally {
      setLoading(false)
    }
  }

  const dir = dirOf(lang)
  const tokens = THEMES[theme]
  const field = 'w-full rounded-lg border border-line bg-white px-3.5 py-2.5 text-[15px] outline-none transition focus:border-signal'
  const label = 'mb-1.5 block text-sm font-bold text-ink'

  return (
    <div dir={dir} lang={lang} className="min-h-screen">
      <header className="mx-auto flex max-w-6xl items-center justify-between px-5 py-4">
        <span className="font-extrabold tracking-tight" style={{ fontFamily: 'var(--font-almarai)' }}>
          {tr('brand')}
        </span>
        <button
          type="button"
          onClick={() => setLang(lang === 'ar' ? 'en' : 'ar')}
          className="rounded-full border border-line bg-white px-4 py-1.5 text-sm font-bold"
        >
          {tr('lang.switch')}
        </button>
      </header>

      <main className="mx-auto grid max-w-6xl gap-8 px-5 pb-16 pt-4 lg:grid-cols-[1.1fr_0.9fr]">
        {/* ---------- form ---------- */}
        <section>
          <h1 className="text-3xl font-extrabold leading-tight sm:text-4xl" style={{ fontFamily: 'var(--font-almarai)' }}>
            {tr('reg.title')}
          </h1>
          <p className="mt-2 max-w-md text-[15px] text-ink/70">{tr('reg.subtitle')}</p>

          <AnimatePresence mode="wait">
            {doneUrl || needsConfirm ? (
              <motion.div
                key="done"
                initial={{ opacity: 0, y: 12 }}
                animate={{ opacity: 1, y: 0 }}
                className="mt-8 rounded-2xl border border-line bg-white p-6"
              >
                <h2 className="text-xl font-extrabold">{tr(doneUrl ? 'reg.doneTitle' : 'reg.confirmTitle')}</h2>
                <p className="mt-2 text-[15px] leading-7 text-ink/75">{tr(doneUrl ? 'reg.doneBody' : 'reg.confirmBody')}</p>
                {doneUrl && (
                  <p dir="ltr" className="mt-4 rounded-lg bg-paper px-4 py-3 font-mono text-sm font-bold" style={{ color }}>
                    {doneUrl}
                  </p>
                )}
              </motion.div>
            ) : (
              <motion.form key="form" className="mt-8 space-y-6" exit={{ opacity: 0 }} onSubmit={(e) => e.preventDefault()}>
                <div>
                  <label className={label} htmlFor="name">{tr('reg.shopName')}</label>
                  <input id="name" className={field} value={name} onChange={(e) => setName(e.target.value)} maxLength={60} autoComplete="organization" />
                </div>

                <div>
                  <label className={label} htmlFor="slug">{tr('reg.slug')}</label>
                  <div dir="ltr" className="flex items-center overflow-hidden rounded-lg border border-line bg-white focus-within:border-signal">
                    <input
                      id="slug"
                      value={slug}
                      onChange={(e) => { setSlugEdited(true); setSlug(e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, '')) }}
                      className="min-w-0 flex-1 bg-transparent px-3.5 py-2.5 text-[15px] outline-none"
                      placeholder="your-store"
                      maxLength={30}
                      autoCapitalize="none"
                      autoCorrect="off"
                    />
                    <span className="bg-paper px-3 py-2.5 text-sm text-ink/60">.{ROOT}</span>
                  </div>
                  <p
                    className={`mt-1.5 text-[13px] ${slugState === 'ok' ? 'text-signal' : slugState === 'taken' || slugState === 'invalid' ? 'text-red-700' : 'text-ink/60'}`}
                    aria-live="polite"
                  >
                    {slugState === 'checking' && tr('reg.slugChecking')}
                    {slugState === 'ok' && tr('reg.slugOk')}
                    {slugState === 'taken' && tr('reg.slugTaken')}
                    {slugState === 'invalid' && tr('reg.slugInvalid')}
                    {(slugState === 'idle') && tr('reg.slugHint')}
                  </p>
                </div>

                <div>
                  <label className={label} htmlFor="wa">{tr('reg.whatsapp')}</label>
                  <input id="wa" dir="ltr" inputMode="tel" className={field} value={whatsapp} onChange={(e) => setWhatsapp(e.target.value)} placeholder="+249912345678" />
                </div>

                <fieldset>
                  <legend className={label}>{tr('reg.theme')}</legend>
                  <div className="flex flex-wrap gap-2">
                    {THEME_IDS.map((id) => (
                      <button
                        key={id}
                        type="button"
                        onClick={() => setTheme(id)}
                        aria-pressed={theme === id}
                        className={`px-4 py-2 text-sm font-bold transition ${theme === id ? 'text-white' : 'bg-white text-ink'}`}
                        style={{
                          borderRadius: THEMES[id].radius === '0px' ? '4px' : THEMES[id].radius,
                          border: `1px solid ${theme === id ? color : '#D5DEDA'}`,
                          background: theme === id ? color : undefined,
                        }}
                      >
                        {THEME_LABEL[id][lang]}
                      </button>
                    ))}
                  </div>
                </fieldset>

                <fieldset>
                  <legend className={label}>{tr('reg.color')}</legend>
                  <div className="flex flex-wrap items-center gap-2.5">
                    {SWATCHES.map((c) => (
                      <button
                        key={c}
                        type="button"
                        aria-label={c}
                        aria-pressed={color === c}
                        onClick={() => setColor(c)}
                        className="h-9 w-9 rounded-full transition"
                        style={{ background: c, outline: color === c ? `3px solid ${c}` : 'none', outlineOffset: 2 }}
                      />
                    ))}
                    <input type="color" aria-label={tr('reg.color')} value={color} onChange={(e) => setColor(e.target.value.toUpperCase())} className="h-9 w-12 cursor-pointer rounded border border-line bg-white p-0.5" />
                  </div>
                </fieldset>

                <div className="space-y-4 rounded-2xl border border-line bg-white p-5">
                  <h2 className="text-base font-extrabold">{tr('reg.account')}</h2>
                  {userEmail ? (
                    <p className="text-sm text-ink/75">{tr('reg.signedInAs')} <span dir="ltr" className="font-bold">{userEmail}</span></p>
                  ) : (
                    <>
                      {!hasAccount && (
                        <div>
                          <label className={label} htmlFor="fn">{tr('reg.fullName')}</label>
                          <input id="fn" className={field} value={fullName} onChange={(e) => setFullName(e.target.value)} autoComplete="name" />
                        </div>
                      )}
                      <div>
                        <label className={label} htmlFor="em">{tr('reg.email')}</label>
                        <input id="em" type="email" dir="ltr" className={field} value={email} onChange={(e) => setEmail(e.target.value)} autoComplete="email" />
                      </div>
                      <div>
                        <label className={label} htmlFor="pw">{tr('reg.password')}</label>
                        <input id="pw" type="password" dir="ltr" className={field} value={password} onChange={(e) => setPassword(e.target.value)} autoComplete={hasAccount ? 'current-password' : 'new-password'} />
                      </div>
                      <button type="button" onClick={() => setHasAccount(!hasAccount)} className="text-sm font-bold underline underline-offset-4" style={{ color }}>
                        {tr(hasAccount ? 'reg.noAccount' : 'reg.haveAccount')}
                      </button>
                    </>
                  )}
                </div>

                {error && (
                  <p role="alert" className="rounded-lg bg-red-50 px-4 py-3 text-sm font-bold text-red-800">{tr(error)}</p>
                )}

                <button
                  type="submit"
                  onClick={submit}
                  disabled={!canSubmit}
                  className="w-full py-3.5 text-base font-extrabold text-white transition disabled:opacity-40"
                  style={{ background: color, borderRadius: tokens.radius === '0px' ? '6px' : tokens.radius }}
                >
                  {loading ? tr('reg.submitting') : tr('reg.submit')}
                </button>
              </motion.form>
            )}
          </AnimatePresence>
        </section>

        {/* ---------- live preview ---------- */}
        <aside className="lg:sticky lg:top-6 lg:self-start" aria-label={tr('reg.previewLabel')}>
          <p className="mb-2 text-sm font-bold text-ink/60">{tr('reg.previewLabel')}</p>
          <div className="overflow-hidden border border-line bg-white shadow-sm" style={{ borderRadius: '18px' }}>
            <div dir="ltr" className="flex items-center gap-2 border-b border-line bg-paper px-4 py-2.5">
              <span className="h-2.5 w-2.5 rounded-full bg-line" /><span className="h-2.5 w-2.5 rounded-full bg-line" /><span className="h-2.5 w-2.5 rounded-full bg-line" />
              <span className="ms-3 truncate rounded bg-white px-3 py-1 font-mono text-xs text-ink/70">{shopUrl(slug).replace(/^https?:\/\//, '')}</span>
            </div>

            <div style={{ background: tokens.header === 'dark' ? '#14181A' : tokens.header === 'light' ? '#fff' : color }} className="flex items-center gap-3 px-5 py-3.5">
              <span className="grid h-9 w-9 place-items-center text-base font-extrabold" style={{ background: tokens.header === 'solid' ? '#ffffff33' : color, color: '#fff', borderRadius: tokens.radius === '0px' ? '4px' : tokens.radius }}>
                {(name.trim()[0] ?? '؟').toUpperCase()}
              </span>
              <span className="font-extrabold" style={{ color: tokens.header === 'light' ? '#12211C' : '#fff' }}>
                {name.trim() || tr('reg.previewName')}
              </span>
            </div>

            <div className={`px-5 py-8 ${tokens.heroAlign === 'center' ? 'text-center' : 'text-start'}`} style={{ background: `${color}14` }}>
              <p className="text-2xl font-extrabold leading-snug" style={{ fontFamily: 'var(--font-almarai)' }}>{name.trim() || tr('reg.previewName')}</p>
              <span className="mt-4 inline-block px-5 py-2 text-sm font-bold text-white" style={{ background: color, borderRadius: tokens.radius === '0px' ? '4px' : tokens.radius }}>
                {tr('reg.previewCta')}
              </span>
            </div>

            <div className="grid grid-cols-3 gap-3 p-5">
              {[0, 1, 2].map((i) => (
                <div key={i} className="p-2" style={{ borderRadius: tokens.radius, border: tokens.card === 'outline' ? '1px solid #D5DEDA' : 'none', background: tokens.card === 'flat' ? '#F3F6F4' : '#fff', boxShadow: tokens.card === 'shadow' ? '0 1px 6px #0000001a' : 'none' }}>
                  <div className="aspect-square" style={{ background: `${color}${['22', '33', '44'][i]}`, borderRadius: `calc(${tokens.radius} * 0.6)` }} />
                  <div className="mt-2 h-2 w-3/4 rounded bg-ink/15" />
                  <div className="mt-1.5 h-2 w-1/3 rounded" style={{ background: color }} />
                </div>
              ))}
            </div>
          </div>
        </aside>
      </main>
    </div>
  )
}

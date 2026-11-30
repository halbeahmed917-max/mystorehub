import { cache } from 'react'
import type { Metadata } from 'next'
import { notFound } from 'next/navigation'
import { createClient } from '@/lib/supabase/server'
import { t, dirOf, type Lang } from '@/lib/i18n'
import { THEMES, FONT_VAR, type ThemeId } from '@/lib/themes'

export const dynamic = 'force-dynamic' // tenant data changes often; cache per-shop later

interface Shop {
  id: string; slug: string; name: string; status: 'pending' | 'active' | 'suspended' | 'expired'
  theme: ThemeId; logo_url: string | null; banner_url: string | null
  primary_color: string; secondary_color: string; font: string
  whatsapp_number: string | null; address: string | null; google_maps_url: string | null
  currency: string; default_lang: Lang
}
interface Product {
  id: string; name: string; name_en: string | null; price: number; compare_at_price: number | null
  stock_qty: number; track_stock: boolean; is_featured: boolean
  product_images: { url: string; sort_order: number }[]
}
interface Category { id: string; name: string; name_en: string | null }

const getShop = cache(async (key: string): Promise<Shop | null> => {
  const supabase = createClient()
  const { data } = await supabase.rpc('get_shop_public', { p_key: decodeURIComponent(key) })
  return ((data as Shop[] | null)?.[0]) ?? null
})

export async function generateMetadata({ params }: { params: { tenant: string } }): Promise<Metadata> {
  const shop = await getShop(params.tenant)
  return { title: shop?.name ?? 'MyStore Hub', icons: shop?.logo_url ? { icon: shop.logo_url } : undefined }
}

export default async function Storefront({
  params, searchParams,
}: { params: { tenant: string }; searchParams: { lang?: string } }) {
  const shop = await getShop(params.tenant)
  if (!shop) notFound()

  const lang: Lang = searchParams.lang === 'en' ? 'en' : searchParams.lang === 'ar' ? 'ar' : shop.default_lang
  const dir = dirOf(lang)
  const theme = THEMES[shop.theme] ?? THEMES.classic
  const color = shop.primary_color
  const font = FONT_VAR[shop.font] ?? FONT_VAR.cairo

  // ---- shop not live: pending review / paused (expired or suspended) ----
  if (shop.status !== 'active') {
    const pending = shop.status === 'pending'
    return (
      <main dir={dir} className="grid min-h-screen place-items-center px-6 text-center" style={{ fontFamily: font }}>
        <div className="max-w-sm">
          <div className="mx-auto mb-5 grid h-16 w-16 place-items-center rounded-2xl text-2xl font-extrabold text-white" style={{ background: color }}>
            {shop.logo_url ? /* eslint-disable-next-line @next/next/no-img-element */ <img src={shop.logo_url} alt="" className="h-full w-full rounded-2xl object-cover" /> : shop.name[0]}
          </div>
          <h1 className="text-2xl font-extrabold">{pending ? t(lang, 'shop.pendingTitle') : t(lang, 'shop.pausedTitle')}</h1>
          <p className="mt-2 text-ink/70">{pending ? t(lang, 'shop.pendingBody') : t(lang, 'shop.pausedBody')}</p>
          <p className="mt-6 font-bold">{shop.name}</p>
        </div>
      </main>
    )
  }

  // ---- live storefront ----
  const supabase = createClient()
  const [{ data: cats }, { data: prods }] = await Promise.all([
    supabase.from('categories').select('id,name,name_en').eq('shop_id', shop.id).eq('is_active', true).order('sort_order').limit(20),
    supabase
      .from('products')
      .select('id,name,name_en,price,compare_at_price,stock_qty,track_stock,is_featured,product_images(url,sort_order)')
      .eq('shop_id', shop.id).eq('is_active', true)
      .order('is_featured', { ascending: false }).order('created_at', { ascending: false }).limit(24),
  ])
  const categories = (cats ?? []) as Category[]
  const products = (prods ?? []) as unknown as Product[]
  const onSale = products.filter((p) => p.compare_at_price && p.compare_at_price > p.price)

  const money = new Intl.NumberFormat(lang === 'ar' ? 'ar-EG' : 'en-US', { maximumFractionDigits: 2 })
  const pname = (p: { name: string; name_en: string | null }) => (lang === 'en' && p.name_en ? p.name_en : p.name)
  const other = lang === 'ar' ? 'en' : 'ar'
  const waDigits = shop.whatsapp_number?.replace(/\D/g, '')
  const waLink = waDigits ? `https://wa.me/${waDigits}?text=${encodeURIComponent(t(lang, 'shop.whatsappMsg', { shop: shop.name }))}` : null
  const r = theme.radius
  const headerBg = theme.header === 'dark' ? '#14181A' : theme.header === 'light' ? '#FFFFFF' : color
  const headerFg = theme.header === 'light' ? '#12211C' : '#FFFFFF'

  const Card = ({ p }: { p: Product }) => {
    const img = [...(p.product_images ?? [])].sort((a, b) => a.sort_order - b.sort_order)[0]?.url
    const sale = p.compare_at_price && p.compare_at_price > p.price
    const pct = sale ? Math.round((1 - p.price / p.compare_at_price!) * 100) : 0
    const out = p.track_stock && p.stock_qty <= 0
    return (
      <article
        className="relative overflow-hidden bg-white p-2.5"
        style={{ borderRadius: r, border: theme.card === 'outline' ? '1px solid #D5DEDA' : 'none', background: theme.card === 'flat' ? '#EEF2F0' : '#fff', boxShadow: theme.card === 'shadow' ? '0 1px 8px #0000001a' : 'none' }}
      >
        <div className="relative aspect-square overflow-hidden bg-paper" style={{ borderRadius: `calc(${r} * 0.7)` }}>
          {img /* eslint-disable-next-line @next/next/no-img-element */ ? <img src={img} alt={pname(p)} loading="lazy" className="h-full w-full object-cover" /> : <div className="h-full w-full" style={{ background: `${color}22` }} />}
          {sale && <span className="absolute start-2 top-2 rounded px-2 py-0.5 text-xs font-extrabold text-white" style={{ background: shop.secondary_color, color: '#12211C' }}>{pct}% {t(lang, 'shop.off')}</span>}
          {out && <span className="absolute inset-x-0 bottom-0 bg-ink/80 py-1 text-center text-xs font-bold text-white">{t(lang, 'shop.outOfStock')}</span>}
        </div>
        <h3 className="mt-2 line-clamp-2 min-h-[2.6em] text-sm font-bold leading-snug">{pname(p)}</h3>
        <p className="mt-1 flex items-baseline gap-2">
          <span className="font-extrabold" style={{ color }}>{money.format(p.price)} <small className="text-xs">{shop.currency}</small></span>
          {sale && <s className="text-xs text-ink/50">{money.format(p.compare_at_price!)}</s>}
        </p>
      </article>
    )
  }

  return (
    <div dir={dir} lang={lang} className="min-h-screen" style={{ fontFamily: font }}>
      <header className="sticky top-0 z-20 flex items-center justify-between px-4 py-3 sm:px-8" style={{ background: headerBg, color: headerFg, borderBottom: theme.header === 'light' ? '1px solid #D5DEDA' : 'none' }}>
        <div className="flex items-center gap-3">
          <span className="grid h-10 w-10 place-items-center overflow-hidden text-lg font-extrabold" style={{ borderRadius: r === '0px' ? '4px' : r, background: theme.header === 'solid' ? '#ffffff30' : color, color: '#fff' }}>
            {shop.logo_url /* eslint-disable-next-line @next/next/no-img-element */ ? <img src={shop.logo_url} alt="" className="h-full w-full object-cover" /> : shop.name[0]}
          </span>
          <span className="text-lg font-extrabold">{shop.name}</span>
        </div>
        <a href={`?lang=${other}`} className="rounded-full border px-3.5 py-1 text-sm font-bold" style={{ borderColor: `${headerFg}55` }}>{t(lang, 'lang.switch')}</a>
      </header>

      <section
        className={`px-5 py-14 sm:px-10 sm:py-20 ${theme.heroAlign === 'center' ? 'text-center' : 'text-start'}`}
        style={{ background: shop.banner_url ? `linear-gradient(#0008,#0008), url(${shop.banner_url}) center/cover` : `${color}14`, color: shop.banner_url ? '#fff' : '#12211C' }}
      >
        <h1 className="text-3xl font-extrabold leading-tight sm:text-5xl">{shop.name}</h1>
        <a href="#products" className="mt-6 inline-block px-7 py-3 font-extrabold text-white" style={{ background: color, borderRadius: r === '0px' ? '4px' : r }}>{t(lang, 'shop.shopNow')}</a>
      </section>

      <main className="mx-auto max-w-6xl space-y-12 px-4 py-10 sm:px-8">
        {categories.length > 0 && (
          <section aria-label={t(lang, 'shop.categories')}>
            <h2 className="mb-3 text-xl font-extrabold">{t(lang, 'shop.categories')}</h2>
            <div className="flex gap-2 overflow-x-auto pb-1">
              {categories.map((c) => (
                <span key={c.id} className="shrink-0 border bg-white px-4 py-2 text-sm font-bold" style={{ borderColor: '#D5DEDA', borderRadius: r === '0px' ? '4px' : r }}>
                  {lang === 'en' && c.name_en ? c.name_en : c.name}
                </span>
              ))}
            </div>
          </section>
        )}

        {onSale.length > 0 && (
          <section>
            <h2 className="mb-3 text-xl font-extrabold">{t(lang, 'shop.offers')}</h2>
            <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">{onSale.slice(0, 4).map((p) => <Card key={p.id} p={p} />)}</div>
          </section>
        )}

        <section id="products">
          <h2 className="mb-3 text-xl font-extrabold">{t(lang, 'shop.featured')}</h2>
          {products.length === 0 ? (
            <p className="rounded-xl border border-dashed border-line bg-white p-8 text-center text-ink/60">{t(lang, 'shop.empty')}</p>
          ) : (
            <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">{products.map((p) => <Card key={p.id} p={p} />)}</div>
          )}
        </section>

        {(shop.address || shop.google_maps_url) && (
          <section className="border-t border-line pt-8">
            <h2 className="mb-2 text-xl font-extrabold">{t(lang, 'shop.visit')}</h2>
            {shop.address && <p className="text-ink/75">{shop.address}</p>}
            {shop.google_maps_url && <a href={shop.google_maps_url} target="_blank" rel="noopener noreferrer" className="mt-2 inline-block font-bold underline underline-offset-4" style={{ color }}>{t(lang, 'shop.openMap')}</a>}
          </section>
        )}
      </main>

      {waLink && (
        <a href={waLink} target="_blank" rel="noopener noreferrer" aria-label={t(lang, 'shop.whatsapp')}
           className="fixed bottom-5 end-5 z-30 grid h-14 w-14 place-items-center rounded-full text-white shadow-lg" style={{ background: '#25D366' }}>
          <svg viewBox="0 0 24 24" width="28" height="28" fill="currentColor" aria-hidden="true"><path d="M12.04 2a9.9 9.9 0 0 0-8.5 14.9L2 22l5.25-1.5A9.9 9.9 0 1 0 12.04 2Zm5.8 14.1c-.25.7-1.45 1.35-2 1.4-.5.05-1.15.07-1.85-.12a15 15 0 0 1-4.35-2.7 9.9 9.9 0 0 1-2.1-3c-.35-.9 0-1.7.4-2.15.35-.4.8-.5 1.05-.5h.4c.15 0 .3.02.45.4l.7 1.7c.05.15.1.3 0 .45l-.35.5c-.1.15-.2.3-.1.5.45.8 1.05 1.45 1.8 2 .65.5 1.3.75 1.5.85.2.1.35.1.5-.05l.65-.8c.15-.2.3-.15.5-.1l1.6.8c.2.1.35.15.4.25.05.15.05.7-.2 1.4Z"/></svg>
        </a>
      )}
    </div>
  )
}

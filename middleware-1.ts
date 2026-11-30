import { NextResponse, type NextRequest } from 'next/server'
import { createServerClient } from '@supabase/ssr'

/**
 * Subdomain routing for MyStore Hub
 *
 *  mystorehub.com / www.        -> platform pages (landing, /register, /login)
 *  admin.mystorehub.com         -> /superadmin/*  (platform owner dashboard)
 *  app.mystorehub.com           -> platform pages
 *  shopname.mystorehub.com      -> /sites/shopname/*   (storefront, /dashboard, /pos ...)
 *  www.customdomain.com         -> /sites/customdomain.com/*  (shop custom domain)
 *
 * Local dev: open http://shopname.localhost:3000  (NEXT_PUBLIC_ROOT_DOMAIN=localhost:3000)
 */

const ROOT = (process.env.NEXT_PUBLIC_ROOT_DOMAIN ?? 'localhost:3000').toLowerCase()
const ROOT_HOST = ROOT.split(':')[0]
const COOKIE_DOMAIN = process.env.NEXT_PUBLIC_COOKIE_DOMAIN || undefined

const PLATFORM_SUBDOMAINS = new Set(['www', 'app'])
const VALID_KEY = /^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$/

type Target =
  | { kind: 'platform' }
  | { kind: 'admin' }
  | { kind: 'tenant'; key: string }

function resolveTarget(hostname: string): Target {
  if (hostname === ROOT_HOST || hostname === `www.${ROOT_HOST}`) return { kind: 'platform' }
  if (hostname.endsWith('.vercel.app')) return { kind: 'platform' } // preview deployments

  if (hostname.endsWith(`.${ROOT_HOST}`)) {
    const sub = hostname.slice(0, -(ROOT_HOST.length + 1))
    if (sub === 'admin') return { kind: 'admin' }
    if (PLATFORM_SUBDOMAINS.has(sub) || sub.includes('.')) return { kind: 'platform' }
    return { kind: 'tenant', key: sub }
  }

  // anything else = a shop's custom domain
  return { kind: 'tenant', key: hostname.replace(/^www\./, '') }
}

export async function middleware(req: NextRequest) {
  const { pathname } = req.nextUrl
  const hostname = (req.headers.get('host') ?? '').split(':')[0].toLowerCase()

  // /sites and /superadmin are internal rewrite targets: never reachable directly
  if (pathname.startsWith('/sites') || pathname.startsWith('/superadmin')) {
    return new NextResponse('Not found', { status: 404 })
  }

  const target = resolveTarget(hostname)
  const headers = new Headers(req.headers)
  const url = req.nextUrl.clone()
  let response: NextResponse

  if (target.kind === 'tenant') {
    if (!VALID_KEY.test(target.key)) return new NextResponse('Not found', { status: 404 })
    headers.set('x-tenant-key', target.key)
    // API routes stay global; they read x-tenant-key to know the shop
    if (!pathname.startsWith('/api')) url.pathname = `/sites/${target.key}${pathname === '/' ? '' : pathname}`
    response = pathname.startsWith('/api')
      ? NextResponse.next({ request: { headers } })
      : NextResponse.rewrite(url, { request: { headers } })
  } else if (target.kind === 'admin') {
    url.pathname = `/superadmin${pathname === '/' ? '' : pathname}`
    response = pathname.startsWith('/api')
      ? NextResponse.next({ request: { headers } })
      : NextResponse.rewrite(url, { request: { headers } })
  } else {
    response = NextResponse.next({ request: { headers } })
  }

  // Keep the Supabase session fresh. Never let a failure here take the page down.
  const supaUrl = process.env.NEXT_PUBLIC_SUPABASE_URL
  const supaKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY
  if (supaUrl && supaKey) {
    try {
      const supabase = createServerClient(supaUrl, supaKey, {
        cookieOptions: COOKIE_DOMAIN ? { domain: COOKIE_DOMAIN } : undefined,
        cookies: {
          getAll: () => req.cookies.getAll(),
          setAll: (list) => list.forEach(({ name, value, options }) => response.cookies.set(name, value, options)),
        },
      })
      await supabase.auth.getUser()
    } catch {
      /* ignore: the page must still load */
    }
  }

  return response
}

export const config = {
  matcher: ['/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp|ico|glb|gltf|woff2?)$).*)'],
}

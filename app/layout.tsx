import type { Metadata } from 'next'
import { Cairo, Tajawal, Almarai } from 'next/font/google'
import './globals.css'

const cairo = Cairo({ subsets: ['arabic', 'latin'], variable: '--font-cairo', display: 'swap' })
const tajawal = Tajawal({ subsets: ['arabic', 'latin'], weight: ['400', '500', '700', '800'], variable: '--font-tajawal', display: 'swap' })
const almarai = Almarai({ subsets: ['arabic', 'latin'], weight: ['400', '700', '800'], variable: '--font-almarai', display: 'swap' })

export const metadata: Metadata = {
  title: 'MyStore Hub',
  description: 'منصة متاجر ونقاط بيع جاهزة بهويتك الخاصة',
}

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="ar" dir="rtl" className={`${cairo.variable} ${tajawal.variable} ${almarai.variable}`}>
      <body style={{ fontFamily: 'var(--font-tajawal), system-ui, sans-serif' }}>{children}</body>
    </html>
  )
}

// The 5 ready-made storefront themes. Shops pick one, then override colors/logo/banner.
export type ThemeId = 'classic' | 'modern' | 'luxury' | 'youth' | 'minimal'

export interface ThemeTokens {
  radius: string          // cards / buttons
  header: 'solid' | 'dark' | 'light'
  card: 'shadow' | 'outline' | 'flat'
  heroAlign: 'start' | 'center'
}

export const THEMES: Record<ThemeId, ThemeTokens> = {
  classic: { radius: '10px', header: 'solid', card: 'shadow',  heroAlign: 'start' },
  modern:  { radius: '18px', header: 'light', card: 'flat',    heroAlign: 'start' },
  luxury:  { radius: '2px',  header: 'dark',  card: 'outline', heroAlign: 'center' },
  youth:   { radius: '28px', header: 'solid', card: 'flat',    heroAlign: 'center' },
  minimal: { radius: '0px',  header: 'light', card: 'outline', heroAlign: 'start' },
}

export const THEME_IDS = Object.keys(THEMES) as ThemeId[]

export const FONT_VAR: Record<string, string> = {
  cairo: 'var(--font-cairo)',
  tajawal: 'var(--font-tajawal)',
  almarai: 'var(--font-almarai)',
}

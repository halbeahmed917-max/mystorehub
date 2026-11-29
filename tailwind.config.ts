import type { Config } from 'tailwindcss'

const config: Config = {
  content: ['./app/**/*.{ts,tsx}', './components/**/*.{ts,tsx}', './lib/**/*.{ts,tsx}'],
  theme: {
    extend: {
      colors: { ink: '#12211C', paper: '#F3F6F4', line: '#D5DEDA', signal: '#0F766E', saffron: '#F5B83D' },
    },
  },
  plugins: [],
}
export default config

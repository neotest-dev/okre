// @ts-check
import { defineConfig } from 'astro/config';
import { writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import tailwindcss from '@tailwindcss/vite';
import vercel from '@astrojs/vercel';

// Solo en desarrollo: permite que el panel /admin guarde src/data/menu.json
/** @type {{ name: string, apply: string, configureServer: (server: any) => void }} */
const guardarMenu = {
  name: 'guardar-menu',
  apply: 'serve',
  configureServer(/** @type {any} */ server) {
    server.middlewares.use('/__guardar-menu', (/** @type {any} */ req, /** @type {any} */ res) => {
      if (req.method !== 'POST') { res.statusCode = 405; return res.end(); }
      let body = '';
      req.on('data', (/** @type {any} */ c) => (body += c));
      req.on('end', () => {
        try {
          const json = JSON.stringify(JSON.parse(body), null, 2);
          writeFileSync(fileURLToPath(new URL('./src/data/menu.json', import.meta.url)), json + '\n', 'utf8');
          res.end('ok');
        } catch (e) {
          res.statusCode = 400;
          res.end('error');
        }
      });
    });
  },
};

// https://astro.build/config
export default defineConfig({
  prefetch: { prefetchAll: false, defaultStrategy: 'hover' },
  adapter: vercel(),
  vite: {
    ssr: { noExternal: [/^@supabase\//] },
    plugins: [tailwindcss(), guardarMenu]
  }
});

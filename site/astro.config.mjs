import { defineConfig } from 'astro/config';

// Where the site lives is for whoever puts it online to say: until then
// nothing on it names an address.
export default defineConfig({
  site: process.env.SITE_URL || undefined,
  build: { inlineStylesheets: 'auto' },
  devToolbar: { enabled: false },
  // The outline of the world and the credits are the app's own files.
  vite: { server: { fs: { allow: ['..'] } }, assetsInclude: ['**/*.bin'] },
});

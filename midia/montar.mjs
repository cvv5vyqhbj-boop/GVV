// Gera midia/index.html a partir de midia/fonte/index.html (o navegador não precisa traduzir o código).
// Uso: npm i --no-save esbuild && node midia/montar.mjs
import { transform } from 'esbuild';
import { readFileSync, writeFileSync } from 'node:fs';
const dir = new URL('.', import.meta.url);
let html = readFileSync(new URL('fonte/index.html', dir), 'utf8');
const re = /<script type="text\/babel"[^>]*>([\s\S]*?)<\/script>/;
const { code } = await transform(html.match(re)[1], { loader: 'jsx', format: 'esm', target: 'es2020', minify: true, charset: 'utf8' });
html = html.replace(re, () => `<script type="module">\n${code.replace(/<\/script/g, '<\\/script')}</script>`)
  .replace(/\s*<!--[^>]*Babel[^>]*-->/gi, '').replace(/\s*<script[^>]*@babel\/standalone[^>]*><\/script>/g, '');
writeFileSync(new URL('index.html', dir), html);
console.log('midia/index.html', (html.length / 1024).toFixed(0) + ' KB');

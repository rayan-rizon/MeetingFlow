import sharp from '../web/node_modules/sharp/dist/index.cjs';
import {writeFile} from 'node:fs/promises';
const paths={
check:'<path d="m5 12 4 4 10-10"/><circle cx="12" cy="12" r="10"/>',
card:'<rect x="2" y="4" width="20" height="16" rx="3"/><path d="M2 9h20M6 15h4"/>',
wallet:'<path d="M20 8V5a2 2 0 0 0-2-2H5a3 3 0 0 0 0 6h15a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H5a3 3 0 0 1-3-3V6"/><path d="M22 12h-5a2 2 0 0 0 0 4h5"/>',
clock:'<circle cx="12" cy="12" r="10"/><path d="M12 6v6l4 2"/>',
shield:'<path d="M12 22s8-4 8-11V5l-8-3-8 3v6c0 7 8 11 8 11Z"/><path d="m8 12 3 3 5-6"/>',
mail:'<rect x="2" y="4" width="20" height="16" rx="3"/><path d="m2 6 10 7L22 6"/>',
key:'<circle cx="8" cy="8" r="5"/><path d="m12 12 9 9M17 17l3-3M19 19l3-3"/>'};
for(const [name,path] of Object.entries(paths)){
 const svg=`<svg xmlns="http://www.w3.org/2000/svg" width="84" height="84" viewBox="0 0 24 24" fill="none" stroke="#c4c2be" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round">${path}</svg>`;
 await writeFile(`supabase/templates/assets/${name}-neutral-v2.svg`,svg);
 await sharp(Buffer.from(svg)).png().toFile(`supabase/templates/assets/${name}-neutral-v2.png`);
}
await sharp('web/public/icon.png').resize(90,90).png().toFile('supabase/templates/assets/brand.png');
